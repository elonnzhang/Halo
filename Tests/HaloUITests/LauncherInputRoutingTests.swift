import HaloCore
import XCTest
@testable import HaloUI

final class LauncherInputRoutingTests: XCTestCase {
    // MARK: - LauncherSummonGate

    func test_summonGate_suppressesOnlyWhenAppModalWindowIsActive() {
        XCTAssertTrue(LauncherSummonGate.shouldSuppressForModalSession(hasModalWindow: true))
        XCTAssertFalse(LauncherSummonGate.shouldSuppressForModalSession(hasModalWindow: false))
    }

    func test_summonGate_shouldSuppressSummonExhaustive8CombinationTruthTable() {
        let cases: [(modal: Bool, profileMenu: Bool, gridContextMenu: Bool, expected: Bool)] = [
            (false, false, false, false),
            (false, false, true,  true),
            (false, true,  false, true),
            (false, true,  true,  true),
            (true,  false, false, true),
            (true,  false, true,  true),
            (true,  true,  false, true),
            (true,  true,  true,  true),
        ]

        XCTAssertEqual(cases.count, 8)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.modal ? 4 : 0) | (c.profileMenu ? 2 : 0) | (c.gridContextMenu ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherSummonGate.shouldSuppressSummon(
                    hasModalWindow: c.modal,
                    isProfileMenuOpen: c.profileMenu,
                    isGridContextMenuOpen: c.gridContextMenu
                ),
                c.expected,
                "Mismatch for modal=\(c.modal) profileMenu=\(c.profileMenu) gridContextMenu=\(c.gridContextMenu)"
            )
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 combinations")
    }

    func test_summonGate_evaluate_modalOrOpenMenuSuppressesSilentlyEvenWhenWhitelisted() {
        let whitelist: Set<String> = ["com.microsoft.VSCode"]
        let cases: [(modal: Bool, profileMenu: Bool, gridContextMenu: Bool)] = [
            (false, false, true),
            (false, true,  false),
            (false, true,  true),
            (true,  false, false),
            (true,  false, true),
            (true,  true,  false),
            (true,  true,  true),
        ]
        for c in cases {
            XCTAssertEqual(
                LauncherSummonGate.evaluate(
                    hasModalWindow: c.modal,
                    isProfileMenuOpen: c.profileMenu,
                    isGridContextMenuOpen: c.gridContextMenu,
                    frontmostBundleID: "com.microsoft.VSCode",
                    selfBundleID: "com.halo.launcher",
                    whitelist: whitelist
                ),
                .suppressSilently,
                "Expected .suppressSilently for modal=\(c.modal) profileMenu=\(c.profileMenu) gridContextMenu=\(c.gridContextMenu)"
            )
        }
    }

    func test_summonGate_evaluate_trimsFrontmostBundleIDWhenMatchingWhitelist() {
        let whitelist: Set<String> = ["com.microsoft.VSCode", "com.apple.Terminal"]
        for padded in [
            "com.microsoft.VSCode",
            "  com.microsoft.VSCode  ",
            "\tcom.microsoft.VSCode\n",
        ] {
            XCTAssertEqual(
                LauncherSummonGate.evaluate(
                    hasModalWindow: false,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    frontmostBundleID: padded,
                    selfBundleID: "com.halo.launcher",
                    whitelist: whitelist
                ),
                .suppressWhitelisted(bundleID: "com.microsoft.VSCode"),
                "Expected .suppressWhitelisted for padded frontmost \(padded.debugDescription)"
            )
        }
    }

    func test_summonGate_evaluate_selfExclusionIsCaseInsensitiveEvenWhenWhitelisted() {
        let whitelist: Set<String> = [
            "com.halo.launcher",
            "COM.HALO.LAUNCHER",
            "com.Halo.Launcher",
        ]
        for frontmost in [
            "com.halo.launcher",
            "COM.HALO.LAUNCHER",
            "  com.Halo.Launcher \n",
        ] {
            XCTAssertEqual(
                LauncherSummonGate.evaluate(
                    hasModalWindow: false,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    frontmostBundleID: frontmost,
                    selfBundleID: "  com.halo.launcher  ",
                    whitelist: whitelist
                ),
                .allow,
                "Halo must never suppress itself for frontmost \(frontmost.debugDescription)"
            )
        }
    }

    func test_summonGate_evaluate_allowsNilBlankAndNonWhitelistedFrontmost() {
        let whitelist: Set<String> = ["com.microsoft.VSCode"]
        for frontmost: String? in [nil, "", "   ", "\t\n", "com.apple.Safari", "com.apple.Notes"] {
            XCTAssertEqual(
                LauncherSummonGate.evaluate(
                    hasModalWindow: false,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    frontmostBundleID: frontmost,
                    selfBundleID: "com.halo.launcher",
                    whitelist: whitelist
                ),
                .allow,
                "Expected .allow for frontmost \(String(describing: frontmost))"
            )
        }
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "com.microsoft.vscode",
                selfBundleID: "com.halo.launcher",
                whitelist: whitelist
            ),
            .suppressWhitelisted(bundleID: "com.microsoft.vscode"),
            "Expected case-insensitive whitelist match for frontmost com.microsoft.vscode"
        )
    }

    func test_summonGate_suppressesSilentlyWhileCapturingHotkeyAndPreservesDefaultFalse() {
        let whitelist: Set<String> = ["com.microsoft.VSCode"]

        // Default `isCapturingHotkey` stays false (allow non-modal/non-menu).
        XCTAssertFalse(
            LauncherSummonGate.shouldSuppressSummon(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false
            )
        )
        XCTAssertFalse(
            LauncherSummonGate.shouldSuppressSummon(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                isCapturingHotkey: false
            )
        )

        // When `isCapturingHotkey == true`, `shouldSuppressSummon` is always true across all 8 base combinations.
        for modal in [false, true] {
            for profileMenu in [false, true] {
                for gridContextMenu in [false, true] {
                    XCTAssertTrue(
                        LauncherSummonGate.shouldSuppressSummon(
                            hasModalWindow: modal,
                            isProfileMenuOpen: profileMenu,
                            isGridContextMenuOpen: gridContextMenu,
                            isCapturingHotkey: true
                        ),
                        "Expected suppression while capturing hotkey for modal=\(modal) profileMenu=\(profileMenu) gridContextMenu=\(gridContextMenu)"
                    )
                }
            }
        }

        // `evaluate` returns `.suppressSilently` while capturing hotkey even if frontmost is whitelisted, self, or non-whitelisted.
        for frontmost: String? in [nil, "com.apple.Safari", "com.halo.launcher", "com.microsoft.VSCode"] {
            XCTAssertEqual(
                LauncherSummonGate.evaluate(
                    hasModalWindow: false,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    frontmostBundleID: frontmost,
                    selfBundleID: "com.halo.launcher",
                    whitelist: whitelist,
                    isCapturingHotkey: true
                ),
                .suppressSilently,
                "Expected .suppressSilently during hotkey capture for frontmost \(String(describing: frontmost))"
            )
        }

        // Explicit `isCapturingHotkey: false` preserves whitelist suppression and normal allow behavior.
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "com.microsoft.VSCode",
                selfBundleID: "com.halo.launcher",
                whitelist: whitelist,
                isCapturingHotkey: false
            ),
            .suppressWhitelisted(bundleID: "com.microsoft.VSCode")
        )
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "com.apple.Safari",
                selfBundleID: "com.halo.launcher",
                whitelist: whitelist,
                isCapturingHotkey: false
            ),
            .allow
        )
    }

    func test_summonGate_evaluate_pidFirstSelfExclusionAndPrecedence() {
        let whitelist: Set<String> = ["com.microsoft.VSCode", "com.halo.unbundled"]

        // Matching positive frontmostPID == selfPID allows summon even when
        // selfBundleID is nil or mismatched and frontmostBundleID is whitelisted.
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "com.microsoft.VSCode",
                selfBundleID: nil,
                whitelist: whitelist,
                frontmostPID: 4321,
                selfPID: 4321
            ),
            .allow
        )
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "com.halo.unbundled",
                selfBundleID: "com.halo.other",
                whitelist: whitelist,
                frontmostPID: 4321,
                selfPID: 4321
            ),
            .allow
        )

        // Modal dialog, open menus, and active hotkey capture still take
        // precedence over matching frontmostPID == selfPID.
        for (modal, profileMenu, gridMenu, capturing) in [
            (true, false, false, false),
            (false, true, false, false),
            (false, false, true, false),
            (false, false, false, true),
        ] {
            XCTAssertEqual(
                LauncherSummonGate.evaluate(
                    hasModalWindow: modal,
                    isProfileMenuOpen: profileMenu,
                    isGridContextMenuOpen: gridMenu,
                    frontmostBundleID: "com.microsoft.VSCode",
                    selfBundleID: nil,
                    whitelist: whitelist,
                    isCapturingHotkey: capturing,
                    frontmostPID: 4321,
                    selfPID: 4321
                ),
                .suppressSilently,
                "Silent suppression must outrank matching selfPID (modal=\(modal), profile=\(profileMenu), grid=\(gridMenu), capturing=\(capturing))"
            )
        }

        // Non-positive, nil, or mismatched PIDs must NOT bypass whitelist suppression.
        let nonMatchingPairs: [(pid_t?, pid_t?)] = [
            (0, 0),
            (-1, -1),
            (pid_t.min, pid_t.min),
            (0, 4321),
            (4321, 0),
            (-1, 4321),
            (4321, -1),
            (nil, 4321),
            (4321, nil),
            (nil, nil),
            (4321, 4322),
        ]
        for (frontPID, ownPID) in nonMatchingPairs {
            XCTAssertEqual(
                LauncherSummonGate.evaluate(
                    hasModalWindow: false,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    frontmostBundleID: "com.microsoft.VSCode",
                    selfBundleID: nil,
                    whitelist: whitelist,
                    frontmostPID: frontPID,
                    selfPID: ownPID
                ),
                .suppressWhitelisted(bundleID: "com.microsoft.VSCode"),
                "PIDs (\(String(describing: frontPID)), \(String(describing: ownPID))) must not bypass whitelist suppression"
            )
        }
    }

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

    func test_localClickDismiss_respectsGridContextMenuCloseTimestamp() {
        // Click at or before gridContextMenuClosedAt must not dismiss ALL Launchpad.
        XCTAssertFalse(
            LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 200.0,
                profileMenuClosedAt: 100.0,
                gridContextMenuClosedAt: 200.0,
                hasTargetWindow: true,
                isTargetLauncherPanel: false
            )
        )
        XCTAssertFalse(
            LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 199.95,
                profileMenuClosedAt: 100.0,
                gridContextMenuClosedAt: 200.0,
                hasTargetWindow: true,
                isTargetLauncherPanel: false
            )
        )
        // Subsequent click strictly after both menu close timestamps is allowed to dismiss.
        XCTAssertTrue(
            LauncherLocalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 200.05,
                profileMenuClosedAt: 100.0,
                gridContextMenuClosedAt: 200.0,
                hasTargetWindow: true,
                isTargetLauncherPanel: false
            )
        )
    }

    // MARK: - LauncherGlobalClickDismissPolicy

    func test_globalClickDismiss_wheelDismissesOutsidePanelAndPreservesInsideAndEdges() {
        let wheelFrame = CGRect(x: 400, y: 300, width: 320, height: 320)

        // Click outside the wheel panel dismisses.
        XCTAssertTrue(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 120.5,
                profileMenuClosedAt: 100.0,
                activePanelFrame: wheelFrame,
                clickScreenPoint: CGPoint(x: 100, y: 100)
            )
        )

        // Click inside the wheel panel or on its inclusive boundary does not dismiss.
        XCTAssertFalse(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 120.5,
                profileMenuClosedAt: 100.0,
                activePanelFrame: wheelFrame,
                clickScreenPoint: CGPoint(x: 560, y: 460)
            )
        )
        XCTAssertFalse(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 120.5,
                profileMenuClosedAt: 100.0,
                activePanelFrame: wheelFrame,
                clickScreenPoint: CGPoint(x: wheelFrame.maxX, y: wheelFrame.maxY)
            )
        )
    }

    func test_globalClickDismiss_multiDisplayAllDismissesOnSecondDisplayAndKeepsActiveDisplay() {
        // ALL panel fills Display 1 (0..1728 × 0..1117).
        let display1Panel = CGRect(x: 0, y: 0, width: 1728, height: 1117)

        // Click on Display 1 (inside or on outer edge of ALL panel) does not dismiss.
        XCTAssertFalse(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 300.0,
                profileMenuClosedAt: 0,
                gridContextMenuClosedAt: 0,
                activePanelFrame: display1Panel,
                clickScreenPoint: CGPoint(x: 864, y: 558)
            )
        )
        XCTAssertFalse(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 300.0,
                profileMenuClosedAt: 0,
                gridContextMenuClosedAt: 0,
                activePanelFrame: display1Panel,
                clickScreenPoint: CGPoint(x: 1728, y: 1117)
            )
        )

        // Clicks on Display 2 (to the right, left, or above Display 1) dismiss ALL.
        for externalPoint in [
            CGPoint(x: 2100, y: 500),
            CGPoint(x: -400, y: 300),
            CGPoint(x: 500, y: 1300),
        ] {
            XCTAssertTrue(
                LauncherGlobalClickDismissPolicy.shouldDismiss(
                    isVisible: true,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    clickTimestamp: 300.0,
                    profileMenuClosedAt: 0,
                    gridContextMenuClosedAt: 0,
                    activePanelFrame: display1Panel,
                    clickScreenPoint: externalPoint
                ),
                "Expected external click at \(externalPoint) to dismiss ALL on Display 1"
            )
        }
    }

    func test_globalClickDismiss_returnsFalseWhenHiddenOrMenusOpenOrRecentlyClosed() {
        let display1Panel = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let display2Point = CGPoint(x: 2200, y: 400)

        // Hidden launcher never dismisses.
        XCTAssertFalse(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 300.0,
                profileMenuClosedAt: 0,
                gridContextMenuClosedAt: 0,
                activePanelFrame: display1Panel,
                clickScreenPoint: display2Point
            )
        )

        // Open profile pill menu or ALL context menu suppresses dismiss.
        XCTAssertFalse(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: true,
                isGridContextMenuOpen: false,
                clickTimestamp: 300.0,
                profileMenuClosedAt: 100.0,
                gridContextMenuClosedAt: 200.0,
                activePanelFrame: display1Panel,
                clickScreenPoint: display2Point
            )
        )
        XCTAssertFalse(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: true,
                clickTimestamp: 300.0,
                profileMenuClosedAt: 100.0,
                gridContextMenuClosedAt: 200.0,
                activePanelFrame: display1Panel,
                clickScreenPoint: display2Point
            )
        )

        // Closing click timestamps at or before profileMenuClosedAt / gridContextMenuClosedAt do not dismiss.
        XCTAssertFalse(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 100.0,
                profileMenuClosedAt: 100.0,
                gridContextMenuClosedAt: 0,
                activePanelFrame: display1Panel,
                clickScreenPoint: display2Point
            )
        )
        XCTAssertFalse(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 200.0,
                profileMenuClosedAt: 100.0,
                gridContextMenuClosedAt: 200.0,
                activePanelFrame: display1Panel,
                clickScreenPoint: display2Point
            )
        )
        XCTAssertFalse(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 199.95,
                profileMenuClosedAt: 100.0,
                gridContextMenuClosedAt: 200.0,
                activePanelFrame: display1Panel,
                clickScreenPoint: display2Point
            )
        )

        // Subsequent click strictly after both menu close timestamps dismisses.
        XCTAssertTrue(
            LauncherGlobalClickDismissPolicy.shouldDismiss(
                isVisible: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                clickTimestamp: 200.05,
                profileMenuClosedAt: 100.0,
                gridContextMenuClosedAt: 200.0,
                activePanelFrame: display1Panel,
                clickScreenPoint: display2Point
            )
        )
    }

    func test_globalClickDismiss_rejectsDegeneratePanelFramesAndNonFinitePoints() {
        let validPoint = CGPoint(x: 2000, y: 500)
        for degenerateFrame in [
            CGRect.zero,
            CGRect.null,
            CGRect.infinite,
            CGRect(x: 0, y: 0, width: 0, height: 100),
            CGRect(x: CGFloat.nan, y: 0, width: 320, height: 320),
        ] {
            XCTAssertFalse(
                LauncherGlobalClickDismissPolicy.shouldDismiss(
                    isVisible: true,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    clickTimestamp: 300.0,
                    profileMenuClosedAt: 0,
                    gridContextMenuClosedAt: 0,
                    activePanelFrame: degenerateFrame,
                    clickScreenPoint: validPoint
                ),
                "Degenerate frame \(degenerateFrame) must not trigger global click dismiss"
            )
        }

        let validFrame = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        for badPoint in [
            CGPoint(x: CGFloat.nan, y: 500),
            CGPoint(x: 2000, y: CGFloat.infinity),
        ] {
            XCTAssertFalse(
                LauncherGlobalClickDismissPolicy.shouldDismiss(
                    isVisible: true,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    clickTimestamp: 300.0,
                    profileMenuClosedAt: 0,
                    gridContextMenuClosedAt: 0,
                    activePanelFrame: validFrame,
                    clickScreenPoint: badPoint
                ),
                "Non-finite click point \(badPoint) must not trigger global click dismiss"
            )
        }
    }

    // MARK: - LauncherGlobalGridGesturePolicy

    func test_globalGridGesturePolicy_routesInsideAndOnEdgesOfActiveDisplay_blocksSecondDisplay() {
        let displayAPanel = CGRect(x: 0, y: 0, width: 1728, height: 1117)

        for insidePoint in [
            CGPoint(x: 864, y: 558),
            CGPoint(x: 0, y: 0),
            CGPoint(x: 1728, y: 1117),
            CGPoint(x: 0, y: 1117),
            CGPoint(x: 1728, y: 0),
        ] {
            XCTAssertTrue(
                LauncherGlobalGridGesturePolicy.shouldRoute(
                    isGridMode: true,
                    isGridContextMenuOpen: false,
                    gridPanelFrame: displayAPanel,
                    pointerScreenPoint: insidePoint
                ),
                "Expected gesture at \(insidePoint) on Display A to route to ALL"
            )
        }

        for displayBPoint in [
            CGPoint(x: 2100, y: 500),
            CGPoint(x: -400, y: 300),
            CGPoint(x: 500, y: 1300),
            CGPoint(x: 500, y: -100),
            CGPoint(x: 1728.5, y: 500),
        ] {
            XCTAssertFalse(
                LauncherGlobalGridGesturePolicy.shouldRoute(
                    isGridMode: true,
                    isGridContextMenuOpen: false,
                    gridPanelFrame: displayAPanel,
                    pointerScreenPoint: displayBPoint
                ),
                "Expected gesture at \(displayBPoint) on Display B to be ignored by ALL on Display A"
            )
        }
    }

    func test_globalGridGesturePolicy_blocksWhenInactiveOrContextMenuOpen() {
        let displayAPanel = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let center = CGPoint(x: 864, y: 558)

        XCTAssertFalse(
            LauncherGlobalGridGesturePolicy.shouldRoute(
                isGridMode: false,
                isGridContextMenuOpen: false,
                gridPanelFrame: displayAPanel,
                pointerScreenPoint: center
            )
        )
        XCTAssertFalse(
            LauncherGlobalGridGesturePolicy.shouldRoute(
                isGridMode: true,
                isGridContextMenuOpen: true,
                gridPanelFrame: displayAPanel,
                pointerScreenPoint: center
            )
        )
        XCTAssertFalse(
            LauncherGlobalGridGesturePolicy.shouldRoute(
                isGridMode: false,
                isGridContextMenuOpen: true,
                gridPanelFrame: displayAPanel,
                pointerScreenPoint: center
            )
        )
    }

    func test_globalGridGesturePolicy_rejectsDegenerateFramesAndNonFinitePoints() {
        let validPoint = CGPoint(x: 500, y: 500)
        for degenerateFrame in [
            CGRect.zero,
            CGRect.null,
            CGRect.infinite,
            CGRect(x: 0, y: 0, width: 0, height: 100),
            CGRect(x: 0, y: 0, width: 100, height: -50),
            CGRect(x: CGFloat.nan, y: 0, width: 1728, height: 1117),
        ] {
            XCTAssertFalse(
                LauncherGlobalGridGesturePolicy.shouldRoute(
                    isGridMode: true,
                    isGridContextMenuOpen: false,
                    gridPanelFrame: degenerateFrame,
                    pointerScreenPoint: validPoint
                ),
                "Degenerate frame \(degenerateFrame) must not route global grid gestures"
            )
        }

        let validFrame = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        for badPoint in [
            CGPoint(x: CGFloat.nan, y: 500),
            CGPoint(x: 500, y: CGFloat.infinity),
            CGPoint(x: -CGFloat.infinity, y: 500),
        ] {
            XCTAssertFalse(
                LauncherGlobalGridGesturePolicy.shouldRoute(
                    isGridMode: true,
                    isGridContextMenuOpen: false,
                    gridPanelFrame: validFrame,
                    pointerScreenPoint: badPoint
                ),
                "Non-finite pointer point \(badPoint) must not route global grid gestures"
            )
        }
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

    func test_gridKeyRouting_backspaceActionExhaustive16ModifierTruthTable() {
        let cases: [(cmd: Bool, ctrl: Bool, opt: Bool, shift: Bool, expected: GridKeyRouting.BackspaceAction)] = [
            // Bare ⌫ and ⇧⌫ delete one character.
            (false, false, false, false, .deleteOne),
            (false, false, false, true,  .deleteOne),
            // Pure ⌘⌫ clears the search query.
            (true,  false, false, false, .clearAll),
            // ⌘⇧⌫ passes through instead of clearing/mutating search.
            (true,  false, false, true,  .passThrough),
            // Any ⌥⌫ chord (⌥⌫, ⌥⇧⌫, ⌘⌥⌫, ⌘⌥⇧⌫) passes through.
            (false, false, true,  false, .passThrough),
            (false, false, true,  true,  .passThrough),
            (true,  false, true,  false, .passThrough),
            (true,  false, true,  true,  .passThrough),
            // Any ⌃⌫ chord (⌃⌫, ⌃⇧⌫, ⌃⌥⌫, ⌃⌘⌫, …) passes through.
            (false, true,  false, false, .passThrough),
            (false, true,  false, true,  .passThrough),
            (false, true,  true,  false, .passThrough),
            (false, true,  true,  true,  .passThrough),
            (true,  true,  false, false, .passThrough),
            (true,  true,  false, true,  .passThrough),
            (true,  true,  true,  false, .passThrough),
            (true,  true,  true,  true,  .passThrough),
        ]

        XCTAssertEqual(cases.count, 16)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.cmd ? 8 : 0) | (c.ctrl ? 4 : 0) | (c.opt ? 2 : 0) | (c.shift ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                GridKeyRouting.backspaceAction(
                    hasCommand: c.cmd,
                    hasControl: c.ctrl,
                    hasOption: c.opt,
                    hasShift: c.shift
                ),
                c.expected,
                "Mismatch for cmd=\(c.cmd) ctrl=\(c.ctrl) opt=\(c.opt) shift=\(c.shift)"
            )
        }
        XCTAssertEqual(seen.count, 16, "Truth table must cover all 16 modifier combinations")
    }

    func test_gridKeyRouting_unmatchedModifierOutcomeExhaustive16ModifierTruthTable() {
        let cases: [(cmd: Bool, ctrl: Bool, opt: Bool, shift: Bool, expected: GridKeyRouting.UnmatchedModifierOutcome)] = [
            // Bare / ⇧ (not normally passed to helper) and pure single-⌘ (stray ⌘W / ⌘,) stay handled.
            (false, false, false, false, .handled),
            (false, false, false, true,  .handled),
            (true,  false, false, false, .handled),
            // ⌘⇧ (macOS Screenshots ⌘⇧3/4/5) passes through.
            (true,  false, false, true,  .passThrough),
            // Any ⌥ chord (⌥ shortcuts, ⌘⌥Esc Force Quit, ⌥⇧, ⌘⌥⇧) passes through.
            (false, false, true,  false, .passThrough),
            (false, false, true,  true,  .passThrough),
            (true,  false, true,  false, .passThrough),
            (true,  false, true,  true,  .passThrough),
            // Any ⌃ chord (⌃1–9 Switch Desktop, ⌘⌃Q Lock Screen, ⌃⇧, ⌃⌥, …) passes through.
            (false, true,  false, false, .passThrough),
            (false, true,  false, true,  .passThrough),
            (false, true,  true,  false, .passThrough),
            (false, true,  true,  true,  .passThrough),
            (true,  true,  false, false, .passThrough),
            (true,  true,  false, true,  .passThrough),
            (true,  true,  true,  false, .passThrough),
            (true,  true,  true,  true,  .passThrough),
        ]

        XCTAssertEqual(cases.count, 16)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.cmd ? 8 : 0) | (c.ctrl ? 4 : 0) | (c.opt ? 2 : 0) | (c.shift ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                GridKeyRouting.unmatchedModifierOutcome(
                    hasCommand: c.cmd,
                    hasControl: c.ctrl,
                    hasOption: c.opt,
                    hasShift: c.shift
                ),
                c.expected,
                "Mismatch for cmd=\(c.cmd) ctrl=\(c.ctrl) opt=\(c.opt) shift=\(c.shift)"
            )
        }
        XCTAssertEqual(seen.count, 16, "Truth table must cover all 16 modifier combinations")
    }

    func test_gridKeyRouting_shouldDismissOnEmptyCommitExhaustive8CombinationTruthTable() {
        let cases: [(hasActiveSearch: Bool, runningOnlyFilter: Bool, isLoading: Bool, expected: Bool)] = [
            // Only dismiss on empty commit when no search, no Running-Only filter, and not loading.
            (false, false, false, true),
            // Loading keeps ALL open.
            (false, false, true,  false),
            // Running-Only filter keeps ALL open.
            (false, true,  false, false),
            (false, true,  true,  false),
            // Active search keeps ALL open.
            (true,  false, false, false),
            (true,  false, true,  false),
            (true,  true,  false, false),
            (true,  true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 8)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.hasActiveSearch ? 4 : 0) | (c.runningOnlyFilter ? 2 : 0) | (c.isLoading ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                GridKeyRouting.shouldDismissOnEmptyCommit(
                    hasActiveSearch: c.hasActiveSearch,
                    runningOnlyFilter: c.runningOnlyFilter,
                    isLoading: c.isLoading
                ),
                c.expected,
                "Mismatch for hasActiveSearch=\(c.hasActiveSearch) runningOnlyFilter=\(c.runningOnlyFilter) isLoading=\(c.isLoading)"
            )
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 combinations")
    }

    // MARK: - WheelKeyRouting

    func test_wheelKeyRouting_escapeKeyExhaustive8ModifierTruthTable() {
        let cases: [(cmd: Bool, ctrl: Bool, opt: Bool, expected: Bool)] = [
            // Bare Esc (and ⇧Esc while Action Arc is open) is allowed.
            (false, false, false, true),
            // ⌥Esc, ⌃Esc, ⌘Esc, ⌘⌥Esc (Force Quit), and all combined chords must pass through.
            (false, false, true,  false),
            (false, true,  false, false),
            (false, true,  true,  false),
            (true,  false, false, false),
            (true,  false, true,  false),
            (true,  true,  false, false),
            (true,  true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 8)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.cmd ? 4 : 0) | (c.ctrl ? 2 : 0) | (c.opt ? 1 : 0)
            seen.insert(mask)
            // Shift is independent (Esc vs ⇧Esc in Action Arc) and never blocks Esc dismissal.
            for hasShift in [false, true] {
                let allowed = WheelKeyRouting.allowsEscapeKey(
                    hasCommand: c.cmd,
                    hasControl: c.ctrl,
                    hasOption: c.opt
                )
                XCTAssertEqual(
                    allowed,
                    c.expected,
                    "Mismatch for cmd=\(c.cmd) ctrl=\(c.ctrl) opt=\(c.opt) shift=\(hasShift)"
                )
            }
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 modifier combinations")
    }

    func test_wheelKeyRouting_profileCycleTabExhaustive8ModifierTruthTable() {
        let cases: [(cmd: Bool, ctrl: Bool, opt: Bool, expected: Bool)] = [
            // Bare Tab (and ⇧Tab, since Shift is handled independently for direction) allowed.
            (false, false, false, true),
            // ⌥Tab, ⌃Tab, ⌘Tab, and all combined chords must pass through.
            (false, false, true,  false),
            (false, true,  false, false),
            (false, true,  true,  false),
            (true,  false, false, false),
            (true,  false, true,  false),
            (true,  true,  false, false),
            (true,  true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 8)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.cmd ? 4 : 0) | (c.ctrl ? 2 : 0) | (c.opt ? 1 : 0)
            seen.insert(mask)
            // Shift is independent (Tab vs ⇧Tab) and never changes the guard outcome.
            for hasShift in [false, true] {
                let allowed = WheelKeyRouting.allowsProfileCycleTab(
                    hasCommand: c.cmd,
                    hasControl: c.ctrl,
                    hasOption: c.opt
                )
                XCTAssertEqual(
                    allowed,
                    c.expected,
                    "Mismatch for cmd=\(c.cmd) ctrl=\(c.ctrl) opt=\(c.opt) shift=\(hasShift)"
                )
            }
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 modifier combinations")
    }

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

    func test_wheelKeyRouting_digitKeysExhaustive16ModifierTruthTable() {
        let cases: [(cmd: Bool, ctrl: Bool, opt: Bool, shift: Bool, expected: Bool)] = [
            // Bare, plain ⇧, and plain ⌘ (e.g. holding ⌘ during ⌘⌘ summon) are allowed.
            (false, false, false, false, true),
            (false, false, false, true,  true),
            (true,  false, false, false, true),
            // ⌘⇧ (macOS Screenshots ⌘⇧3/4/5) must pass through.
            (true,  false, false, true,  false),
            // Any ⌥ chord (⌥, ⌥⇧, ⌘⌥, ⌘⌥⇧) must pass through.
            (false, false, true,  false, false),
            (false, false, true,  true,  false),
            (true,  false, true,  false, false),
            (true,  false, true,  true,  false),
            // Any ⌃ chord (⌃1–9 Desktops, ⌃⇧, ⌃⌥, ⌃⌘, etc.) must pass through.
            (false, true,  false, false, false),
            (false, true,  false, true,  false),
            (false, true,  true,  false, false),
            (false, true,  true,  true,  false),
            (true,  true,  false, false, false),
            (true,  true,  false, true,  false),
            (true,  true,  true,  false, false),
            (true,  true,  true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 16)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.cmd ? 8 : 0) | (c.ctrl ? 4 : 0) | (c.opt ? 2 : 0) | (c.shift ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                WheelKeyRouting.allowsDigitKey(
                    hasCommand: c.cmd,
                    hasControl: c.ctrl,
                    hasOption: c.opt,
                    hasShift: c.shift
                ),
                c.expected,
                "Mismatch for cmd=\(c.cmd) ctrl=\(c.ctrl) opt=\(c.opt) shift=\(c.shift)"
            )
        }
        XCTAssertEqual(seen.count, 16, "Truth table must cover all 16 modifier combinations")
    }

    func test_wheelKeyRouting_digitKeyActionSwallowsUnmatchedDigitsWhileArcOpenRegardlessOfNumberKeyCommit() {
        for numberKeyCommit in [false, true] {
            // Action Arc open with 4 chips: 1–4 trigger chips; 5–6 and 7–= (indices 4..11) are swallowed.
            for idx in 0..<4 {
                XCTAssertEqual(
                    WheelKeyRouting.digitKeyAction(
                        digitSlotIndex: idx,
                        activeArcChipCount: 4,
                        wheelSlotCount: 8,
                        numberKeyCommit: numberKeyCommit,
                        hasCommand: false,
                        hasControl: false,
                        hasOption: false,
                        hasShift: false
                    ),
                    .triggerArcChip(idx),
                    "Expected chip \(idx) to trigger when arc has 4 chips (numberKeyCommit=\(numberKeyCommit))"
                )
            }
            for idx in 4..<12 {
                XCTAssertEqual(
                    WheelKeyRouting.digitKeyAction(
                        digitSlotIndex: idx,
                        activeArcChipCount: 4,
                        wheelSlotCount: 8,
                        numberKeyCommit: numberKeyCommit,
                        hasCommand: false,
                        hasControl: false,
                        hasOption: false,
                        hasShift: false
                    ),
                    .swallow,
                    "Expected digit index \(idx) to be swallowed while arc is open (numberKeyCommit=\(numberKeyCommit))"
                )
            }

            // Action Arc open with full 6 chips: 1–6 trigger chips; 7–= (indices 6..11) are swallowed.
            for idx in 0..<6 {
                XCTAssertEqual(
                    WheelKeyRouting.digitKeyAction(
                        digitSlotIndex: idx,
                        activeArcChipCount: 6,
                        wheelSlotCount: 12,
                        numberKeyCommit: numberKeyCommit,
                        hasCommand: false,
                        hasControl: false,
                        hasOption: false,
                        hasShift: false
                    ),
                    .triggerArcChip(idx)
                )
            }
            for idx in 6..<12 {
                XCTAssertEqual(
                    WheelKeyRouting.digitKeyAction(
                        digitSlotIndex: idx,
                        activeArcChipCount: 6,
                        wheelSlotCount: 12,
                        numberKeyCommit: numberKeyCommit,
                        hasCommand: false,
                        hasControl: false,
                        hasOption: false,
                        hasShift: false
                    ),
                    .swallow,
                    "Expected 7–= (index \(idx)) to be swallowed while 6-chip arc is open (numberKeyCommit=\(numberKeyCommit))"
                )
            }
        }
    }

    func test_wheelKeyRouting_digitKeyActionWhenArcClosedHonorsNumberKeyCommitAndSlotCount() {
        // numberKeyCommit == false: all digits pass through when arc is closed.
        for idx in 0..<12 {
            XCTAssertEqual(
                WheelKeyRouting.digitKeyAction(
                    digitSlotIndex: idx,
                    activeArcChipCount: nil,
                    wheelSlotCount: 8,
                    numberKeyCommit: false,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false
                ),
                .passThrough
            )
        }

        // numberKeyCommit == true: 0..<slotCount commit slot; >= slotCount pass through.
        for idx in 0..<8 {
            XCTAssertEqual(
                WheelKeyRouting.digitKeyAction(
                    digitSlotIndex: idx,
                    activeArcChipCount: nil,
                    wheelSlotCount: 8,
                    numberKeyCommit: true,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false
                ),
                .commitSlot(idx)
            )
        }
        for idx in 8..<12 {
            XCTAssertEqual(
                WheelKeyRouting.digitKeyAction(
                    digitSlotIndex: idx,
                    activeArcChipCount: nil,
                    wheelSlotCount: 8,
                    numberKeyCommit: true,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false
                ),
                .passThrough
            )
        }
    }

    func test_wheelKeyRouting_digitKeyActionPreservesSystemModifierChordsInAllStates() {
        let systemChords: [(name: String, cmd: Bool, ctrl: Bool, opt: Bool, shift: Bool, digitIndex: Int)] = [
            ("⌃1",  false, true,  false, false, 0),
            ("⌃7",  false, true,  false, false, 6),
            ("⌥1",  false, false, true,  false, 0),
            ("⌥8",  false, false, true,  false, 7),
            ("⌘⇧4", true,  false, false, true,  3),
            ("⌘⇧7", true,  false, false, true,  6),
        ]

        for chord in systemChords {
            for activeArcChipCount: Int? in [nil, 4, 6] {
                for numberKeyCommit in [false, true] {
                    XCTAssertEqual(
                        WheelKeyRouting.digitKeyAction(
                            digitSlotIndex: chord.digitIndex,
                            activeArcChipCount: activeArcChipCount,
                            wheelSlotCount: 12,
                            numberKeyCommit: numberKeyCommit,
                            hasCommand: chord.cmd,
                            hasControl: chord.ctrl,
                            hasOption: chord.opt,
                            hasShift: chord.shift
                        ),
                        .passThrough,
                        "\(chord.name) must pass through (arc=\(String(describing: activeArcChipCount)), commit=\(numberKeyCommit))"
                    )
                }
            }
        }
    }

    // MARK: - Key Repeat Guards

    func test_gridKeyRouting_allowsDiscreteCommandShortcutBlocksKeyRepeat() {
        XCTAssertTrue(GridKeyRouting.allowsDiscreteCommandShortcut(isRepeat: false))
        XCTAssertFalse(GridKeyRouting.allowsDiscreteCommandShortcut(isRepeat: true))
    }

    func test_gridKeyRouting_allowsDiscreteCommitBlocksKeyRepeat() {
        XCTAssertTrue(GridKeyRouting.allowsDiscreteCommit(isRepeat: false))
        XCTAssertFalse(GridKeyRouting.allowsDiscreteCommit(isRepeat: true))
    }

    func test_wheelKeyRouting_allowsPinToggleShortcutBlocksKeyRepeat() {
        XCTAssertTrue(WheelKeyRouting.allowsPinToggleShortcut(isRepeat: false))
        XCTAssertFalse(WheelKeyRouting.allowsPinToggleShortcut(isRepeat: true))
    }

    func test_wheelKeyRouting_escapeKeyActionSwallowsRepeatAndPassesThroughSystemChords() {
        let cases: [(cmd: Bool, ctrl: Bool, opt: Bool, owned: Bool)] = [
            // Bare Esc (and ⇧Esc) is Halo-owned.
            (false, false, false, true),
            // ⌥Esc, ⌃Esc, ⌘Esc, ⌘⌥Esc (Force Quit), etc. always pass through even on repeat.
            (false, false, true,  false),
            (false, true,  false, false),
            (false, true,  true,  false),
            (true,  false, false, false),
            (true,  false, true,  false),
            (true,  true,  false, false),
            (true,  true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 8)
        for c in cases {
            XCTAssertEqual(
                WheelKeyRouting.escapeKeyAction(
                    hasCommand: c.cmd,
                    hasControl: c.ctrl,
                    hasOption: c.opt,
                    isRepeat: false
                ),
                c.owned ? .perform : .passThrough,
                "initial press cmd=\(c.cmd) ctrl=\(c.ctrl) opt=\(c.opt)"
            )
            XCTAssertEqual(
                WheelKeyRouting.escapeKeyAction(
                    hasCommand: c.cmd,
                    hasControl: c.ctrl,
                    hasOption: c.opt,
                    isRepeat: true
                ),
                c.owned ? .swallow : .passThrough,
                "repeat cmd=\(c.cmd) ctrl=\(c.ctrl) opt=\(c.opt)"
            )
        }
    }

    func test_wheelKeyRouting_profileCycleTabActionSwallowsRepeatAndPassesThroughSystemChords() {
        let cases: [(cmd: Bool, ctrl: Bool, opt: Bool, owned: Bool)] = [
            // Bare Tab and ⇧Tab are Halo-owned.
            (false, false, false, true),
            // ⌥Tab, ⌃Tab, ⌘Tab, and combined chords always pass through even on repeat.
            (false, false, true,  false),
            (false, true,  false, false),
            (false, true,  true,  false),
            (true,  false, false, false),
            (true,  false, true,  false),
            (true,  true,  false, false),
            (true,  true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 8)
        for c in cases {
            XCTAssertEqual(
                WheelKeyRouting.profileCycleTabAction(
                    hasCommand: c.cmd,
                    hasControl: c.ctrl,
                    hasOption: c.opt,
                    isRepeat: false
                ),
                c.owned ? .perform : .passThrough,
                "initial press cmd=\(c.cmd) ctrl=\(c.ctrl) opt=\(c.opt)"
            )
            XCTAssertEqual(
                WheelKeyRouting.profileCycleTabAction(
                    hasCommand: c.cmd,
                    hasControl: c.ctrl,
                    hasOption: c.opt,
                    isRepeat: true
                ),
                c.owned ? .swallow : .passThrough,
                "repeat cmd=\(c.cmd) ctrl=\(c.ctrl) opt=\(c.opt)"
            )
        }
    }

    func test_wheelKeyRouting_commitKeyActionSwallowsRepeatAndPassesThroughSystemChords() {
        for keyCode: UInt16 in [36, 49, 76] {
            // Bare Return / Space / keypad Enter: perform on initial press, swallow on repeat.
            XCTAssertEqual(
                WheelKeyRouting.commitKeyAction(
                    keyCode: keyCode,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    isRepeat: false
                ),
                .perform
            )
            XCTAssertEqual(
                WheelKeyRouting.commitKeyAction(
                    keyCode: keyCode,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    isRepeat: true
                ),
                .swallow
            )

            // System chords (⌃Space IME, ⌘Space, ⌥Space, modified Return) pass through even on repeat.
            for (cmd, ctrl, opt) in [(true, false, false), (false, true, false), (false, false, true)] {
                for isRepeat in [false, true] {
                    XCTAssertEqual(
                        WheelKeyRouting.commitKeyAction(
                            keyCode: keyCode,
                            hasCommand: cmd,
                            hasControl: ctrl,
                            hasOption: opt,
                            isRepeat: isRepeat
                        ),
                        .passThrough,
                        "keyCode=\(keyCode) cmd=\(cmd) ctrl=\(ctrl) opt=\(opt) isRepeat=\(isRepeat)"
                    )
                }
            }
        }

        // Unrelated keyCodes always pass through, even on repeat.
        for isRepeat in [false, true] {
            XCTAssertEqual(
                WheelKeyRouting.commitKeyAction(
                    keyCode: 0,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    isRepeat: isRepeat
                ),
                .passThrough
            )
        }
    }

    func test_wheelKeyRouting_digitKeyActionRepeatGuardsRespectOwnershipAndSystemChords() {
        // 1. Action Arc open (4 chips): owned digits trigger on initial press and swallow on repeat;
        //    unmatched digits swallow on both initial press and repeat, regardless of numberKeyCommit.
        for numberKeyCommit in [false, true] {
            for idx in 0..<4 {
                XCTAssertEqual(
                    WheelKeyRouting.digitKeyAction(
                        digitSlotIndex: idx,
                        activeArcChipCount: 4,
                        wheelSlotCount: 8,
                        numberKeyCommit: numberKeyCommit,
                        hasCommand: false,
                        hasControl: false,
                        hasOption: false,
                        hasShift: false,
                        isRepeat: false
                    ),
                    .triggerArcChip(idx)
                )
                XCTAssertEqual(
                    WheelKeyRouting.digitKeyAction(
                        digitSlotIndex: idx,
                        activeArcChipCount: 4,
                        wheelSlotCount: 8,
                        numberKeyCommit: numberKeyCommit,
                        hasCommand: false,
                        hasControl: false,
                        hasOption: false,
                        hasShift: false,
                        isRepeat: true
                    ),
                    .swallow
                )
            }
            for idx in 4..<12 {
                XCTAssertEqual(
                    WheelKeyRouting.digitKeyAction(
                        digitSlotIndex: idx,
                        activeArcChipCount: 4,
                        wheelSlotCount: 8,
                        numberKeyCommit: numberKeyCommit,
                        hasCommand: false,
                        hasControl: false,
                        hasOption: false,
                        hasShift: false,
                        isRepeat: true
                    ),
                    .swallow
                )
            }
        }

        // 2. Action Arc closed + numberKeyCommit == true:
        //    in-range slots commit on initial press and swallow on repeat;
        //    out-of-range slots pass through on both initial press and repeat.
        for idx in 0..<8 {
            XCTAssertEqual(
                WheelKeyRouting.digitKeyAction(
                    digitSlotIndex: idx,
                    activeArcChipCount: nil,
                    wheelSlotCount: 8,
                    numberKeyCommit: true,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false,
                    isRepeat: false
                ),
                .commitSlot(idx)
            )
            XCTAssertEqual(
                WheelKeyRouting.digitKeyAction(
                    digitSlotIndex: idx,
                    activeArcChipCount: nil,
                    wheelSlotCount: 8,
                    numberKeyCommit: true,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false,
                    isRepeat: true
                ),
                .swallow
            )
        }
        for idx in 8..<12 {
            XCTAssertEqual(
                WheelKeyRouting.digitKeyAction(
                    digitSlotIndex: idx,
                    activeArcChipCount: nil,
                    wheelSlotCount: 8,
                    numberKeyCommit: true,
                    hasCommand: false,
                    hasControl: false,
                    hasOption: false,
                    hasShift: false,
                    isRepeat: true
                ),
                .passThrough
            )
        }

        // 3. Action Arc closed + numberKeyCommit == false:
        //    Halo does NOT own digit keys → pass through even on repeat!
        for idx in 0..<12 {
            for isRepeat in [false, true] {
                XCTAssertEqual(
                    WheelKeyRouting.digitKeyAction(
                        digitSlotIndex: idx,
                        activeArcChipCount: nil,
                        wheelSlotCount: 8,
                        numberKeyCommit: false,
                        hasCommand: false,
                        hasControl: false,
                        hasOption: false,
                        hasShift: false,
                        isRepeat: isRepeat
                    ),
                    .passThrough,
                    "digit \(idx) must pass through when arc is closed and numberKeyCommit=false (isRepeat=\(isRepeat))"
                )
            }
        }

        // 4. System chords (⌃1–9, ⌥1–9, ⌘⇧3/4/5) STILL pass through even on repeat across all states.
        let systemChords: [(cmd: Bool, ctrl: Bool, opt: Bool, shift: Bool, idx: Int)] = [
            (false, true,  false, false, 0),
            (false, false, true,  false, 2),
            (true,  false, false, true,  3),
            (true,  false, false, true,  4),
        ]
        for chord in systemChords {
            for activeArcChipCount: Int? in [nil, 4, 6] {
                for numberKeyCommit in [false, true] {
                    XCTAssertEqual(
                        WheelKeyRouting.digitKeyAction(
                            digitSlotIndex: chord.idx,
                            activeArcChipCount: activeArcChipCount,
                            wheelSlotCount: 12,
                            numberKeyCommit: numberKeyCommit,
                            hasCommand: chord.cmd,
                            hasControl: chord.ctrl,
                            hasOption: chord.opt,
                            hasShift: chord.shift,
                            isRepeat: true
                        ),
                        .passThrough
                    )
                }
            }
        }
    }

    func test_wheelKeyRouting_heldSummonModifiersAndStripping_allowHoldToSummonTabAndKeysWhileProtectingUnrelatedChords() {
        // 1. heldSummonModifiers resolves active hotkey & double-tap triggers accurately.
        XCTAssertEqual(
            WheelKeyRouting.heldSummonModifiers(
                isHotkeyHeld: false,
                hotkeyModifiers: [.option, .command],
                isDoubleTapHeld: false,
                doubleTapTrigger: .leftOption
            ),
            []
        )
        XCTAssertEqual(
            WheelKeyRouting.heldSummonModifiers(
                isHotkeyHeld: true,
                hotkeyModifiers: [.option, .command],
                isDoubleTapHeld: false,
                doubleTapTrigger: .leftOption
            ),
            [.option, .command]
        )
        XCTAssertEqual(
            WheelKeyRouting.heldSummonModifiers(
                isHotkeyHeld: false,
                hotkeyModifiers: [.option, .command],
                isDoubleTapHeld: true,
                doubleTapTrigger: .leftOption
            ),
            [.option]
        )
        XCTAssertEqual(
            WheelKeyRouting.heldSummonModifiers(
                isHotkeyHeld: false,
                hotkeyModifiers: [.option, .command],
                isDoubleTapHeld: true,
                doubleTapTrigger: .rightOption
            ),
            [.option]
        )
        XCTAssertEqual(
            WheelKeyRouting.heldSummonModifiers(
                isHotkeyHeld: false,
                hotkeyModifiers: [.option, .command],
                isDoubleTapHeld: true,
                doubleTapTrigger: .command
            ),
            [.command]
        )
        XCTAssertEqual(
            WheelKeyRouting.heldSummonModifiers(
                isHotkeyHeld: false,
                hotkeyModifiers: [.option, .command],
                isDoubleTapHeld: true,
                doubleTapTrigger: .control
            ),
            [.control]
        )
        XCTAssertEqual(
            WheelKeyRouting.heldSummonModifiers(
                isHotkeyHeld: false,
                hotkeyModifiers: [.option, .command],
                isDoubleTapHeld: true,
                doubleTapTrigger: .middleMouse
            ),
            []
        )

        // 2. Double-tap-holding Left ⌥: Tab, ⇧Tab, Esc, arrows, digits, and Return all work.
        let optionHeld = WheelKeyRouting.heldSummonModifiers(
            isHotkeyHeld: false,
            hotkeyModifiers: [.option, .command],
            isDoubleTapHeld: true,
            doubleTapTrigger: .leftOption
        )
        let optionTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: optionHeld
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: optionTab.hasCommand,
                hasControl: optionTab.hasControl,
                hasOption: optionTab.hasOption
            ),
            .perform
        )
        XCTAssertFalse(optionTab.hasShift)
        XCTAssertEqual(
            WheelKeyRouting.escapeKeyAction(
                hasCommand: optionTab.hasCommand,
                hasControl: optionTab.hasControl,
                hasOption: optionTab.hasOption
            ),
            .perform
        )
        XCTAssertTrue(
            WheelKeyRouting.allowsArrowKey(
                hasControl: optionTab.hasControl,
                hasOption: optionTab.hasOption
            )
        )
        XCTAssertEqual(
            WheelKeyRouting.digitKeyAction(
                digitSlotIndex: 0,
                activeArcChipCount: nil,
                wheelSlotCount: 8,
                numberKeyCommit: true,
                hasCommand: optionTab.hasCommand,
                hasControl: optionTab.hasControl,
                hasOption: optionTab.hasOption,
                hasShift: optionTab.hasShift
            ),
            .commitSlot(0)
        )
        XCTAssertEqual(
            WheelKeyRouting.commitKeyAction(
                keyCode: 36,
                hasCommand: optionTab.hasCommand,
                hasControl: optionTab.hasControl,
                hasOption: optionTab.hasOption
            ),
            .perform
        )

        // Adding ⇧ while holding Left ⌥ reverses Tab direction (⇧Tab).
        let optionShiftTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: false,
            hasOption: true,
            hasShift: true,
            heldSummonModifiers: optionHeld
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: optionShiftTab.hasCommand,
                hasControl: optionShiftTab.hasControl,
                hasOption: optionShiftTab.hasOption
            ),
            .perform
        )
        XCTAssertTrue(optionShiftTab.hasShift)

        // Unrelated system chords while holding Left ⌥ (⌘⌥Esc, ⌘Tab, ⌃Tab, ⌃←) STILL pass through.
        let optionCmd = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: optionHeld
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: optionCmd.hasCommand,
                hasControl: optionCmd.hasControl,
                hasOption: optionCmd.hasOption
            ),
            .passThrough
        )
        XCTAssertEqual(
            WheelKeyRouting.escapeKeyAction(
                hasCommand: optionCmd.hasCommand,
                hasControl: optionCmd.hasControl,
                hasOption: optionCmd.hasOption
            ),
            .passThrough
        )

        // 3. Holding primary hotkey ⌥⌘Space: Tab & ⇧Tab cycle profiles while ⌃Tab still passes through.
        let hotkeyHeld = WheelKeyRouting.heldSummonModifiers(
            isHotkeyHeld: true,
            hotkeyModifiers: [.option, .command],
            isDoubleTapHeld: false,
            doubleTapTrigger: .leftOption
        )
        let hotkeyTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: hotkeyHeld
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: hotkeyTab.hasCommand,
                hasControl: hotkeyTab.hasControl,
                hasOption: hotkeyTab.hasOption
            ),
            .perform
        )
        XCTAssertFalse(hotkeyTab.hasShift)

        let hotkeyCtrlTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: true,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: hotkeyHeld
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: hotkeyCtrlTab.hasCommand,
                hasControl: hotkeyCtrlTab.hasControl,
                hasOption: hotkeyCtrlTab.hasOption
            ),
            .passThrough
        )

        // 4. Holding a ⇧-inclusive hotkey (⇧⌘Space) strips ⇧ so Tab still cycles forward.
        let shiftHotkeyHeld = WheelKeyRouting.heldSummonModifiers(
            isHotkeyHeld: true,
            hotkeyModifiers: [.shift, .command],
            isDoubleTapHeld: false,
            doubleTapTrigger: .leftOption
        )
        let shiftHotkeyTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: true,
            heldSummonModifiers: shiftHotkeyHeld
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: shiftHotkeyTab.hasCommand,
                hasControl: shiftHotkeyTab.hasControl,
                hasOption: shiftHotkeyTab.hasOption
            ),
            .perform
        )
        XCTAssertFalse(shiftHotkeyTab.hasShift)

        // 5. ALL mode after releasing Space while ⌥⌘ remain held:
        //    `isHotkeyHeld` becomes false on Space release, yet residual
        //    `sessionSummonModifiers` stays `[.option, .command]` until lifted
        //    so Tab keeps cycling cleanly out of ALL, and clears to `[]` once
        //    ⌥⌘ are released so system chords remain protected.
        var sessionMods: HotkeyModifiers = [.option, .command]
        sessionMods = WheelKeyRouting.remainingSessionSummonModifiers(
            sessionModifiers: sessionMods,
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false
        )
        XCTAssertEqual(sessionMods, [.option, .command])
        let allHeldMods = WheelKeyRouting.heldSummonModifiers(
            isHotkeyHeld: false,
            hotkeyModifiers: [.option, .command],
            isDoubleTapHeld: false,
            doubleTapTrigger: .leftOption,
            sessionSummonModifiers: sessionMods
        )
        let allTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: allHeldMods
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: allTab.hasCommand,
                hasControl: allTab.hasControl,
                hasOption: allTab.hasOption
            ),
            .perform
        )

        // Lifting ⌘ narrows residual modifiers to `[.option]` so ⌘Tab passes through.
        sessionMods = WheelKeyRouting.remainingSessionSummonModifiers(
            sessionModifiers: sessionMods,
            hasCommand: false,
            hasControl: false,
            hasOption: true,
            hasShift: false
        )
        XCTAssertEqual(sessionMods, [.option])
        let liftedCmdTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: WheelKeyRouting.heldSummonModifiers(
                isHotkeyHeld: false,
                hotkeyModifiers: [.option, .command],
                isDoubleTapHeld: false,
                doubleTapTrigger: .leftOption,
                sessionSummonModifiers: sessionMods
            )
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: liftedCmdTab.hasCommand,
                hasControl: liftedCmdTab.hasControl,
                hasOption: liftedCmdTab.hasOption
            ),
            .passThrough
        )

        // Lifting both ⌥ and ⌘ clears residual modifiers completely.
        sessionMods = WheelKeyRouting.remainingSessionSummonModifiers(
            sessionModifiers: sessionMods,
            hasCommand: false,
            hasControl: false,
            hasOption: false,
            hasShift: false
        )
        XCTAssertEqual(sessionMods, [])

        // 6. Session-scoped Tab modifiers survive lifting & re-pressing Left ⌥ in ALL
        //    so ⌥+Tab and ⌥⇧+Tab still cycle out of ALL, while ⌃Tab / ⌘Tab stay untouched.
        let retainedDoubleTapSession = WheelKeyRouting.heldSummonModifiers(
            isHotkeyHeld: false,
            hotkeyModifiers: [.option, .command],
            isDoubleTapHeld: false,
            doubleTapTrigger: .leftOption,
            sessionSummonModifiers: WheelKeyRouting.doubleTapTriggerModifiers(.leftOption)
        )
        XCTAssertEqual(retainedDoubleTapSession, [.option])
        let repressesOptionTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: retainedDoubleTapSession
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: repressesOptionTab.hasCommand,
                hasControl: repressesOptionTab.hasControl,
                hasOption: repressesOptionTab.hasOption
            ),
            .perform
        )
        let repressesOptionShiftTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: false,
            hasOption: true,
            hasShift: true,
            heldSummonModifiers: retainedDoubleTapSession
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: repressesOptionShiftTab.hasCommand,
                hasControl: repressesOptionShiftTab.hasControl,
                hasOption: repressesOptionShiftTab.hasOption
            ),
            .perform
        )
        XCTAssertTrue(repressesOptionShiftTab.hasShift)
        let unrelatedCtrlTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: true,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: retainedDoubleTapSession
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: unrelatedCtrlTab.hasCommand,
                hasControl: unrelatedCtrlTab.hasControl,
                hasOption: unrelatedCtrlTab.hasOption
            ),
            .passThrough
        )
    }

    // MARK: - GridScrollRouting

    func test_gridScrollRouting_shiftScrollConvertsVerticalToHorizontalAcrossPreciseAndDiscreteMice() {
        // 1. Precise / smooth-scroll mouse without Shift keeps 2D pan untouched.
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: 4,
                deltaY: -18,
                hasPreciseScrollingDeltas: true,
                hasPhase: true,
                hasMomentumPhase: false,
                hasShift: false
            ),
            .pan(delta: CGSize(width: 4, height: -18), usesDiscreteEndPhase: false)
        )

        // 2. Smooth-scroll mouse with Shift (driver keeps movement in deltaY) -> horizontal pan.
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: 0,
                deltaY: -18,
                hasPreciseScrollingDeltas: true,
                hasPhase: true,
                hasMomentumPhase: false,
                hasShift: true
            ),
            .pan(delta: CGSize(width: -18, height: 0), usesDiscreteEndPhase: false)
        )
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: 1,
                deltaY: 22,
                hasPreciseScrollingDeltas: true,
                hasPhase: true,
                hasMomentumPhase: false,
                hasShift: true
            ),
            .pan(delta: CGSize(width: 22, height: 0), usesDiscreteEndPhase: false)
        )

        // 3. Smooth-scroll mouse with Shift where macOS already swapped axis into deltaX -> preserved.
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: -18,
                deltaY: 0,
                hasPreciseScrollingDeltas: true,
                hasPhase: true,
                hasMomentumPhase: false,
                hasShift: true
            ),
            .pan(delta: CGSize(width: -18, height: 0), usesDiscreteEndPhase: false)
        )

        // 4. Zero-delta phase-end event with Shift still routes .pan(.zero) for rubber-band snap-back.
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: 0,
                deltaY: 0,
                hasPreciseScrollingDeltas: true,
                hasPhase: true,
                hasMomentumPhase: false,
                hasShift: true
            ),
            .pan(delta: .zero, usesDiscreteEndPhase: false)
        )

        // 5. Phased non-precise gesture scales by 12x and remaps vertical -> horizontal under Shift.
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: 0,
                deltaY: -2,
                hasPreciseScrollingDeltas: false,
                hasPhase: true,
                hasMomentumPhase: false,
                hasShift: true
            ),
            .pan(delta: CGSize(width: -24, height: 0), usesDiscreteEndPhase: false)
        )

        // 6. Classic discrete mouse wheel without Shift: vertical zooms, horizontal pans.
        if case .zoom(let factor) = GridScrollRouting.resolve(
            deltaX: 0,
            deltaY: 2,
            hasPreciseScrollingDeltas: false,
            hasPhase: false,
            hasMomentumPhase: false,
            hasShift: false
        ) {
            XCTAssertEqual(factor, exp(0.22), accuracy: 0.0001)
        } else {
            XCTFail("expected discrete vertical wheel without Shift to zoom")
        }
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: -2,
                deltaY: 0,
                hasPreciseScrollingDeltas: false,
                hasPhase: false,
                hasMomentumPhase: false,
                hasShift: false
            ),
            .pan(delta: CGSize(width: -56, height: 0), usesDiscreteEndPhase: true)
        )

        // 7. Classic discrete mouse wheel with Shift: both unswapped deltaY and OS-swapped deltaX pan horizontally.
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: 0,
                deltaY: -2,
                hasPreciseScrollingDeltas: false,
                hasPhase: false,
                hasMomentumPhase: false,
                hasShift: true
            ),
            .pan(delta: CGSize(width: -56, height: 0), usesDiscreteEndPhase: true)
        )
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: 3,
                deltaY: 0,
                hasPreciseScrollingDeltas: false,
                hasPhase: false,
                hasMomentumPhase: false,
                hasShift: true
            ),
            .pan(delta: CGSize(width: 84, height: 0), usesDiscreteEndPhase: true)
        )
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: 0,
                deltaY: 0,
                hasPreciseScrollingDeltas: false,
                hasPhase: false,
                hasMomentumPhase: false,
                hasShift: true
            ),
            .ignore
        )

        // 8. Non-finite deltas are safely ignored.
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: .nan,
                deltaY: 1,
                hasPreciseScrollingDeltas: true,
                hasPhase: true,
                hasMomentumPhase: false,
                hasShift: true
            ),
            .ignore
        )
        XCTAssertEqual(
            GridScrollRouting.resolve(
                deltaX: 0,
                deltaY: .infinity,
                hasPreciseScrollingDeltas: false,
                hasPhase: false,
                hasMomentumPhase: false,
                hasShift: true
            ),
            .ignore
        )
    }

    // MARK: - LauncherLocalGestureRoutingPolicy

    func test_localGridGesturePolicy_routesGridPanelAndBlocksSecondaryWindows() {
        let displayAPanel = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let displayACenter = CGPoint(x: 864, y: 558)
        let displayBPoint = CGPoint(x: 2200, y: 500)

        // Direct event targeting the ALL grid panel routes even if frame is nil or pointer moved.
        XCTAssertTrue(
            LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                isGridMode: true,
                isGridContextMenuOpen: false,
                isProfileMenuOpen: false,
                hasTargetWindow: true,
                isTargetGridPanel: true,
                gridPanelFrame: displayAPanel,
                pointerScreenPoint: displayACenter
            )
        )
        XCTAssertTrue(
            LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                isGridMode: true,
                isGridContextMenuOpen: false,
                isProfileMenuOpen: false,
                hasTargetWindow: true,
                isTargetGridPanel: true,
                gridPanelFrame: nil,
                pointerScreenPoint: displayBPoint
            )
        )

        // Local event targeting a secondary Halo window (Settings, Studio, Practice, Welcome, Pin Picker)
        // on Display B OR Display A must pass through untouched.
        for point in [displayBPoint, displayACenter] {
            XCTAssertFalse(
                LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                    isGridMode: true,
                    isGridContextMenuOpen: false,
                    isProfileMenuOpen: false,
                    hasTargetWindow: true,
                    isTargetGridPanel: false,
                    gridPanelFrame: displayAPanel,
                    pointerScreenPoint: point
                ),
                "Secondary Halo window gesture at \(point) must pass through instead of routing to ALL"
            )
        }
    }

    func test_localGridGesturePolicy_windowlessFallbackUsesGridPanelFrameAndRejectsInvalidInputs() {
        let displayAPanel = CGRect(x: 0, y: 0, width: 1728, height: 1117)

        // Window-less local gestures inside or on inclusive edges of Display A route to ALL.
        for insidePoint in [
            CGPoint(x: 864, y: 558),
            CGPoint(x: 0, y: 0),
            CGPoint(x: 1728, y: 1117),
            CGPoint(x: 0, y: 1117),
            CGPoint(x: 1728, y: 0),
        ] {
            XCTAssertTrue(
                LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                    isGridMode: true,
                    isGridContextMenuOpen: false,
                    isProfileMenuOpen: false,
                    hasTargetWindow: false,
                    isTargetGridPanel: false,
                    gridPanelFrame: displayAPanel,
                    pointerScreenPoint: insidePoint
                ),
                "Expected window-less gesture at \(insidePoint) on Display A to route to ALL"
            )
        }

        // Window-less local gestures on Display B do not route to ALL (even if isTargetGridPanel were true).
        for outsidePoint in [
            CGPoint(x: 2100, y: 500),
            CGPoint(x: -400, y: 300),
            CGPoint(x: 1728.5, y: 500),
        ] {
            XCTAssertFalse(
                LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                    isGridMode: true,
                    isGridContextMenuOpen: false,
                    isProfileMenuOpen: false,
                    hasTargetWindow: false,
                    isTargetGridPanel: true,
                    gridPanelFrame: displayAPanel,
                    pointerScreenPoint: outsidePoint
                ),
                "Expected window-less gesture at \(outsidePoint) on Display B to pass through"
            )
        }

        // Nil or degenerate panel frames reject window-less gestures.
        let degenerateFrames: [CGRect?] = [
            nil,
            .zero,
            .null,
            .infinite,
            CGRect(x: 0, y: 0, width: 0, height: 100),
            CGRect(x: 0, y: 0, width: 100, height: -50),
            CGRect(x: CGFloat.nan, y: 0, width: 1728, height: 1117),
            CGRect(x: CGFloat.greatestFiniteMagnitude, y: 0, width: CGFloat.greatestFiniteMagnitude, height: 1117),
        ]
        for frame in degenerateFrames {
            XCTAssertFalse(
                LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                    isGridMode: true,
                    isGridContextMenuOpen: false,
                    isProfileMenuOpen: false,
                    hasTargetWindow: false,
                    isTargetGridPanel: false,
                    gridPanelFrame: frame,
                    pointerScreenPoint: CGPoint(x: 500, y: 500)
                ),
                "Degenerate gridPanelFrame \(String(describing: frame)) must not route"
            )
        }

        // Non-finite pointer points reject window-less gestures.
        for badPoint in [
            CGPoint(x: CGFloat.nan, y: 500),
            CGPoint(x: 500, y: CGFloat.infinity),
            CGPoint(x: -CGFloat.infinity, y: 500),
        ] {
            XCTAssertFalse(
                LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                    isGridMode: true,
                    isGridContextMenuOpen: false,
                    isProfileMenuOpen: false,
                    hasTargetWindow: false,
                    isTargetGridPanel: false,
                    gridPanelFrame: displayAPanel,
                    pointerScreenPoint: badPoint
                ),
                "Non-finite pointer \(badPoint) must not route"
            )
        }
    }

    func test_localGridGesturePolicy_respectsGridModeAndMenuGates() {
        let displayAPanel = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let center = CGPoint(x: 864, y: 558)

        XCTAssertFalse(
            LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                isGridMode: false,
                isGridContextMenuOpen: false,
                isProfileMenuOpen: false,
                hasTargetWindow: true,
                isTargetGridPanel: true,
                gridPanelFrame: displayAPanel,
                pointerScreenPoint: center
            )
        )
        XCTAssertFalse(
            LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                isGridMode: true,
                isGridContextMenuOpen: true,
                isProfileMenuOpen: false,
                hasTargetWindow: true,
                isTargetGridPanel: true,
                gridPanelFrame: displayAPanel,
                pointerScreenPoint: center
            )
        )
        XCTAssertFalse(
            LauncherLocalGestureRoutingPolicy.shouldRouteGridGesture(
                isGridMode: true,
                isGridContextMenuOpen: false,
                isProfileMenuOpen: true,
                hasTargetWindow: true,
                isTargetGridPanel: true,
                gridPanelFrame: displayAPanel,
                pointerScreenPoint: center
            )
        )
    }

    func test_localWheelScrollPolicy_routesWheelPanelAndSameScreen_passesThroughDisplayBSecondaryWindow() {
        let displayA = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let displayACenter = CGPoint(x: 864, y: 558)
        let displayBPoint = CGPoint(x: 2200, y: 500)

        // Direct scroll targeting the wheel panel always routes (even if wheelScreenFrame is nil).
        XCTAssertTrue(
            LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                isWheelVisible: true,
                isGridMode: false,
                isProfileMenuOpen: false,
                scrollToSwitch: true,
                hasTargetWindow: true,
                isTargetWheelPanel: true,
                wheelScreenFrame: nil,
                pointerScreenPoint: displayBPoint
            )
        )

        // Scroll targeting a secondary Halo window (e.g., Settings/Studio) on Display A
        // (such as .center summon with cursor outside the small wheel disc) still routes to Wheel.
        for sameScreenPoint in [
            displayACenter,
            CGPoint(x: 0, y: 0),
            CGPoint(x: 1728, y: 1117),
        ] {
            XCTAssertTrue(
                LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                    isWheelVisible: true,
                    isGridMode: false,
                    isProfileMenuOpen: false,
                    scrollToSwitch: true,
                    hasTargetWindow: true,
                    isTargetWheelPanel: false,
                    wheelScreenFrame: displayA,
                    pointerScreenPoint: sameScreenPoint
                ),
                "Same-screen scroll at \(sameScreenPoint) on Display A should still drive Wheel"
            )
        }

        // Scroll targeting a secondary Halo window on Display B must pass through untouched.
        for displayBPoints in [
            displayBPoint,
            CGPoint(x: -400, y: 300),
            CGPoint(x: 1728.5, y: 500),
            CGPoint(x: 500, y: 1300),
        ] {
            XCTAssertFalse(
                LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                    isWheelVisible: true,
                    isGridMode: false,
                    isProfileMenuOpen: false,
                    scrollToSwitch: true,
                    hasTargetWindow: true,
                    isTargetWheelPanel: false,
                    wheelScreenFrame: displayA,
                    pointerScreenPoint: displayBPoints
                ),
                "Display B secondary window scroll at \(displayBPoints) must pass through"
            )
        }

        // Window-less scroll uses wheelScreenFrame (and ignores isTargetWheelPanel when hasTargetWindow == false).
        XCTAssertTrue(
            LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                isWheelVisible: true,
                isGridMode: false,
                isProfileMenuOpen: false,
                scrollToSwitch: true,
                hasTargetWindow: false,
                isTargetWheelPanel: false,
                wheelScreenFrame: displayA,
                pointerScreenPoint: displayACenter
            )
        )
        XCTAssertFalse(
            LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                isWheelVisible: true,
                isGridMode: false,
                isProfileMenuOpen: false,
                scrollToSwitch: true,
                hasTargetWindow: false,
                isTargetWheelPanel: true,
                wheelScreenFrame: displayA,
                pointerScreenPoint: displayBPoint
            )
        )
    }

    func test_localWheelScrollPolicy_respectsVisibilityModeMenuScrollPrefAndInvalidInputs() {
        let displayA = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let center = CGPoint(x: 864, y: 558)

        // State and preference gates.
        XCTAssertFalse(
            LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                isWheelVisible: false,
                isGridMode: false,
                isProfileMenuOpen: false,
                scrollToSwitch: true,
                hasTargetWindow: true,
                isTargetWheelPanel: true,
                wheelScreenFrame: displayA,
                pointerScreenPoint: center
            )
        )
        XCTAssertFalse(
            LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                isWheelVisible: true,
                isGridMode: true,
                isProfileMenuOpen: false,
                scrollToSwitch: true,
                hasTargetWindow: true,
                isTargetWheelPanel: true,
                wheelScreenFrame: displayA,
                pointerScreenPoint: center
            )
        )
        XCTAssertFalse(
            LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                isWheelVisible: true,
                isGridMode: false,
                isProfileMenuOpen: true,
                scrollToSwitch: true,
                hasTargetWindow: true,
                isTargetWheelPanel: true,
                wheelScreenFrame: displayA,
                pointerScreenPoint: center
            )
        )
        XCTAssertFalse(
            LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                isWheelVisible: true,
                isGridMode: false,
                isProfileMenuOpen: false,
                scrollToSwitch: false,
                hasTargetWindow: true,
                isTargetWheelPanel: true,
                wheelScreenFrame: displayA,
                pointerScreenPoint: center
            )
        )

        // Nil / degenerate wheelScreenFrame rejects non-wheel-panel scrolls.
        let degenerateFrames: [CGRect?] = [
            nil,
            .zero,
            .null,
            .infinite,
            CGRect(x: 0, y: 0, width: 0, height: 100),
            CGRect(x: 0, y: 0, width: 100, height: -50),
            CGRect(x: CGFloat.nan, y: 0, width: 1728, height: 1117),
            CGRect(x: CGFloat.greatestFiniteMagnitude, y: 0, width: CGFloat.greatestFiniteMagnitude, height: 1117),
        ]
        for frame in degenerateFrames {
            XCTAssertFalse(
                LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                    isWheelVisible: true,
                    isGridMode: false,
                    isProfileMenuOpen: false,
                    scrollToSwitch: true,
                    hasTargetWindow: true,
                    isTargetWheelPanel: false,
                    wheelScreenFrame: frame,
                    pointerScreenPoint: center
                ),
                "Degenerate wheelScreenFrame \(String(describing: frame)) must not route"
            )
        }

        // Non-finite pointer points reject non-wheel-panel scrolls.
        for badPoint in [
            CGPoint(x: CGFloat.nan, y: 500),
            CGPoint(x: 500, y: CGFloat.infinity),
            CGPoint(x: -CGFloat.infinity, y: 500),
        ] {
            XCTAssertFalse(
                LauncherLocalGestureRoutingPolicy.shouldRouteWheelScroll(
                    isWheelVisible: true,
                    isGridMode: false,
                    isProfileMenuOpen: false,
                    scrollToSwitch: true,
                    hasTargetWindow: true,
                    isTargetWheelPanel: false,
                    wheelScreenFrame: displayA,
                    pointerScreenPoint: badPoint
                ),
                "Non-finite pointer \(badPoint) must not route"
            )
        }
    }

    // MARK: - LauncherSlotRefreshPolicy

    func test_slotRefreshPolicy_defersOnlyWhileLaunchCommitIsInFlight() {
        // 1-arg default (`isGridMode: false`) compatibility
        XCTAssertTrue(
            LauncherSlotRefreshPolicy.shouldDeferRefresh(isLaunchCommitInFlight: true),
            "slot refreshes must defer during an active cold-launch commit dwell"
        )
        XCTAssertFalse(
            LauncherSlotRefreshPolicy.shouldDeferRefresh(isLaunchCommitInFlight: false),
            "slot refreshes must run immediately when no cold-launch commit dwell is in flight and ALL is closed"
        )
    }

    func test_slotRefreshPolicy_defersDuringLaunchCommitOrGridMode_truthTable() {
        let cases: [(inFlight: Bool, gridMode: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true,  true),
            (true,  false, true),
            (true,  true,  true),
        ]

        XCTAssertEqual(cases.count, 4)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.inFlight ? 2 : 0) | (c.gridMode ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherSlotRefreshPolicy.shouldDeferRefresh(
                    isLaunchCommitInFlight: c.inFlight,
                    isGridMode: c.gridMode
                ),
                c.expected,
                "Mismatch for isLaunchCommitInFlight=\(c.inFlight), isGridMode=\(c.gridMode)"
            )
        }
        XCTAssertEqual(seen.count, 4, "Truth table must cover all 4 combinations")
    }

    func test_slotRefreshPolicy_shouldDeferActivationRefresh_exhaustive8CombinationTruthTable() {
        let cases: [(inFlight: Bool, gridMode: Bool, wheelVisible: Bool, expected: Bool)] = [
            (false, false, false, false),
            (false, false, true,  true),
            (false, true,  false, true),
            (false, true,  true,  true),
            (true,  false, false, true),
            (true,  false, true,  true),
            (true,  true,  false, true),
            (true,  true,  true,  true),
        ]

        XCTAssertEqual(cases.count, 8)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.inFlight ? 4 : 0) | (c.gridMode ? 2 : 0) | (c.wheelVisible ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherSlotRefreshPolicy.shouldDeferActivationRefresh(
                    isLaunchCommitInFlight: c.inFlight,
                    isGridMode: c.gridMode,
                    isWheelVisible: c.wheelVisible
                ),
                c.expected,
                "Mismatch for isLaunchCommitInFlight=\(c.inFlight), isGridMode=\(c.gridMode), isWheelVisible=\(c.wheelVisible)"
            )
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 combinations")
    }

    func test_slotRefreshPolicy_shouldDeferPreferencesRefresh_exhaustive16CombinationTruthTable() {
        var seen = Set<Int>()
        for slotsPrefsChanged in [false, true] {
            for inFlight in [false, true] {
                for gridMode in [false, true] {
                    for wheelVisible in [false, true] {
                        let mask = (slotsPrefsChanged ? 8 : 0)
                            | (inFlight ? 4 : 0)
                            | (gridMode ? 2 : 0)
                            | (wheelVisible ? 1 : 0)
                        seen.insert(mask)

                        let expected = inFlight || gridMode || (!slotsPrefsChanged && wheelVisible)
                        XCTAssertEqual(
                            LauncherSlotRefreshPolicy.shouldDeferPreferencesRefresh(
                                slotsPrefsChanged: slotsPrefsChanged,
                                isLaunchCommitInFlight: inFlight,
                                isGridMode: gridMode,
                                isWheelVisible: wheelVisible
                            ),
                            expected,
                            "Mismatch for slotsPrefsChanged=\(slotsPrefsChanged) inFlight=\(inFlight) gridMode=\(gridMode) wheelVisible=\(wheelVisible)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(seen.count, 16, "Truth table must cover all 16 combinations")
    }

    func test_slotRefreshPolicy_runningAppsRefreshAction_exhaustive32CombinationTruthTable() {
        var seen = Set<Int>()
        for inFlight in [false, true] {
            for gridMode in [false, true] {
                for wheelVisible in [false, true] {
                    for hasDynamic in [false, true] {
                        for activeDynamic in [false, true] {
                            let mask = (inFlight ? 16 : 0)
                                | (gridMode ? 8 : 0)
                                | (wheelVisible ? 4 : 0)
                                | (hasDynamic ? 2 : 0)
                                | (activeDynamic ? 1 : 0)
                            seen.insert(mask)

                            let expected: LauncherSlotRefreshPolicy.RunningAppsRefreshAction
                            if inFlight || gridMode {
                                expected = .deferRefresh
                            } else if activeDynamic {
                                expected = wheelVisible ? .refreshRunStatesAndDeferEnvelope : .refreshSlots
                            } else if hasDynamic {
                                expected = wheelVisible
                                    ? .refreshRunStatesAndDeferEnvelope
                                    : .refreshEnvelopeAndRunStates
                            } else {
                                expected = .refreshRunStatesOnly
                            }

                            XCTAssertEqual(
                                LauncherSlotRefreshPolicy.runningAppsRefreshAction(
                                    isLaunchCommitInFlight: inFlight,
                                    isGridMode: gridMode,
                                    isWheelVisible: wheelVisible,
                                    hasDynamicProfile: hasDynamic,
                                    activeProfileIsDynamic: activeDynamic
                                ),
                                expected,
                                "Mismatch for inFlight=\(inFlight) gridMode=\(gridMode) wheelVisible=\(wheelVisible) hasDynamic=\(hasDynamic) activeDynamic=\(activeDynamic)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seen.count, 32, "Truth table must cover all 32 combinations")
    }

    // MARK: - LauncherGridCommitPolicy

    func test_gridCommitPolicy_exhaustive32CombinationTruthTable() {
        let committingStates: [String?] = [nil, "com.apple.Finder"]
        let selectedStates: [String?] = [nil, "com.apple.Safari"]
        var seen = Set<Int>()

        for (cIdx, committingID) in committingStates.enumerated() {
            for (sIdx, selectedID) in selectedStates.enumerated() {
                for hasActiveSearch in [false, true] {
                    for runningOnlyFilter in [false, true] {
                        for isLoading in [false, true] {
                            let mask = (cIdx << 4)
                                | (sIdx << 3)
                                | (hasActiveSearch ? 4 : 0)
                                | (runningOnlyFilter ? 2 : 0)
                                | (isLoading ? 1 : 0)
                            seen.insert(mask)

                            let expected: LauncherGridCommitPolicy.Action
                            if committingID != nil {
                                expected = .ignoreInFlightCommit
                            } else if let selectedID {
                                expected = .commit(selectedID)
                            } else if !hasActiveSearch && !runningOnlyFilter && !isLoading {
                                expected = .dismissEmpty
                            } else {
                                expected = .keepOpen
                            }

                            XCTAssertEqual(
                                LauncherGridCommitPolicy.resolve(
                                    committingBundleID: committingID,
                                    selectedBundleID: selectedID,
                                    hasActiveSearch: hasActiveSearch,
                                    runningOnlyFilter: runningOnlyFilter,
                                    isLoading: isLoading
                                ),
                                expected,
                                "Mismatch for committing=\(String(describing: committingID)) selected=\(String(describing: selectedID)) search=\(hasActiveSearch) runningOnly=\(runningOnlyFilter) loading=\(isLoading)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(seen.count, 32, "Truth table must cover all 32 combinations")
    }

    // MARK: - LauncherOnboardingTransitionPolicy

    func test_onboardingTransitionPolicy_dismissesOnlyWhenEnteringGridMode() {
        XCTAssertTrue(
            LauncherOnboardingTransitionPolicy.shouldDismissOverlay(enteringGridMode: true),
            "entering fullscreen ALL Launchpad must dismiss any active Wheel OnboardingOverlay"
        )
        XCTAssertFalse(
            LauncherOnboardingTransitionPolicy.shouldDismissOverlay(enteringGridMode: false),
            "staying outside grid mode must not force-dismiss OnboardingOverlay"
        )
    }

    // MARK: - LauncherScrollAnchorPolicy

    private func makeTestSlot(id: Int, bundleID: String?) -> HaloSlot {
        let color = IdentityColor(lightness: 0.6, chroma: 0.15, hue: 180)
        if let bundleID {
            return HaloSlot(
                id: id,
                app: AppRef(bundleID: bundleID, name: bundleID),
                identityColor: color,
                runState: .running,
                isPinned: true
            )
        }
        return HaloSlot.emptySlot(id: id, fallback: color)
    }

    func test_scrollAnchorPolicy_returnsNilWhenHighlightDisabled() {
        let slots = [
            makeTestSlot(id: 0, bundleID: "com.apple.Safari"),
            makeTestSlot(id: 1, bundleID: "com.apple.finder"),
        ]
        XCTAssertNil(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: false,
                summonOriginBundleID: "com.apple.Safari",
                lastFrontmostBundleID: "com.apple.finder",
                slotCount: 6,
                slots: slots
            )
        )
    }

    func test_scrollAnchorPolicy_prefersSummonOriginOverStaleOrNilLastFrontmost() {
        let slots = [
            makeTestSlot(id: 0, bundleID: "com.apple.finder"),
            makeTestSlot(id: 2, bundleID: "com.apple.Safari"),
            makeTestSlot(id: 4, bundleID: "com.apple.Terminal"),
        ]

        // Prefer summonOriginBundleID over a stale lastFrontmostBundleID.
        XCTAssertEqual(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.apple.Safari",
                lastFrontmostBundleID: "com.apple.finder",
                slotCount: 6,
                slots: slots
            ),
            2
        )

        // Works when lastFrontmostBundleID is nil and trims surrounding whitespace.
        XCTAssertEqual(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "  com.apple.Terminal \n",
                lastFrontmostBundleID: nil,
                slotCount: 6,
                slots: slots
            ),
            4
        )

        // When summonOriginBundleID is non-empty but not on the wheel, do NOT fall back to a stale app.
        XCTAssertNil(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.example.NotOnWheel",
                lastFrontmostBundleID: "com.apple.finder",
                slotCount: 6,
                slots: slots
            )
        )
    }

    func test_scrollAnchorPolicy_fallsBackToLastFrontmostWhenOriginIsNilOrBlank() {
        let slots = [
            makeTestSlot(id: 0, bundleID: nil),
            makeTestSlot(id: 3, bundleID: "com.apple.finder"),
        ]

        XCTAssertEqual(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: nil,
                lastFrontmostBundleID: "com.apple.finder",
                slotCount: 6,
                slots: slots
            ),
            3
        )
        XCTAssertEqual(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "   \t\n ",
                lastFrontmostBundleID: " com.apple.finder ",
                slotCount: 6,
                slots: slots
            ),
            3
        )

        // Both nil or blank -> nil.
        XCTAssertNil(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: nil,
                lastFrontmostBundleID: nil,
                slotCount: 6,
                slots: slots
            )
        )
        XCTAssertNil(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "  ",
                lastFrontmostBundleID: "\n\t",
                slotCount: 6,
                slots: slots
            )
        )
    }

    func test_scrollAnchorPolicy_returnsSlotIDNotArrayIndexWhenSlotsAreOutOfOrder() {
        // Array indices are 0, 1, 2 while stable slot IDs are 5, 1, 3.
        let outOfOrderSlots = [
            makeTestSlot(id: 5, bundleID: "com.apple.Terminal"),
            makeTestSlot(id: 1, bundleID: "com.apple.Safari"),
            makeTestSlot(id: 3, bundleID: "com.apple.finder"),
        ]

        XCTAssertEqual(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.apple.Terminal",
                lastFrontmostBundleID: nil,
                slotCount: 6,
                slots: outOfOrderSlots
            ),
            5,
            "must return slot.id (5), not positional array index (0)"
        )
        XCTAssertEqual(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.apple.finder",
                lastFrontmostBundleID: nil,
                slotCount: 6,
                slots: outOfOrderSlots
            ),
            3,
            "must return slot.id (3), not positional array index (2)"
        )
    }

    func test_scrollAnchorPolicy_rejectsOutOfBoundsSlotIDsAndNonPositiveSlotCount() {
        let slots = [
            makeTestSlot(id: -1, bundleID: "com.example.Negative"),
            makeTestSlot(id: 6, bundleID: "com.example.AtUpperBound"),
            makeTestSlot(id: 9, bundleID: "com.example.BeyondUpperBound"),
            makeTestSlot(id: 2, bundleID: "com.apple.Safari"),
        ]

        // Negative slot.id -> nil.
        XCTAssertNil(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.example.Negative",
                lastFrontmostBundleID: nil,
                slotCount: 6,
                slots: slots
            )
        )
        // slot.id == slotCount -> nil.
        XCTAssertNil(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.example.AtUpperBound",
                lastFrontmostBundleID: nil,
                slotCount: 6,
                slots: slots
            )
        )
        // slot.id > slotCount -> nil.
        XCTAssertNil(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.example.BeyondUpperBound",
                lastFrontmostBundleID: nil,
                slotCount: 6,
                slots: slots
            )
        )
        // slotCount <= 0 -> nil even when a valid slot exists.
        XCTAssertNil(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.apple.Safari",
                lastFrontmostBundleID: nil,
                slotCount: 0,
                slots: slots
            )
        )
        XCTAssertNil(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.apple.Safari",
                lastFrontmostBundleID: nil,
                slotCount: -3,
                slots: slots
            )
        )
        // In-range slot still resolves when slotCount is valid.
        XCTAssertEqual(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.apple.Safari",
                lastFrontmostBundleID: nil,
                slotCount: 6,
                slots: slots
            ),
            2
        )
    }

    // MARK: - LauncherSuspendPolicy

    func test_suspendPolicy_shouldReplayDeferredWorkOnHidden() {
        XCTAssertTrue(
            LauncherSuspendPolicy.shouldReplayDeferredWorkOnHidden(isSystemSuspended: false),
            "deferred post-hidden work must replay normally when the system is awake"
        )
        XCTAssertFalse(
            LauncherSuspendPolicy.shouldReplayDeferredWorkOnHidden(isSystemSuspended: true),
            "deferred post-hidden work must NOT replay during system suspend/lock"
        )
    }

    func test_suspendPolicy_shouldHandleScreenParametersChange() {
        XCTAssertTrue(
            LauncherSuspendPolicy.shouldHandleScreenParametersChange(isSystemSuspended: false),
            "screen parameter changes must schedule display topology checks when awake"
        )
        XCTAssertFalse(
            LauncherSuspendPolicy.shouldHandleScreenParametersChange(isSystemSuspended: true),
            "screen parameter changes must defer while suspended/locked instead of spawning timers"
        )
    }

    func test_suspendPolicy_shouldHandleWorkspaceLifecycleEvent() {
        XCTAssertTrue(
            LauncherSuspendPolicy.shouldHandleWorkspaceLifecycleEvent(isSystemSuspended: false),
            "workspace activation/launch/terminate events must run normally when awake"
        )
        XCTAssertFalse(
            LauncherSuspendPolicy.shouldHandleWorkspaceLifecycleEvent(isSystemSuspended: true),
            "workspace lifecycle events must defer heavy refresh/warmup work while suspended/locked"
        )
    }

    func test_suspendPolicy_shouldStartIconWarmup() {
        XCTAssertTrue(
            LauncherSuspendPolicy.shouldStartIconWarmup(isSystemSuspended: false),
            "background icon warmup tasks may start when the system is awake"
        )
        XCTAssertFalse(
            LauncherSuspendPolicy.shouldStartIconWarmup(isSystemSuspended: true),
            "background icon warmup tasks must not start while suspended/locked"
        )
    }

    func test_suspendPolicy_shouldStorePrefetchedRunningIDs_exhaustive8CombinationTruthTable() {
        let cases: [(suspended: Bool, cancelled: Bool, matchingGen: Bool, expected: Bool)] = [
            (false, false, false, false),
            (false, false, true,  true),
            (false, true,  false, false),
            (false, true,  true,  false),
            (true,  false, false, false),
            (true,  false, true,  false),
            (true,  true,  false, false),
            (true,  true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 8)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.suspended ? 4 : 0) | (c.cancelled ? 2 : 0) | (c.matchingGen ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherSuspendPolicy.shouldStorePrefetchedRunningIDs(
                    isSystemSuspended: c.suspended,
                    isTaskCancelled: c.cancelled,
                    isMatchingGeneration: c.matchingGen
                ),
                c.expected,
                "Mismatch for suspended=\(c.suspended) cancelled=\(c.cancelled) matchingGen=\(c.matchingGen)"
            )
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 combinations")
    }

    func test_suspendPolicy_shouldReplayDeferredWorkOnResume_exhaustive16CombinationTruthTable() {
        let cases: [(hidden: Bool, gridMode: Bool, pendingRefresh: Bool, deferredActivation: Bool, expected: Bool)] = [
            (false, false, false, false, false),
            (false, false, false, true,  false),
            (false, false, true,  false, false),
            (false, false, true,  true,  false),
            (false, true,  false, false, false),
            (false, true,  false, true,  false),
            (false, true,  true,  false, false),
            (false, true,  true,  true,  false),
            (true,  false, false, false, false),
            (true,  false, false, true,  true),
            (true,  false, true,  false, true),
            (true,  false, true,  true,  true),
            (true,  true,  false, false, false),
            (true,  true,  false, true,  false),
            (true,  true,  true,  false, false),
            (true,  true,  true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 16)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.hidden ? 8 : 0)
                | (c.gridMode ? 4 : 0)
                | (c.pendingRefresh ? 2 : 0)
                | (c.deferredActivation ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherSuspendPolicy.shouldReplayDeferredWorkOnResume(
                    isLauncherHidden: c.hidden,
                    isGridMode: c.gridMode,
                    hasPendingSlotRefresh: c.pendingRefresh,
                    hasDeferredActivation: c.deferredActivation
                ),
                c.expected,
                "Mismatch for hidden=\(c.hidden) gridMode=\(c.gridMode) pendingRefresh=\(c.pendingRefresh) deferredActivation=\(c.deferredActivation)"
            )
        }
        XCTAssertEqual(seen.count, 16, "Truth table must cover all 16 combinations")
    }

    func test_suspendPolicy_shouldRunDoubleTapMonitor_exhaustive4CombinationTruthTable() {
        let cases: [(suspended: Bool, triggersPaused: Bool, expected: Bool)] = [
            (false, false, true),
            (false, true,  false),
            (true,  false, false),
            (true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 4)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.suspended ? 2 : 0) | (c.triggersPaused ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherSuspendPolicy.shouldRunDoubleTapMonitor(
                    isSystemSuspended: c.suspended,
                    triggersPaused: c.triggersPaused
                ),
                c.expected,
                "Mismatch for suspended=\(c.suspended) triggersPaused=\(c.triggersPaused)"
            )
        }
        XCTAssertEqual(seen.count, 4, "Truth table must cover all 4 combinations")
    }

    // MARK: - LauncherSlotLookupPolicy

    func test_slotLookupPolicy_resolvesDenseSlotsAndHandlesEmptyOrMissing() {
        let denseSlots = [
            makeTestSlot(id: 0, bundleID: "com.apple.finder"),
            makeTestSlot(id: 1, bundleID: "com.apple.Safari"),
            makeTestSlot(id: 2, bundleID: nil),
        ]

        XCTAssertEqual(
            LauncherSlotLookupPolicy.slot(withID: 0, in: denseSlots, slotCount: 3)?.app?.bundleID,
            "com.apple.finder"
        )
        XCTAssertEqual(
            LauncherSlotLookupPolicy.slot(withID: 1, in: denseSlots, slotCount: 3)?.app?.bundleID,
            "com.apple.Safari"
        )
        let emptySlot = LauncherSlotLookupPolicy.slot(withID: 2, in: denseSlots, slotCount: 3)
        XCTAssertEqual(emptySlot?.id, 2)
        XCTAssertNil(emptySlot?.app)
        XCTAssertNil(LauncherSlotLookupPolicy.slot(withID: 0, in: [], slotCount: 4))
        XCTAssertNil(LauncherSlotLookupPolicy.slot(withID: 3, in: denseSlots, slotCount: 4))
    }

    func test_slotLookupPolicy_matchesStableSlotIDNotArrayIndexWhenOutOfOrder() {
        // Array indices are 0, 1, 2 while stable slot IDs are 5, 1, 3.
        let outOfOrderSlots = [
            makeTestSlot(id: 5, bundleID: "com.apple.Terminal"),
            makeTestSlot(id: 1, bundleID: "com.apple.Safari"),
            makeTestSlot(id: 3, bundleID: "com.apple.finder"),
        ]

        XCTAssertEqual(
            LauncherSlotLookupPolicy.slot(withID: 5, in: outOfOrderSlots, slotCount: 6)?.app?.bundleID,
            "com.apple.Terminal",
            "must match slot.id == 5 rather than array index"
        )
        XCTAssertEqual(
            LauncherSlotLookupPolicy.slot(withID: 1, in: outOfOrderSlots, slotCount: 6)?.app?.bundleID,
            "com.apple.Safari"
        )
        XCTAssertEqual(
            LauncherSlotLookupPolicy.slot(withID: 3, in: outOfOrderSlots, slotCount: 6)?.app?.bundleID,
            "com.apple.finder"
        )
        XCTAssertNil(
            LauncherSlotLookupPolicy.slot(withID: 0, in: outOfOrderSlots, slotCount: 6),
            "must NOT return outOfOrderSlots[0] (slot.id == 5) when looking up id == 0"
        )
        XCTAssertNil(
            LauncherSlotLookupPolicy.slot(withID: 2, in: outOfOrderSlots, slotCount: 6),
            "must NOT return outOfOrderSlots[2] (slot.id == 3) when looking up id == 2"
        )
    }

    func test_slotLookupPolicy_resolvesSparseSlotsWithIDAtOrAboveArrayCountWithinSlotCount() {
        // Only 2 slots stored in the array, with stable IDs >= slots.count (4 and 7) within slotCount (8).
        let sparseSlots = [
            makeTestSlot(id: 4, bundleID: "com.apple.Notes"),
            makeTestSlot(id: 7, bundleID: "com.apple.mail"),
        ]

        XCTAssertEqual(
            LauncherSlotLookupPolicy.slot(withID: 4, in: sparseSlots, slotCount: 8)?.app?.bundleID,
            "com.apple.Notes"
        )
        XCTAssertEqual(
            LauncherSlotLookupPolicy.slot(withID: 7, in: sparseSlots, slotCount: 8)?.app?.bundleID,
            "com.apple.mail"
        )
        XCTAssertNil(LauncherSlotLookupPolicy.slot(withID: 0, in: sparseSlots, slotCount: 8))
        XCTAssertNil(LauncherSlotLookupPolicy.slot(withID: 8, in: sparseSlots, slotCount: 8))
    }

    func test_slotLookupPolicy_rejectsOutOfBoundsIDsAndNonPositiveSlotCount() {
        let slots = [
            makeTestSlot(id: -1, bundleID: "com.example.Negative"),
            makeTestSlot(id: 0, bundleID: "com.apple.finder"),
            makeTestSlot(id: 6, bundleID: "com.example.AtUpperBound"),
            makeTestSlot(id: 9, bundleID: "com.example.BeyondUpperBound"),
        ]

        XCTAssertNil(LauncherSlotLookupPolicy.slot(withID: -1, in: slots, slotCount: 6))
        XCTAssertNil(LauncherSlotLookupPolicy.slot(withID: 6, in: slots, slotCount: 6))
        XCTAssertNil(LauncherSlotLookupPolicy.slot(withID: 9, in: slots, slotCount: 6))
        XCTAssertNil(LauncherSlotLookupPolicy.slot(withID: 0, in: slots, slotCount: 0))
        XCTAssertNil(LauncherSlotLookupPolicy.slot(withID: 0, in: slots, slotCount: -4))
        XCTAssertEqual(
            LauncherSlotLookupPolicy.slot(withID: 0, in: slots, slotCount: 6)?.app?.bundleID,
            "com.apple.finder"
        )
    }

    // MARK: - LauncherAutoSwitchDeferralPolicy

    func test_autoSwitchDeferralPolicy_shouldDeferActivation() {
        XCTAssertTrue(
            LauncherAutoSwitchDeferralPolicy.shouldDeferActivation(canAutoSwitch: false),
            "frontmost activations while Wheel or ALL is open must be deferred rather than dropped"
        )
        XCTAssertFalse(
            LauncherAutoSwitchDeferralPolicy.shouldDeferActivation(canAutoSwitch: true),
            "frontmost activations when launcher can auto-switch must run immediately"
        )
    }

    func test_autoSwitchDeferralPolicy_deferredBundleIDHandlesNormalizationSelfAndCanAutoSwitch() {
        let selfID = "com.halo.launcher"

        // Defers and trims valid third-party bundle IDs when canAutoSwitch == false.
        XCTAssertEqual(
            LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: "com.apple.dt.Xcode",
                selfBundleID: selfID,
                canAutoSwitch: false
            ),
            "com.apple.dt.Xcode"
        )
        XCTAssertEqual(
            LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: "  com.apple.Safari \n",
                selfBundleID: selfID,
                canAutoSwitch: false
            ),
            "com.apple.Safari"
        )
        XCTAssertEqual(
            LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: "com.apple.Terminal",
                selfBundleID: nil,
                canAutoSwitch: false
            ),
            "com.apple.Terminal"
        )

        // Never defers when canAutoSwitch == true.
        XCTAssertNil(
            LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: "com.apple.dt.Xcode",
                selfBundleID: selfID,
                canAutoSwitch: true
            )
        )

        // Rejects Halo itself (including case-variants and surrounding whitespace) and empty/whitespace bundle IDs.
        XCTAssertNil(
            LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: selfID,
                selfBundleID: selfID,
                canAutoSwitch: false
            )
        )
        XCTAssertNil(
            LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: "  \(selfID)  ",
                selfBundleID: " \(selfID)\n",
                canAutoSwitch: false
            )
        )
        XCTAssertNil(
            LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: "COM.HALO.LAUNCHER",
                selfBundleID: selfID,
                canAutoSwitch: false
            )
        )
        XCTAssertNil(
            LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: "  Com.Halo.Launcher \n",
                selfBundleID: selfID,
                canAutoSwitch: false
            )
        )
        XCTAssertNil(
            LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: selfID,
                selfBundleID: "  COM.HALO.LAUNCHER\t",
                canAutoSwitch: false
            )
        )
        XCTAssertNil(
            LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: "",
                selfBundleID: selfID,
                canAutoSwitch: false
            )
        )
        XCTAssertNil(
            LauncherAutoSwitchDeferralPolicy.deferredBundleID(
                for: "   \t\n ",
                selfBundleID: selfID,
                canAutoSwitch: false
            )
        )
    }

    func test_autoSwitchDeferralPolicy_shouldDiscardDeferredActivationOnGridExternalDismiss() {
        XCTAssertFalse(
            LauncherAutoSwitchDeferralPolicy.shouldDiscardDeferredActivationOnGridExternalDismiss(
                preservingForExternalClick: true
            ),
            "external-click dismissal of ALL must preserve deferred activation for post-hidden replay"
        )
        XCTAssertTrue(
            LauncherAutoSwitchDeferralPolicy.shouldDiscardDeferredActivationOnGridExternalDismiss(
                preservingForExternalClick: false
            ),
            "non-external-click ALL dismissals (e.g. Reveal in Finder, local window) must discard stale deferred activation"
        )
    }

    func test_autoSwitchDeferralPolicy_isLauncherFullyHidden_truthTable() {
        let cases: [(phaseHidden: Bool, gridMode: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true,  false),
            (true,  false, true),
            (true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 4)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.phaseHidden ? 2 : 0) | (c.gridMode ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherAutoSwitchDeferralPolicy.isLauncherFullyHidden(
                    isPhaseHidden: c.phaseHidden,
                    isGridMode: c.gridMode
                ),
                c.expected,
                "Mismatch for phaseHidden=\(c.phaseHidden) gridMode=\(c.gridMode)"
            )
        }
        XCTAssertEqual(seen.count, 4, "Truth table must cover all 4 combinations")
    }

    func test_autoSwitchDeferralPolicy_shouldReplayDeferredActivation_exhaustive16CombinationTruthTable() {
        let cases: [(phaseHidden: Bool, gridMode: Bool, suspended: Bool, hasDeferred: Bool, expected: Bool)] = [
            (false, false, false, false, false),
            (false, false, false, true,  false),
            (false, false, true,  false, false),
            (false, false, true,  true,  false),
            (false, true,  false, false, false),
            (false, true,  false, true,  false),
            (false, true,  true,  false, false),
            (false, true,  true,  true,  false),
            (true,  false, false, false, false),
            (true,  false, false, true,  true),
            (true,  false, true,  false, false),
            (true,  false, true,  true,  false),
            (true,  true,  false, false, false),
            (true,  true,  false, true,  false),
            (true,  true,  true,  false, false),
            (true,  true,  true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 16)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.phaseHidden ? 8 : 0)
                | (c.gridMode ? 4 : 0)
                | (c.suspended ? 2 : 0)
                | (c.hasDeferred ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherAutoSwitchDeferralPolicy.shouldReplayDeferredActivation(
                    isPhaseHidden: c.phaseHidden,
                    isGridMode: c.gridMode,
                    isSystemSuspended: c.suspended,
                    hasDeferredActivation: c.hasDeferred
                ),
                c.expected,
                "Mismatch for phaseHidden=\(c.phaseHidden) gridMode=\(c.gridMode) suspended=\(c.suspended) hasDeferred=\(c.hasDeferred)"
            )
        }
        XCTAssertEqual(seen.count, 16, "Truth table must cover all 16 combinations")
    }

    // MARK: - LauncherAccessibilityGuidePolicy

    func test_accessibilityGuidePolicy_shouldPresent_exhaustive8CombinationTruthTable() {
        let cases: [(isAXTrusted: Bool, hasModalWindow: Bool, isSystemSuspended: Bool, expected: Bool)] = [
            // Only present when untrusted, no app-modal window is open, and system is active.
            (false, false, false, true),
            (false, false, true,  false),
            (false, true,  false, false),
            (false, true,  true,  false),
            (true,  false, false, false),
            (true,  false, true,  false),
            (true,  true,  false, false),
            (true,  true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 8)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.isAXTrusted ? 4 : 0) | (c.hasModalWindow ? 2 : 0) | (c.isSystemSuspended ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherAccessibilityGuidePolicy.shouldPresent(
                    isAXTrusted: c.isAXTrusted,
                    hasModalWindow: c.hasModalWindow,
                    isSystemSuspended: c.isSystemSuspended
                ),
                c.expected,
                "Mismatch for isAXTrusted=\(c.isAXTrusted) hasModalWindow=\(c.hasModalWindow) isSystemSuspended=\(c.isSystemSuspended)"
            )
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 combinations")
    }

    func test_accessibilityGuidePolicy_defaultCallDoesNotCancel() {
        XCTAssertFalse(LauncherAccessibilityGuidePolicy.shouldCancelOnLauncherTransition())
    }

    func test_accessibilityGuidePolicy_shouldCancelOnLauncherTransition_exhaustive8CombinationTruthTable() {
        let cases: [(wheelSummon: Bool, localWindow: Bool, pinPicker: Bool, expected: Bool)] = [
            (false, false, false, false),
            (false, false, true,  true),
            (false, true,  false, true),
            (false, true,  true,  true),
            (true,  false, false, true),
            (true,  false, true,  true),
            (true,  true,  false, true),
            (true,  true,  true,  true),
        ]

        XCTAssertEqual(cases.count, 8)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.wheelSummon ? 4 : 0) | (c.localWindow ? 2 : 0) | (c.pinPicker ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherAccessibilityGuidePolicy.shouldCancelOnLauncherTransition(
                    isWheelSummon: c.wheelSummon,
                    isLocalWindowOpen: c.localWindow,
                    isPinPickerOpen: c.pinPicker
                ),
                c.expected,
                "Mismatch for wheelSummon=\(c.wheelSummon) localWindow=\(c.localWindow) pinPicker=\(c.pinPicker)"
            )
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 combinations")
    }

    // MARK: - LauncherArcCommitPolicy

    func test_arcCommitPolicy_canCommit_exhaustive4CombinationTruthTable() {
        let cases: [(isCommitting: Bool, hasActiveArc: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true,  true),
            (true,  false, false),
            (true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 4)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.isCommitting ? 2 : 0) | (c.hasActiveArc ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherArcCommitPolicy.canCommit(
                    isCommitting: c.isCommitting,
                    hasActiveArc: c.hasActiveArc
                ),
                c.expected,
                "Mismatch for isCommitting=\(c.isCommitting) hasActiveArc=\(c.hasActiveArc)"
            )
        }
        XCTAssertEqual(seen.count, 4, "Truth table must cover all 4 combinations")
    }

    func test_arcCommitPolicy_requiresHaloActiveForFallbackRestore() {
        XCTAssertTrue(
            LauncherArcCommitPolicy.shouldRequireHaloActiveForFallbackRestore(),
            "Failed arc commits must require Halo to remain active before restoring fallback frontmost app"
        )
    }

    // MARK: - LauncherGridReturnPolicy

    func test_gridReturnPolicy_shouldRefreshBeforeOrderFront() {
        XCTAssertTrue(
            LauncherGridReturnPolicy.shouldRefreshBeforeOrderFront(isGridModeAfterLeave: false),
            "Leaving ALL Launchpad must synchronously refresh target profile slots before ordering the Wheel front"
        )
        XCTAssertFalse(
            LauncherGridReturnPolicy.shouldRefreshBeforeOrderFront(isGridModeAfterLeave: true),
            "Must not run pre-order-front wheel refresh if grid mode is still active"
        )
    }

    func test_gridReturnPolicy_shouldSyncProfileTint() {
        let teal = IdentityColor(lightness: 0.70, chroma: 0.14, hue: 195)
        let amber = IdentityColor(lightness: 0.75, chroma: 0.16, hue: 70)

        // Identical nil or equal tint requires no redundant write.
        XCTAssertFalse(
            LauncherGridReturnPolicy.shouldSyncProfileTint(
                currentTint: nil,
                activeProfileTint: nil
            )
        )
        XCTAssertFalse(
            LauncherGridReturnPolicy.shouldSyncProfileTint(
                currentTint: teal,
                activeProfileTint: teal
            )
        )

        // Transitions between nil and a tint, or between distinct tints, must sync before orderFront.
        XCTAssertTrue(
            LauncherGridReturnPolicy.shouldSyncProfileTint(
                currentTint: nil,
                activeProfileTint: teal
            )
        )
        XCTAssertTrue(
            LauncherGridReturnPolicy.shouldSyncProfileTint(
                currentTint: teal,
                activeProfileTint: nil
            )
        )
        XCTAssertTrue(
            LauncherGridReturnPolicy.shouldSyncProfileTint(
                currentTint: teal,
                activeProfileTint: amber
            )
        )
    }

    // MARK: - PracticeArtworkSyncPolicy

    func test_practiceArtworkSyncPolicy_shouldApplyStudioArtworkUpdate() {
        let profileA = UUID()
        let profileB = UUID()

        XCTAssertTrue(
            PracticeArtworkSyncPolicy.shouldApplyStudioArtworkUpdate(
                updatedProfileID: profileA,
                practicedProfileID: profileA
            ),
            "Live Studio apply for the practiced profile must sync into Practice Arena"
        )
        XCTAssertFalse(
            PracticeArtworkSyncPolicy.shouldApplyStudioArtworkUpdate(
                updatedProfileID: profileA,
                practicedProfileID: profileB
            ),
            "Studio apply for a different profile must not overwrite the practiced profile's artwork"
        )
        XCTAssertFalse(
            PracticeArtworkSyncPolicy.shouldApplyStudioArtworkUpdate(
                updatedProfileID: profileA,
                practicedProfileID: nil
            ),
            "Studio apply must be ignored when no profile is being practiced"
        )
    }

    func test_practiceArtworkSyncPolicy_shouldUseCachedArtwork() {
        XCTAssertTrue(
            PracticeArtworkSyncPolicy.shouldUseCachedArtwork(hasCachedArtwork: true),
            "Practice Arena must reuse shared in-memory Studio artwork whenever cached"
        )
        XCTAssertFalse(
            PracticeArtworkSyncPolicy.shouldUseCachedArtwork(hasCachedArtwork: false),
            "Practice Arena must fall back to async storage load when no cached artwork is available"
        )
    }

    // MARK: - LauncherExternalActivationPolicy

    func test_externalActivationPolicy_defaultGraceWindowIs250ms() {
        XCTAssertEqual(LauncherExternalActivationPolicy.defaultSummonGraceWindow, 0.25, accuracy: 1e-12)
    }

    func test_externalActivationPolicy_booleanGuardsSuppressDismiss() {
        // Baseline: visible, idle/browsing, no menus/commits/scene launches, past grace window -> dismisses.
        XCTAssertTrue(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 101.0,
                lastSummonAt: 100.0
            )
        )

        // Hidden launcher never dismisses.
        XCTAssertFalse(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: false,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 101.0,
                lastSummonAt: 100.0
            )
        )

        // Committing phase suppresses dismiss.
        XCTAssertFalse(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: true,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 101.0,
                lastSummonAt: 100.0
            )
        )

        // Cold-launch commit dwell in flight suppresses dismiss.
        XCTAssertFalse(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: true,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 101.0,
                lastSummonAt: 100.0
            )
        )

        // Scene launch in flight suppresses dismiss.
        XCTAssertFalse(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: true,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 101.0,
                lastSummonAt: 100.0
            )
        )

        // Open profile pill context menu suppresses dismiss.
        XCTAssertFalse(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: true,
                isGridContextMenuOpen: false,
                activatedAt: 101.0,
                lastSummonAt: 100.0
            )
        )

        // Open ALL Launchpad context menu suppresses dismiss.
        XCTAssertFalse(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: true,
                activatedAt: 101.0,
                lastSummonAt: 100.0
            )
        )
    }

    func test_externalActivationPolicy_graceWindowBoundariesAndNilLastSummon() {
        // Notification stamped BEFORE summon (queued prior to summon) must not dismiss.
        XCTAssertFalse(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 99.95,
                lastSummonAt: 100.0
            )
        )

        // Exact summon timestamp and strictly inside default 0.25s grace window must not dismiss.
        XCTAssertFalse(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 100.0,
                lastSummonAt: 100.0
            )
        )
        XCTAssertFalse(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 100.249,
                lastSummonAt: 100.0
            )
        )

        // Exact grace window boundary (100.25 - 100.0 == 0.25) and after must dismiss.
        XCTAssertTrue(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 100.25,
                lastSummonAt: 100.0
            )
        )
        XCTAssertTrue(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 100.5,
                lastSummonAt: 100.0
            )
        )

        // Negative grace window clamps to 0: pre-summon still blocked, at/after summon dismisses.
        XCTAssertFalse(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 99.99,
                lastSummonAt: 100.0,
                graceWindow: -1.0
            )
        )
        XCTAssertTrue(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 100.0,
                lastSummonAt: 100.0,
                graceWindow: -1.0
            )
        )

        // Nil lastSummonAt allows dismissal when visible and no guards are active.
        XCTAssertTrue(
            LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                isLauncherVisible: true,
                isCommitting: false,
                isLaunchCommitInFlight: false,
                isLaunchingScene: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                activatedAt: 100.0,
                lastSummonAt: nil
            )
        )
    }

    func test_externalActivationPolicy_rejectsNonFiniteTimestampsAndGraceWindow() {
        let nonFiniteValues: [TimeInterval] = [.nan, .infinity, -.infinity]
        for bad in nonFiniteValues {
            XCTAssertFalse(
                LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                    isLauncherVisible: true,
                    isCommitting: false,
                    isLaunchCommitInFlight: false,
                    isLaunchingScene: false,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    activatedAt: bad,
                    lastSummonAt: 100.0
                ),
                "Non-finite activatedAt=\(bad) must not dismiss"
            )
            XCTAssertFalse(
                LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                    isLauncherVisible: true,
                    isCommitting: false,
                    isLaunchCommitInFlight: false,
                    isLaunchingScene: false,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    activatedAt: bad,
                    lastSummonAt: nil
                ),
                "Non-finite activatedAt=\(bad) with nil lastSummonAt must not dismiss"
            )
            XCTAssertFalse(
                LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                    isLauncherVisible: true,
                    isCommitting: false,
                    isLaunchCommitInFlight: false,
                    isLaunchingScene: false,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    activatedAt: 101.0,
                    lastSummonAt: bad
                ),
                "Non-finite lastSummonAt=\(bad) must not dismiss"
            )
            XCTAssertFalse(
                LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                    isLauncherVisible: true,
                    isCommitting: false,
                    isLaunchCommitInFlight: false,
                    isLaunchingScene: false,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    activatedAt: 101.0,
                    lastSummonAt: 100.0,
                    graceWindow: bad
                ),
                "Non-finite graceWindow=\(bad) must not dismiss"
            )
            XCTAssertFalse(
                LauncherExternalActivationPolicy.shouldDismissVisibleLauncher(
                    isLauncherVisible: true,
                    isCommitting: false,
                    isLaunchCommitInFlight: false,
                    isLaunchingScene: false,
                    isProfileMenuOpen: false,
                    isGridContextMenuOpen: false,
                    activatedAt: 101.0,
                    lastSummonAt: nil,
                    graceWindow: bad
                ),
                "Non-finite graceWindow=\(bad) with nil lastSummonAt must not dismiss"
            )
        }
    }

    // MARK: - LauncherWelcomeCoordinationPolicy

    func test_welcomeCoordinationPolicy_shouldDismissWelcome_exhaustive4CombinationTruthTable() {
        let cases: [(isPresented: Bool, isReplaying: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true,  false),
            (true,  false, true),
            (true,  true,  false),
        ]

        XCTAssertEqual(cases.count, 4)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.isPresented ? 2 : 0) | (c.isReplaying ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherWelcomeCoordinationPolicy.shouldDismissWelcome(
                    isWelcomePresented: c.isPresented,
                    isReplayingWelcome: c.isReplaying
                ),
                c.expected,
                "Mismatch for isPresented=\(c.isPresented) isReplaying=\(c.isReplaying)"
            )
        }
        XCTAssertEqual(seen.count, 4, "Truth table must cover all 4 combinations")
    }

    func test_welcomeCoordinationPolicy_shouldDismissWelcomeOnSummon() {
        XCTAssertTrue(
            LauncherWelcomeCoordinationPolicy.shouldDismissWelcomeOnSummon(isWelcomePresented: true)
        )
        XCTAssertFalse(
            LauncherWelcomeCoordinationPolicy.shouldDismissWelcomeOnSummon(isWelcomePresented: false)
        )
    }

    // MARK: - LauncherReopenPolicy

    func test_reopenPolicy_exhaustive16CombinationTruthTable() {
        let cases: [(
            modal: Bool,
            welcome: Bool,
            visible: Bool,
            secondary: Bool,
            expectedAction: LauncherReopenPolicy.Action,
            expectedReturnToAppKit: Bool
        )] = [
            // No modal, no welcome, no visible, no secondary -> openSettings (false to AppKit)
            (false, false, false, false, .openSettings,  false),
            // No modal, at least one existing/welcome/secondary window -> focusExisting (true to AppKit)
            (false, false, false, true,  .focusExisting, true),
            (false, false, true,  false, .focusExisting, true),
            (false, false, true,  true,  .focusExisting, true),
            (false, true,  false, false, .focusExisting, true),
            (false, true,  false, true,  .focusExisting, true),
            (false, true,  true,  false, .focusExisting, true),
            (false, true,  true,  true,  .focusExisting, true),
            // Any app-modal window -> ignore (false to AppKit) regardless of other flags
            (true,  false, false, false, .ignore,        false),
            (true,  false, false, true,  .ignore,        false),
            (true,  false, true,  false, .ignore,        false),
            (true,  false, true,  true,  .ignore,        false),
            (true,  true,  false, false, .ignore,        false),
            (true,  true,  false, true,  .ignore,        false),
            (true,  true,  true,  false, .ignore,        false),
            (true,  true,  true,  true,  .ignore,        false),
        ]

        XCTAssertEqual(cases.count, 16)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.modal ? 8 : 0) | (c.welcome ? 4 : 0) | (c.visible ? 2 : 0) | (c.secondary ? 1 : 0)
            seen.insert(mask)
            let action = LauncherReopenPolicy.resolve(
                hasModalWindow: c.modal,
                isWelcomePresented: c.welcome,
                hasVisibleWindows: c.visible,
                hasSecondaryWindow: c.secondary
            )
            XCTAssertEqual(
                action,
                c.expectedAction,
                "Action mismatch for modal=\(c.modal) welcome=\(c.welcome) visible=\(c.visible) secondary=\(c.secondary)"
            )
            XCTAssertEqual(
                LauncherReopenPolicy.shouldReturnTrueToAppKit(for: action),
                c.expectedReturnToAppKit,
                "AppKit return mismatch for action=\(action)"
            )
        }
        XCTAssertEqual(seen.count, 16, "Truth table must cover all 16 combinations")
    }

    // MARK: - LauncherProfileSwitchPolicy

    func test_profileSwitchPolicy_activeWheelSwitchBuildsCompleteSynchronousPlan() {
        let profileA = UUID()
        let profileB = UUID()
        let teal = IdentityColor(lightness: 0.70, chroma: 0.14, hue: 195)
        let amber = IdentityColor(lightness: 0.75, chroma: 0.16, hue: 70)

        for hasPending in [false, true] {
            let plan = LauncherProfileSwitchPolicy.plan(
                isWheelVisible: true,
                isGridMode: false,
                previousProfileID: profileA,
                targetProfileID: profileB,
                currentStateProfileID: profileA,
                currentArtworkProfileID: profileA,
                currentTint: teal,
                targetTint: amber,
                hasPendingSlotRefresh: hasPending
            )
            XCTAssertFalse(plan.isNoOp)
            XCTAssertTrue(plan.shouldResetTransientSelection)
            XCTAssertTrue(plan.shouldSyncActiveProfileID)
            XCTAssertTrue(plan.shouldSyncProfileTint)
            XCTAssertTrue(plan.shouldLoadArtwork)
            XCTAssertTrue(plan.shouldRefreshSlots)
            XCTAssertEqual(plan.shouldClearPendingSlotRefresh, hasPending)
        }
    }

    func test_profileSwitchPolicy_skipsRedundantTintAndArtworkWritesWhenAlreadyMatching() {
        let profileA = UUID()
        let profileB = UUID()
        let teal = IdentityColor(lightness: 0.70, chroma: 0.14, hue: 195)

        let sameNilTintPlan = LauncherProfileSwitchPolicy.plan(
            isWheelVisible: true,
            isGridMode: false,
            previousProfileID: profileA,
            targetProfileID: profileB,
            currentStateProfileID: profileA,
            currentArtworkProfileID: profileB,
            currentTint: nil,
            targetTint: nil,
            hasPendingSlotRefresh: false
        )
        XCTAssertEqual(
            sameNilTintPlan,
            LauncherProfileSwitchPolicy.SyncPlan(
                shouldResetTransientSelection: true,
                shouldSyncActiveProfileID: true,
                shouldSyncProfileTint: false,
                shouldLoadArtwork: false,
                shouldRefreshSlots: true,
                shouldClearPendingSlotRefresh: false
            )
        )

        let sameTintPlan = LauncherProfileSwitchPolicy.plan(
            isWheelVisible: true,
            isGridMode: false,
            previousProfileID: profileA,
            targetProfileID: profileB,
            currentStateProfileID: profileB,
            currentArtworkProfileID: profileA,
            currentTint: teal,
            targetTint: teal,
            hasPendingSlotRefresh: true
        )
        XCTAssertEqual(
            sameTintPlan,
            LauncherProfileSwitchPolicy.SyncPlan(
                shouldResetTransientSelection: true,
                shouldSyncActiveProfileID: false,
                shouldSyncProfileTint: false,
                shouldLoadArtwork: true,
                shouldRefreshSlots: true,
                shouldClearPendingSlotRefresh: true
            )
        )
    }

    func test_profileSwitchPolicy_sameProfileHiddenAndGridModeReturnNoOp() {
        let profileA = UUID()
        let profileB = UUID()
        let teal = IdentityColor(lightness: 0.70, chroma: 0.14, hue: 195)
        let amber = IdentityColor(lightness: 0.75, chroma: 0.16, hue: 70)

        // Switching to the already-active and already-synced profile is a strict no-op,
        // preserving any deferred `pendingSlotRefresh` while the Wheel stays visible.
        let sameProfilePlan = LauncherProfileSwitchPolicy.plan(
            isWheelVisible: true,
            isGridMode: false,
            previousProfileID: profileA,
            targetProfileID: profileA,
            currentStateProfileID: profileA,
            currentArtworkProfileID: profileB,
            currentTint: teal,
            targetTint: amber,
            hasPendingSlotRefresh: true
        )
        XCTAssertEqual(sameProfilePlan, .none)
        XCTAssertTrue(sameProfilePlan.isNoOp)

        // Hidden Wheel never runs synchronous Wheel state updates.
        for isGridMode in [false, true] {
            let hiddenPlan = LauncherProfileSwitchPolicy.plan(
                isWheelVisible: false,
                isGridMode: isGridMode,
                previousProfileID: profileA,
                targetProfileID: profileB,
                currentStateProfileID: profileA,
                currentArtworkProfileID: profileA,
                currentTint: teal,
                targetTint: amber,
                hasPendingSlotRefresh: true
            )
            XCTAssertEqual(hiddenPlan, .none)
        }

        // ALL Launchpad (`isGridMode == true`) handles Wheel sync via `leaveGridMode`.
        let gridPlan = LauncherProfileSwitchPolicy.plan(
            isWheelVisible: true,
            isGridMode: true,
            previousProfileID: profileA,
            targetProfileID: profileB,
            currentStateProfileID: profileA,
            currentArtworkProfileID: profileA,
            currentTint: teal,
            targetTint: amber,
            hasPendingSlotRefresh: true
        )
        XCTAssertEqual(gridPlan, .none)
    }

    func test_profileSwitchPolicy_recoversWhenStateProfileIDIsOutOfSyncOrPreviousIsNil() {
        let profileA = UUID()
        let profileB = UUID()

        // Even when `previousProfileID == targetProfileID`, a stale `state.activeProfileID`
        // must still trigger full synchronous refresh.
        let staleStatePlan = LauncherProfileSwitchPolicy.plan(
            isWheelVisible: true,
            isGridMode: false,
            previousProfileID: profileB,
            targetProfileID: profileB,
            currentStateProfileID: profileA,
            currentArtworkProfileID: profileA,
            currentTint: nil,
            targetTint: nil,
            hasPendingSlotRefresh: true
        )
        XCTAssertFalse(staleStatePlan.isNoOp)
        XCTAssertTrue(staleStatePlan.shouldSyncActiveProfileID)
        XCTAssertTrue(staleStatePlan.shouldLoadArtwork)
        XCTAssertTrue(staleStatePlan.shouldRefreshSlots)
        XCTAssertTrue(staleStatePlan.shouldClearPendingSlotRefresh)

        // Nil `previousProfileID` / nil `currentStateProfileID` (initial sync) also syncs cleanly.
        let initialPlan = LauncherProfileSwitchPolicy.plan(
            isWheelVisible: true,
            isGridMode: false,
            previousProfileID: nil,
            targetProfileID: profileB,
            currentStateProfileID: nil,
            currentArtworkProfileID: nil,
            currentTint: nil,
            targetTint: nil,
            hasPendingSlotRefresh: false
        )
        XCTAssertFalse(initialPlan.isNoOp)
        XCTAssertTrue(initialPlan.shouldResetTransientSelection)
        XCTAssertTrue(initialPlan.shouldSyncActiveProfileID)
        XCTAssertTrue(initialPlan.shouldLoadArtwork)
        XCTAssertTrue(initialPlan.shouldRefreshSlots)
    }

    func test_profileSwitchPolicy_exhaustive128CombinationTruthTable() {
        let profileA = UUID()
        let profileB = UUID()
        let tintA = IdentityColor(lightness: 0.70, chroma: 0.14, hue: 195)
        let tintB = IdentityColor(lightness: 0.75, chroma: 0.16, hue: 70)

        var casesChecked = 0
        for isWheelVisible in [false, true] {
            for isGridMode in [false, true] {
                for didSwitch in [false, true] {
                    for stateOutOfSync in [false, true] {
                        for tintChanged in [false, true] {
                            for artworkChanged in [false, true] {
                                for hasPending in [false, true] {
                                    casesChecked += 1
                                    let plan = LauncherProfileSwitchPolicy.plan(
                                        isWheelVisible: isWheelVisible,
                                        isGridMode: isGridMode,
                                        previousProfileID: didSwitch ? profileA : profileB,
                                        targetProfileID: profileB,
                                        currentStateProfileID: stateOutOfSync ? profileA : profileB,
                                        currentArtworkProfileID: artworkChanged ? profileA : profileB,
                                        currentTint: tintChanged ? tintA : tintB,
                                        targetTint: tintB,
                                        hasPendingSlotRefresh: hasPending
                                    )
                                    let shouldRun = isWheelVisible && !isGridMode && (didSwitch || stateOutOfSync)
                                    if !shouldRun {
                                        XCTAssertEqual(
                                            plan,
                                            .none,
                                            "Expected .none for visible=\(isWheelVisible) grid=\(isGridMode) switched=\(didSwitch) outOfSync=\(stateOutOfSync)"
                                        )
                                    } else {
                                        XCTAssertEqual(
                                            plan,
                                            LauncherProfileSwitchPolicy.SyncPlan(
                                                shouldResetTransientSelection: true,
                                                shouldSyncActiveProfileID: stateOutOfSync,
                                                shouldSyncProfileTint: tintChanged,
                                                shouldLoadArtwork: artworkChanged,
                                                shouldRefreshSlots: true,
                                                shouldClearPendingSlotRefresh: hasPending
                                            )
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 128)
    }

    // MARK: - LauncherContextMenuPolicy

    func test_contextMenuPolicy_shouldCancelTrackingOnLauncherDismissTruthTable() {
        let cases: [(isMenuOpen: Bool, expected: Bool)] = [
            (false, false),
            (true, true),
        ]
        XCTAssertEqual(cases.count, 2)
        for c in cases {
            XCTAssertEqual(
                LauncherContextMenuPolicy.shouldCancelTrackingOnLauncherDismiss(isMenuOpen: c.isMenuOpen),
                c.expected,
                "Mismatch for isMenuOpen=\(c.isMenuOpen)"
            )
        }
    }

    func test_contextMenuPolicy_shouldExecuteWheelMenuActionExhaustive4CombinationTruthTable() {
        let cases: [(isWheelVisible: Bool, isGridMode: Bool, expected: Bool)] = [
            (false, false, false),
            (false, true, false),
            (true, false, true),
            (true, true, false),
        ]
        XCTAssertEqual(cases.count, 4)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.isWheelVisible ? 2 : 0) | (c.isGridMode ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                LauncherContextMenuPolicy.shouldExecuteWheelMenuAction(
                    isWheelVisible: c.isWheelVisible,
                    isGridMode: c.isGridMode
                ),
                c.expected,
                "Mismatch for isWheelVisible=\(c.isWheelVisible) isGridMode=\(c.isGridMode)"
            )
        }
        XCTAssertEqual(seen.count, 4)
    }

    func test_contextMenuPolicy_shouldExecuteGridMenuActionTruthTable() {
        let cases: [(isGridMode: Bool, expected: Bool)] = [
            (false, false),
            (true, true),
        ]
        XCTAssertEqual(cases.count, 2)
        for c in cases {
            XCTAssertEqual(
                LauncherContextMenuPolicy.shouldExecuteGridMenuAction(isGridMode: c.isGridMode),
                c.expected,
                "Mismatch for isGridMode=\(c.isGridMode)"
            )
        }
    }

    // MARK: - Hold-to-Summon ALL Launchpad & Wheel ⌘P Modifier Stripping

    func test_wheelKeyRouting_isPlainCommand_exhaustive16CombinationsAndHoldSummonScenarios() {
        var casesChecked = 0
        for cmd in [false, true] {
            for ctrl in [false, true] {
                for opt in [false, true] {
                    for shift in [false, true] {
                        casesChecked += 1
                        let mods = WheelKeyRouting.EffectiveModifiers(
                            hasCommand: cmd,
                            hasControl: ctrl,
                            hasOption: opt,
                            hasShift: shift
                        )
                        let expected = cmd && !ctrl && !opt && !shift
                        XCTAssertEqual(
                            WheelKeyRouting.isPlainCommand(mods),
                            expected,
                            "Mismatch for cmd=\(cmd) ctrl=\(ctrl) opt=\(opt) shift=\(shift)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 16)

        // Holding Left `⌥` (double-tap-and-hold) and pressing `⌘P` strips `⌥`,
        // yielding plain `⌘` so Wheel `⌘P` pin toggling succeeds.
        let holdOptionPressCmdP = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: [.option]
        )
        XCTAssertTrue(WheelKeyRouting.isPlainCommand(holdOptionPressCmdP))

        // Holding `⌥⌘Space` and bumping `P` strips both `⌥` and `⌘`, so
        // `isPlainCommand` is `false` and no accidental pin toggle fires.
        let holdOptCmdBumpP = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: [.option, .command]
        )
        XCTAssertFalse(WheelKeyRouting.isPlainCommand(holdOptCmdBumpP))

        // Holding double-tap `⌘` and bumping `P` also yields `false`.
        let holdCmdBumpP = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: [.command]
        )
        XCTAssertFalse(WheelKeyRouting.isPlainCommand(holdCmdBumpP))

        // Holding `⌃` and pressing `⌘P` strips `⌃` and succeeds; adding `⇧` blocks it.
        let holdCtrlPressCmdP = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: true,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: [.control]
        )
        XCTAssertTrue(WheelKeyRouting.isPlainCommand(holdCtrlPressCmdP))

        let holdOptionPressCmdShiftP = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: true,
            heldSummonModifiers: [.option]
        )
        XCTAssertFalse(WheelKeyRouting.isPlainCommand(holdOptionPressCmdShiftP))
    }

    func test_gridKeyRouting_allowsSearchTextInput_exhaustive8Combinations() {
        var casesChecked = 0
        for cmd in [false, true] {
            for ctrl in [false, true] {
                for opt in [false, true] {
                    casesChecked += 1
                    let expected = !cmd && !ctrl && !opt
                    XCTAssertEqual(
                        GridKeyRouting.allowsSearchTextInput(
                            rawHasCommand: cmd,
                            rawHasControl: ctrl,
                            rawHasOption: opt
                        ),
                        expected,
                        "Mismatch for rawHasCommand=\(cmd) rawHasControl=\(ctrl) rawHasOption=\(opt)"
                    )
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_holdToSummonModifierStripping_allLaunchpadEndToEndRoutingCombinations() {
        // Scenario 1: Holding Left `⌥` in ALL Launchpad.
        let heldOption: HotkeyModifiers = [.option]
        let effectiveOnlyOptionHeld = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: heldOption
        )

        // Arrow keys step selection cleanly while holding Left `⌥`.
        for arrowKeyCode: UInt16 in [123, 124, 125, 126] {
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: arrowKeyCode,
                    hasCommand: effectiveOnlyOptionHeld.hasCommand,
                    hasControl: effectiveOnlyOptionHeld.hasControl,
                    hasOption: effectiveOnlyOptionHeld.hasOption,
                    hasShift: effectiveOnlyOptionHeld.hasShift,
                    searchIsEmpty: true
                ),
                .stepArrow
            )
        }

        // Return / keypad Enter and empty-search Space commit cleanly while holding `⌥`.
        for commitKeyCode: UInt16 in [36, 76, 49] {
            XCTAssertEqual(
                GridKeyRouting.classify(
                    keyCode: commitKeyCode,
                    hasCommand: effectiveOnlyOptionHeld.hasCommand,
                    hasControl: effectiveOnlyOptionHeld.hasControl,
                    hasOption: effectiveOnlyOptionHeld.hasOption,
                    hasShift: effectiveOnlyOptionHeld.hasShift,
                    searchIsEmpty: true
                ),
                .commit
            )
        }

        // Backspace deletes one character; `⌘⌫` while holding `⌥` clears search.
        XCTAssertEqual(
            GridKeyRouting.backspaceAction(
                hasCommand: effectiveOnlyOptionHeld.hasCommand,
                hasControl: effectiveOnlyOptionHeld.hasControl,
                hasOption: effectiveOnlyOptionHeld.hasOption,
                hasShift: effectiveOnlyOptionHeld.hasShift
            ),
            .deleteOne
        )

        let effectiveOptAndCmd = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: heldOption
        )
        XCTAssertEqual(
            GridKeyRouting.backspaceAction(
                hasCommand: effectiveOptAndCmd.hasCommand,
                hasControl: effectiveOptAndCmd.hasControl,
                hasOption: effectiveOptAndCmd.hasOption,
                hasShift: effectiveOptAndCmd.hasShift
            ),
            .clearAll
        )

        // ALL Command shortcuts (`⌘P`, `⌘L`, `⌘R`, `⌘Q`) and zoom (`⌘+`/`⌘-`/`⌘0`)
        // work while holding `⌥`, stripping Option-contaminated `characters` so
        // `KeyboardLayoutResolver` reads `charactersIgnoringModifiers`.
        XCTAssertTrue(WheelKeyRouting.isPlainCommand(effectiveOptAndCmd))
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: WheelKeyRouting.commandShortcutCharacters(
                    characters: "π",
                    rawHasOption: true,
                    rawHasControl: false,
                    effective: effectiveOptAndCmd
                ),
                charactersIgnoringModifiers: "p",
                keyCode: 35
            ),
            "p"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: WheelKeyRouting.commandShortcutCharacters(
                    characters: "¬",
                    rawHasOption: true,
                    rawHasControl: false,
                    effective: effectiveOptAndCmd
                ),
                charactersIgnoringModifiers: "l",
                keyCode: 37
            ),
            "l"
        )
        XCTAssertTrue(
            effectiveOptAndCmd.hasCommand
                && !effectiveOptAndCmd.hasOption
                && !effectiveOptAndCmd.hasControl
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: WheelKeyRouting.commandShortcutCharacters(
                    characters: "≠",
                    rawHasOption: true,
                    rawHasControl: false,
                    effective: effectiveOptAndCmd
                ),
                charactersIgnoringModifiers: "=",
                keyCode: 24,
                hasShift: effectiveOptAndCmd.hasShift
            ),
            .zoomIn
        )

        // Holding `⌥` + bare letter (e.g. `q` → `"œ"`, `s` → `"ß"`) is blocked
        // from search text input and passes through without mutating search.
        XCTAssertFalse(effectiveOnlyOptionHeld.hasCommand)
        XCTAssertFalse(
            GridKeyRouting.allowsSearchTextInput(
                rawHasCommand: false,
                rawHasControl: false,
                rawHasOption: true
            )
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedModifierOutcome(
                hasCommand: false,
                hasControl: false,
                hasOption: true,
                hasShift: false
            ),
            .passThrough
        )

        // Scenario 2: Holding `⌥⌘` (from `⌥⌘Space` summon) in ALL Launchpad.
        let heldOptCmd: HotkeyModifiers = [.option, .command]
        let effectiveOptCmdHeld = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: heldOptCmd
        )
        XCTAssertEqual(
            GridKeyRouting.classify(
                keyCode: 124,
                hasCommand: effectiveOptCmdHeld.hasCommand,
                hasControl: effectiveOptCmdHeld.hasControl,
                hasOption: effectiveOptCmdHeld.hasOption,
                hasShift: effectiveOptCmdHeld.hasShift,
                searchIsEmpty: true
            ),
            .stepArrow
        )
        XCTAssertEqual(
            GridKeyRouting.classify(
                keyCode: 36,
                hasCommand: effectiveOptCmdHeld.hasCommand,
                hasControl: effectiveOptCmdHeld.hasControl,
                hasOption: effectiveOptCmdHeld.hasOption,
                hasShift: effectiveOptCmdHeld.hasShift,
                searchIsEmpty: true
            ),
            .commit
        )
        XCTAssertEqual(
            GridKeyRouting.backspaceAction(
                hasCommand: effectiveOptCmdHeld.hasCommand,
                hasControl: effectiveOptCmdHeld.hasControl,
                hasOption: effectiveOptCmdHeld.hasOption,
                hasShift: effectiveOptCmdHeld.hasShift
            ),
            .deleteOne
        )
        // Bumping `P`/`Q` while holding `⌥⌘` does not trigger ALL `⌘P`/`⌘Q`
        // and does not inject search characters.
        XCTAssertFalse(effectiveOptCmdHeld.hasCommand)
        XCTAssertFalse(
            GridKeyRouting.allowsSearchTextInput(
                rawHasCommand: true,
                rawHasControl: false,
                rawHasOption: true
            )
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedModifierOutcome(
                hasCommand: true,
                hasControl: false,
                hasOption: true,
                hasShift: false
            ),
            .passThrough
        )

        // Scenario 3: Unrelated system chords (`⌃←`, `⌃Space`, `⌘⇧4`) still pass through.
        let effectiveOptPlusCtrl = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: true,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: heldOption
        )
        XCTAssertEqual(
            GridKeyRouting.classify(
                keyCode: 123,
                hasCommand: effectiveOptPlusCtrl.hasCommand,
                hasControl: effectiveOptPlusCtrl.hasControl,
                hasOption: effectiveOptPlusCtrl.hasOption,
                hasShift: effectiveOptPlusCtrl.hasShift,
                searchIsEmpty: true
            ),
            .passThrough
        )
        XCTAssertEqual(
            GridKeyRouting.classify(
                keyCode: 49,
                hasCommand: effectiveOptPlusCtrl.hasCommand,
                hasControl: effectiveOptPlusCtrl.hasControl,
                hasOption: effectiveOptPlusCtrl.hasOption,
                hasShift: effectiveOptPlusCtrl.hasShift,
                searchIsEmpty: true
            ),
            .passThrough
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedModifierOutcome(
                hasCommand: true,
                hasControl: false,
                hasOption: false,
                hasShift: true
            ),
            .passThrough
        )
    }

    func test_wheelKeyRouting_commandShortcutCharacters_exhaustiveTruthTable() {
        var casesChecked = 0
        for rawOpt in [false, true] {
            for rawCtrl in [false, true] {
                for effOpt in [false, true] {
                    for effCtrl in [false, true] {
                        casesChecked += 1
                        let effective = WheelKeyRouting.EffectiveModifiers(
                            hasCommand: true,
                            hasControl: effCtrl,
                            hasOption: effOpt,
                            hasShift: false
                        )
                        let expectedStripped = (rawOpt && !effOpt) || (rawCtrl && !effCtrl)
                        let result = WheelKeyRouting.commandShortcutCharacters(
                            characters: "x",
                            rawHasOption: rawOpt,
                            rawHasControl: rawCtrl,
                            effective: effective
                        )
                        XCTAssertEqual(
                            result,
                            expectedStripped ? nil : "x",
                            "Mismatch for rawOpt=\(rawOpt) rawCtrl=\(rawCtrl) effOpt=\(effOpt) effCtrl=\(effCtrl)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 16)
    }

    func test_wheelKeyRouting_commandShortcutCharacters_stripsContaminatedOptionAndControlAcrossInternationalLayouts() {
        let strippedCtrlEffective = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: true,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: [.control]
        )
        let strippedOptEffective = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: [.option]
        )
        let freeHandCmdEffective = WheelKeyRouting.EffectiveModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false
        )

        // US QWERTY `⌃ + ⌘P`: macOS sends ASCII control character "\u{10}" in `characters`.
        // Stripping `⌃` clears `characters` so `commandShortcutLetter` resolves `"p"`.
        let ctrlCmdPChars = WheelKeyRouting.commandShortcutCharacters(
            characters: "\u{10}",
            rawHasOption: false,
            rawHasControl: true,
            effective: strippedCtrlEffective
        )
        XCTAssertNil(ctrlCmdPChars)
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: ctrlCmdPChars,
                charactersIgnoringModifiers: "p",
                keyCode: 35
            ),
            "p"
        )

        // French AZERTY `⌥ + ⌘A` (hardware keyCode 12): macOS sends `"æ"` in `characters`.
        // Stripping `⌥` lets `KeyboardLayoutResolver` read `"a"` from `charactersIgnoringModifiers`
        // instead of falling back to ANSI keyCode 12 (`"q"`), preventing accidental app quit.
        let azertyOptCmdAChars = WheelKeyRouting.commandShortcutCharacters(
            characters: "æ",
            rawHasOption: true,
            rawHasControl: false,
            effective: strippedOptEffective
        )
        XCTAssertNil(azertyOptCmdAChars)
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: azertyOptCmdAChars,
                charactersIgnoringModifiers: "a",
                keyCode: 12
            ),
            "a"
        )

        // Dvorak `⌥ + ⌘P` (keyCode 15) and `⌥ + ⌘L` (keyCode 35).
        let dvorakOptCmdPChars = WheelKeyRouting.commandShortcutCharacters(
            characters: "π",
            rawHasOption: true,
            rawHasControl: false,
            effective: strippedOptEffective
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: dvorakOptCmdPChars,
                charactersIgnoringModifiers: "p",
                keyCode: 15
            ),
            "p"
        )
        let dvorakOptCmdLChars = WheelKeyRouting.commandShortcutCharacters(
            characters: "¬",
            rawHasOption: true,
            rawHasControl: false,
            effective: strippedOptEffective
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: dvorakOptCmdLChars,
                charactersIgnoringModifiers: "l",
                keyCode: 35
            ),
            "l"
        )

        // German QWERTZ `⌥ + ⌘L` (`"@"`), `⌥ + ⌘0` (`"}"`), `⌥ + ⌘+` (`"±"`), `⌥ + ⌘-` (`"–"`).
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: WheelKeyRouting.commandShortcutCharacters(
                    characters: "@",
                    rawHasOption: true,
                    rawHasControl: false,
                    effective: strippedOptEffective
                ),
                charactersIgnoringModifiers: "l",
                keyCode: 37
            ),
            "l"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: WheelKeyRouting.commandShortcutCharacters(
                    characters: "}",
                    rawHasOption: true,
                    rawHasControl: false,
                    effective: strippedOptEffective
                ),
                charactersIgnoringModifiers: "0",
                keyCode: 29,
                hasShift: false
            ),
            .reset
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: WheelKeyRouting.commandShortcutCharacters(
                    characters: "±",
                    rawHasOption: true,
                    rawHasControl: false,
                    effective: strippedOptEffective
                ),
                charactersIgnoringModifiers: "+",
                keyCode: 30,
                hasShift: false
            ),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: WheelKeyRouting.commandShortcutCharacters(
                    characters: "–",
                    rawHasOption: true,
                    rawHasControl: false,
                    effective: strippedOptEffective
                ),
                charactersIgnoringModifiers: "-",
                keyCode: 44,
                hasShift: false
            ),
            .zoomOut
        )

        // Free-hand `Dvorak - QWERTY ⌘` (no stripped `⌥`/`⌃`): preserves `event.characters`
        // priority so Command-layer `"p"` wins over Dvorak base-layer `"l"` (keyCode 35).
        let freeHandDvorakQwertyCmdChars = WheelKeyRouting.commandShortcutCharacters(
            characters: "p",
            rawHasOption: false,
            rawHasControl: false,
            effective: freeHandCmdEffective
        )
        XCTAssertEqual(freeHandDvorakQwertyCmdChars, "p")
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: freeHandDvorakQwertyCmdChars,
                charactersIgnoringModifiers: "l",
                keyCode: 35
            ),
            "p"
        )
    }

    // MARK: - Active Held Summon Modifiers (Double-Tap Poll Lag & Partial Release)

    func test_wheelKeyRouting_activeHeldSummonModifiers_doubleTapCommandReleaseDuringPollLagClearsAndPreservesAllCommandShortcuts() {
        // Double-tap ⌘ → Tab into ALL → user lifts ⌘ while DoubleTapMonitor's
        // 0–40 ms poll still reports `isDoubleTapHeld == true`.
        var residual: HotkeyModifiers = [.command]

        // flagsChanged arrives when user releases ⌘: live physical flags are all false.
        residual = WheelKeyRouting.remainingSessionSummonModifiers(
            sessionModifiers: residual,
            hasCommand: false,
            hasControl: false,
            hasOption: false,
            hasShift: false
        )
        XCTAssertEqual(residual, [], "residualHeldSummonModifiers must clear immediately on release even while isDoubleTapHeld lags true")

        let heldDuringLag = WheelKeyRouting.activeHeldSummonModifiers(
            isHotkeyHeld: false,
            hotkeyModifiers: [.option, .command],
            isDoubleTapHeld: true,
            doubleTapTrigger: .command,
            residualSessionModifiers: residual,
            hasCommand: false,
            hasControl: false,
            hasOption: false,
            hasShift: false
        )
        XCTAssertEqual(heldDuringLag, [], "Released ⌘ must never be stripped during DoubleTapMonitor poll lag")

        // After the poll catches up (`isDoubleTapHeld == false`) and the user
        // intentionally presses ⌘L / ⌘P / ⌘R / ⌘Q / ⌘+ / ⌘- / ⌘0 / ⌘⌫ in ALL,
        // `residual` is already empty so `activeHeldSummonModifiers` returns []
        // and `effective.hasCommand` stays `true`.
        let heldForFreeHandCmd = WheelKeyRouting.activeHeldSummonModifiers(
            isHotkeyHeld: false,
            hotkeyModifiers: [.option, .command],
            isDoubleTapHeld: false,
            doubleTapTrigger: .command,
            residualSessionModifiers: residual,
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false
        )
        XCTAssertEqual(heldForFreeHandCmd, [])

        let effectiveCmd = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: heldForFreeHandCmd
        )
        XCTAssertTrue(effectiveCmd.hasCommand)
        XCTAssertTrue(WheelKeyRouting.isPlainCommand(effectiveCmd))

        // Verify ALL Command letter shortcuts: ⌘L, ⌘P, ⌘R, ⌘Q.
        for (letter, keyCode): (String, Int) in [("l", 37), ("p", 35), ("r", 15), ("q", 12)] {
            let resolved = KeyboardLayoutResolver.commandShortcutLetter(
                characters: WheelKeyRouting.commandShortcutCharacters(
                    characters: letter,
                    rawHasOption: false,
                    rawHasControl: false,
                    effective: effectiveCmd
                ),
                charactersIgnoringModifiers: letter,
                keyCode: keyCode
            )
            XCTAssertEqual(resolved, letter, "⌘\(letter.uppercased()) must resolve cleanly after lifting double-tap ⌘")
        }

        // Verify ALL zoom shortcuts: ⌘+, ⌘-, ⌘0.
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "=",
                charactersIgnoringModifiers: "=",
                keyCode: 24,
                hasShift: effectiveCmd.hasShift
            ),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "-",
                charactersIgnoringModifiers: "-",
                keyCode: 27,
                hasShift: effectiveCmd.hasShift
            ),
            .zoomOut
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "0",
                charactersIgnoringModifiers: "0",
                keyCode: 29,
                hasShift: effectiveCmd.hasShift
            ),
            .reset
        )

        // Verify ALL search clear shortcut: ⌘⌫.
        XCTAssertEqual(
            GridKeyRouting.backspaceAction(
                hasCommand: effectiveCmd.hasCommand,
                hasControl: effectiveCmd.hasControl,
                hasOption: effectiveCmd.hasOption,
                hasShift: effectiveCmd.hasShift
            ),
            .clearAll
        )

        // Also verify double-tap ⌥ and ⌃ clear cleanly when lifted during poll lag.
        for trigger in [DoubleTapTrigger.leftOption, .rightOption, .control] {
            let heldAfterLift = WheelKeyRouting.activeHeldSummonModifiers(
                isHotkeyHeld: false,
                hotkeyModifiers: [.option, .command],
                isDoubleTapHeld: true,
                doubleTapTrigger: trigger,
                residualSessionModifiers: WheelKeyRouting.doubleTapTriggerModifiers(trigger),
                hasCommand: false,
                hasControl: false,
                hasOption: false,
                hasShift: false
            )
            XCTAssertEqual(heldAfterLift, [], "Released \(trigger) must not be stripped during poll lag")
        }
    }

    func test_wheelKeyRouting_activeHeldSummonModifiers_whileCommandStillPhysicallyHeldStripsCommandForNavigationKeys() {
        let held = WheelKeyRouting.activeHeldSummonModifiers(
            isHotkeyHeld: false,
            hotkeyModifiers: [.option, .command],
            isDoubleTapHeld: true,
            doubleTapTrigger: .command,
            residualSessionModifiers: [.command],
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false
        )
        XCTAssertEqual(held, [.command])

        let effective = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: held
        )
        XCTAssertFalse(effective.hasCommand)
        XCTAssertTrue(
            WheelKeyRouting.allowsProfileCycleTab(
                hasCommand: effective.hasCommand,
                hasControl: effective.hasControl,
                hasOption: effective.hasOption
            )
        )
        XCTAssertTrue(
            WheelKeyRouting.allowsEscapeKey(
                hasCommand: effective.hasCommand,
                hasControl: effective.hasControl,
                hasOption: effective.hasOption
            )
        )
        XCTAssertTrue(
            WheelKeyRouting.allowsArrowKey(
                hasControl: effective.hasControl,
                hasOption: effective.hasOption
            )
        )
        XCTAssertTrue(
            WheelKeyRouting.allowsDigitKey(
                hasCommand: effective.hasCommand,
                hasControl: effective.hasControl,
                hasOption: effective.hasOption,
                hasShift: effective.hasShift
            )
        )
    }

    func test_wheelKeyRouting_activeHeldSummonModifiers_optionCommandSpacePartialAndFullRelease() {
        var residual: HotkeyModifiers = [.option, .command]

        // User lifts ⌥ while still holding ⌘ (even if Carbon hotkey hold is still engaged):
        // residual narrows to [.command] and activeHeldSummonModifiers returns [.command].
        residual = WheelKeyRouting.remainingSessionSummonModifiers(
            sessionModifiers: residual,
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false
        )
        XCTAssertEqual(residual, [.command])

        let activePartial = WheelKeyRouting.activeHeldSummonModifiers(
            isHotkeyHeld: true,
            hotkeyModifiers: [.option, .command],
            isDoubleTapHeld: false,
            doubleTapTrigger: .leftOption,
            residualSessionModifiers: residual,
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false
        )
        XCTAssertEqual(activePartial, [.command])

        // Once ⌘ is also lifted, residual clears to [] and activeHeldSummonModifiers returns [].
        residual = WheelKeyRouting.remainingSessionSummonModifiers(
            sessionModifiers: residual,
            hasCommand: false,
            hasControl: false,
            hasOption: false,
            hasShift: false
        )
        XCTAssertEqual(residual, [])

        let activeReleased = WheelKeyRouting.activeHeldSummonModifiers(
            isHotkeyHeld: false,
            hotkeyModifiers: [.option, .command],
            isDoubleTapHeld: false,
            doubleTapTrigger: .leftOption,
            residualSessionModifiers: residual,
            hasCommand: false,
            hasControl: false,
            hasOption: false,
            hasShift: false
        )
        XCTAssertEqual(activeReleased, [])
    }

    // MARK: - LauncherFailedCommitPolicy

    func test_failedCommitPolicy_reduceMotionDwell_isPositiveAndBounded() {
        let dwell = LauncherFailedCommitPolicy.reduceMotionDwellMilliseconds
        XCTAssertEqual(dwell, 360)
        XCTAssertGreaterThan(dwell, 0)
        XCTAssertGreaterThanOrEqual(dwell, 250)
        XCTAssertLessThanOrEqual(dwell, 1000)
    }

    func test_failedCommitPolicy_shouldDismissAfterDwell_coversAll16Combinations() {
        var seen = Set<Int>()
        for isTaskCancelled in [false, true] {
            for generationMatches in [false, true] {
                for phaseMatchesSlot in [false, true] {
                    for isGridMode in [false, true] {
                        let mask = (isTaskCancelled ? 8 : 0)
                            | (generationMatches ? 4 : 0)
                            | (phaseMatchesSlot ? 2 : 0)
                            | (isGridMode ? 1 : 0)
                        seen.insert(mask)

                        let expected = !isTaskCancelled
                            && generationMatches
                            && phaseMatchesSlot
                            && !isGridMode
                        XCTAssertEqual(
                            LauncherFailedCommitPolicy.shouldDismissAfterDwell(
                                isTaskCancelled: isTaskCancelled,
                                generationMatches: generationMatches,
                                phaseMatchesSlot: phaseMatchesSlot,
                                isGridMode: isGridMode
                            ),
                            expected,
                            "Mismatch for isTaskCancelled=\(isTaskCancelled) generationMatches=\(generationMatches) phaseMatchesSlot=\(phaseMatchesSlot) isGridMode=\(isGridMode)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(seen.count, 16, "Truth table must cover all 16 combinations")
    }

    func test_failedCommitPolicy_shouldRestorePreviousFront_coversAll8Combinations() {
        var seen = Set<Int>()
        for isHaloActive in [false, true] {
            for hasDeferredActivation in [false, true] {
                for hasVisibleSecondaryWindow in [false, true] {
                    let mask = (isHaloActive ? 4 : 0)
                        | (hasDeferredActivation ? 2 : 0)
                        | (hasVisibleSecondaryWindow ? 1 : 0)
                    seen.insert(mask)

                    let expected = isHaloActive
                        && !hasDeferredActivation
                        && !hasVisibleSecondaryWindow
                    XCTAssertEqual(
                        LauncherFailedCommitPolicy.shouldRestorePreviousFront(
                            isHaloActive: isHaloActive,
                            hasDeferredActivation: hasDeferredActivation,
                            hasVisibleSecondaryWindow: hasVisibleSecondaryWindow
                        ),
                        expected,
                        "Mismatch for isHaloActive=\(isHaloActive) hasDeferredActivation=\(hasDeferredActivation) hasVisibleSecondaryWindow=\(hasVisibleSecondaryWindow)"
                    )
                }
            }
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 combinations")
    }

    // MARK: - GridKeyRouting Zoom Shortcut & Reset Centering (Wave 158 F2)

    func test_gridKeyRouting_allowsZoomShortcut_allowsRepeatsForZoomInOutAndBlocksResetRepeat() {
        // Initial key press is allowed for all zoom actions.
        XCTAssertTrue(GridKeyRouting.allowsZoomShortcut(action: .zoomIn, isRepeat: false))
        XCTAssertTrue(GridKeyRouting.allowsZoomShortcut(action: .zoomOut, isRepeat: false))
        XCTAssertTrue(GridKeyRouting.allowsZoomShortcut(action: .reset, isRepeat: false))

        // OS key-repeats remain allowed for continuous zoomIn / zoomOut, but blocked for discrete ⌘0 reset.
        XCTAssertTrue(GridKeyRouting.allowsZoomShortcut(action: .zoomIn, isRepeat: true))
        XCTAssertTrue(GridKeyRouting.allowsZoomShortcut(action: .zoomOut, isRepeat: true))
        XCTAssertFalse(GridKeyRouting.allowsZoomShortcut(action: .reset, isRepeat: true))
    }

    @MainActor
    func test_gridKeyRouting_resetZoomCenterBundleID_preservesSelectionAndTrimsBlank() throws {
        // Pure normalization matrix.
        XCTAssertNil(GridKeyRouting.resetZoomCenterBundleID(selectedBundleID: nil))
        XCTAssertNil(GridKeyRouting.resetZoomCenterBundleID(selectedBundleID: ""))
        XCTAssertNil(GridKeyRouting.resetZoomCenterBundleID(selectedBundleID: "   \t\n  "))
        XCTAssertEqual(
            GridKeyRouting.resetZoomCenterBundleID(selectedBundleID: "com.apple.Safari"),
            "com.apple.Safari"
        )
        XCTAssertEqual(
            GridKeyRouting.resetZoomCenterBundleID(selectedBundleID: "  com.apple.Safari \n"),
            "com.apple.Safari"
        )

        // End-to-end check with HoneycombLensModel.resetZoom(centeringOn:):
        // Camera centers on the selected peripheral cell rather than yanking back to cells.first.
        let gridState = GridState()
        gridState.apps = (0..<19).map { i in
            GridState.GridApp(
                bundleID: "com.example.app\(i)",
                name: "App \(i)",
                url: URL(fileURLWithPath: "/Applications/App\(i).app")
            )
        }
        let lens = gridState.lens
        lens.sync(ids: gridState.filteredApps.map(\.bundleID), metrics: .scaled(1))

        let peripheralID = "com.example.app14"
        let peripheralIdx = try XCTUnwrap(lens.ids.firstIndex(of: peripheralID))
        let peripheralCell = lens.cells[peripheralIdx]
        let originCell = try XCTUnwrap(lens.cells.first)
        XCTAssertGreaterThan(
            hypot(peripheralCell.x - originCell.x, peripheralCell.y - originCell.y),
            100,
            "Sanity check: selected app must sit well away from origin cell #0"
        )

        // Animated mode: resetZoom targets 1.0x and glides camera to peripheralCell.
        lens.reduceMotionOverride = false
        gridState.selectedBundleID = peripheralID
        lens.zoomBy(factor: 1.4)
        for _ in 0..<120 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertGreaterThan(lens.zoom, 1.2)

        lens.resetZoom(
            centeringOn: GridKeyRouting.resetZoomCenterBundleID(
                selectedBundleID: gridState.selectedBundleID
            )
        )
        XCTAssertEqual(lens.zoomTarget ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lens.panTarget, peripheralCell)
        for _ in 0..<240 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.005)
        XCTAssertEqual(lens.at.x, peripheralCell.x, accuracy: 0.01)
        XCTAssertEqual(lens.at.y, peripheralCell.y, accuracy: 0.01)

        // Reduce Motion mode: resetZoom snaps zoom to 1.0x and camera synchronously onto peripheralCell.
        lens.reduceMotionOverride = true
        lens.zoomBy(factor: 0.65)
        XCTAssertLessThan(lens.zoom, 0.8)
        lens.resetZoom(
            centeringOn: GridKeyRouting.resetZoomCenterBundleID(
                selectedBundleID: "  \(peripheralID)  "
            )
        )
        XCTAssertEqual(lens.zoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lens.at.x, peripheralCell.x, accuracy: 0.0001)
        XCTAssertEqual(lens.at.y, peripheralCell.y, accuracy: 0.0001)

        // Blank/nil selection falls back gracefully to origin cell #0.
        lens.resetZoom(
            centeringOn: GridKeyRouting.resetZoomCenterBundleID(selectedBundleID: "   ")
        )
        XCTAssertEqual(lens.at.x, originCell.x, accuracy: 0.0001)
        XCTAssertEqual(lens.at.y, originCell.y, accuracy: 0.0001)
        lens.stop()
    }

    // MARK: - WheelKeyRouting.tabSummonModifiers (Shift-inclusive summon hotkeys)

    func test_wheelKeyRouting_tabSummonModifiers_preservesFreeHandShiftTabBackwardCyclingOnShiftHotkeys() {
        // 1. ⇧⌘Space actively held + Tab → .perform, hasShift == false (forward +1).
        let heldCmdShift: HotkeyModifiers = [.command, .shift]
        let sessionCmdShift: HotkeyModifiers = [.command, .shift]
        let activeHeldMask = WheelKeyRouting.tabSummonModifiers(
            activeHeldModifiers: heldCmdShift,
            sessionSummonModifiers: sessionCmdShift
        )
        XCTAssertEqual(activeHeldMask, [.command, .shift])
        let activeHeldTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: true,
            heldSummonModifiers: activeHeldMask
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: activeHeldTab.hasCommand,
                hasControl: activeHeldTab.hasControl,
                hasOption: activeHeldTab.hasOption
            ),
            .perform
        )
        XCTAssertFalse(activeHeldTab.hasShift, "Holding ⇧⌘Space + Tab must cycle forward (+1)")

        // 2. ⇧⌘Space released in Toggle mode or ALL + free-hand ⇧Tab → .perform, hasShift == true (backward -1).
        let releasedCmdShiftMask = WheelKeyRouting.tabSummonModifiers(
            activeHeldModifiers: [],
            sessionSummonModifiers: sessionCmdShift
        )
        XCTAssertEqual(releasedCmdShiftMask, [.command])
        let freeHandShiftTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: false,
            hasOption: false,
            hasShift: true,
            heldSummonModifiers: releasedCmdShiftMask
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: freeHandShiftTab.hasCommand,
                hasControl: freeHandShiftTab.hasControl,
                hasOption: freeHandShiftTab.hasOption
            ),
            .perform
        )
        XCTAssertTrue(freeHandShiftTab.hasShift, "Free-hand ⇧Tab after releasing ⇧⌘Space must cycle backward (-1)")

        // 3. ⇧⌘Space partial release (⇧ lifted while ⌘ stays held) + deliberate ⌘⇧Tab → .perform, hasShift == true (backward -1).
        let partialReleaseMask = WheelKeyRouting.tabSummonModifiers(
            activeHeldModifiers: [.command],
            sessionSummonModifiers: sessionCmdShift
        )
        XCTAssertEqual(partialReleaseMask, [.command])
        let deliberateCmdShiftTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: true,
            heldSummonModifiers: partialReleaseMask
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: deliberateCmdShiftTab.hasCommand,
                hasControl: deliberateCmdShiftTab.hasControl,
                hasOption: deliberateCmdShiftTab.hasOption
            ),
            .perform
        )
        XCTAssertTrue(deliberateCmdShiftTab.hasShift, "Deliberate ⌘⇧Tab after lifting ⇧ must cycle backward (-1)")

        // 4. ⌥⇧Space / ⌃⇧Space released + re-pressed ⌥Tab / ⌥⇧Tab / ⌃Tab / ⌃⇧Tab:
        //    session non-Shift modifier is stripped, .shift is preserved, and unrelated ⌘Tab passes through.
        let optionShiftMask = WheelKeyRouting.tabSummonModifiers(
            activeHeldModifiers: [],
            sessionSummonModifiers: [.option, .shift]
        )
        XCTAssertEqual(optionShiftMask, [.option])

        let repressesOptTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: optionShiftMask
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: repressesOptTab.hasCommand,
                hasControl: repressesOptTab.hasControl,
                hasOption: repressesOptTab.hasOption
            ),
            .perform
        )
        XCTAssertFalse(repressesOptTab.hasShift)

        let repressesOptShiftTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: false,
            hasOption: true,
            hasShift: true,
            heldSummonModifiers: optionShiftMask
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: repressesOptShiftTab.hasCommand,
                hasControl: repressesOptShiftTab.hasControl,
                hasOption: repressesOptShiftTab.hasOption
            ),
            .perform
        )
        XCTAssertTrue(repressesOptShiftTab.hasShift)

        let unrelatedCmdTabUnderOptShift = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: optionShiftMask
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: unrelatedCmdTabUnderOptShift.hasCommand,
                hasControl: unrelatedCmdTabUnderOptShift.hasControl,
                hasOption: unrelatedCmdTabUnderOptShift.hasOption
            ),
            .passThrough
        )

        let controlShiftMask = WheelKeyRouting.tabSummonModifiers(
            activeHeldModifiers: [],
            sessionSummonModifiers: [.control, .shift]
        )
        XCTAssertEqual(controlShiftMask, [.control])

        let repressesCtrlTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: true,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: controlShiftMask
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: repressesCtrlTab.hasCommand,
                hasControl: repressesCtrlTab.hasControl,
                hasOption: repressesCtrlTab.hasOption
            ),
            .perform
        )
        XCTAssertFalse(repressesCtrlTab.hasShift)

        let repressesCtrlShiftTab = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: true,
            hasOption: false,
            hasShift: true,
            heldSummonModifiers: controlShiftMask
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: repressesCtrlShiftTab.hasCommand,
                hasControl: repressesCtrlShiftTab.hasControl,
                hasOption: repressesCtrlShiftTab.hasOption
            ),
            .perform
        )
        XCTAssertTrue(repressesCtrlShiftTab.hasShift)

        let unrelatedCmdTabUnderCtrlShift = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: controlShiftMask
        )
        XCTAssertEqual(
            WheelKeyRouting.profileCycleTabAction(
                hasCommand: unrelatedCmdTabUnderCtrlShift.hasCommand,
                hasControl: unrelatedCmdTabUnderCtrlShift.hasControl,
                hasOption: unrelatedCmdTabUnderCtrlShift.hasOption
            ),
            .passThrough
        )
    }

    // MARK: - GridKeyRouting.unmatchedInputOutcome

    func test_gridKeyRouting_unmatchedInputOutcome_coversAllEightEffectiveFallbackScenarios() {
        let noHeld: HotkeyModifiers = []
        let heldOption: HotkeyModifiers = [.option]
        let heldOptCmd: HotkeyModifiers = [.option, .command]

        // 1. Free-hand bare letter -> .appendSearchText
        let freeBare = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: false,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: noHeld
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedInputOutcome(
                rawHasCommand: false,
                rawHasControl: false,
                rawHasOption: false,
                effective: freeBare
            ),
            .appendSearchText
        )

        // 2. Free-hand ⇧+letter -> .appendSearchText
        let freeShift = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: false,
            hasOption: false,
            hasShift: true,
            heldSummonModifiers: noHeld
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedInputOutcome(
                rawHasCommand: false,
                rawHasControl: false,
                rawHasOption: false,
                effective: freeShift
            ),
            .appendSearchText
        )

        // 3. Held ⌥⌘ + letter -> .handled (blocks search pollution and does not leak ⌥⌘+letter)
        let heldOptCmdLetter = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: heldOptCmd
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedInputOutcome(
                rawHasCommand: true,
                rawHasControl: false,
                rawHasOption: true,
                effective: heldOptCmdLetter
            ),
            .handled
        )

        // 4. Held Left ⌥ + letter -> .handled (blocks Option glyphs like `œ`/`ß` without leaking)
        let heldOptionLetter = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: heldOption
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedInputOutcome(
                rawHasCommand: false,
                rawHasControl: false,
                rawHasOption: true,
                effective: heldOptionLetter
            ),
            .handled
        )

        // 5. Held Left ⌥ + ⌘W / ⌘, -> .handled (effective is pure ⌘, preventing stray Settings close/open)
        let heldOptionCmdW = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: heldOption
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedInputOutcome(
                rawHasCommand: true,
                rawHasControl: false,
                rawHasOption: true,
                effective: heldOptionCmdW
            ),
            .handled
        )

        // 6. Held Left ⌥ + ⌘⇧4 -> .passThrough (effective is ⌘⇧, preserving screenshot chord)
        let heldOptionCmdShift4 = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: true,
            heldSummonModifiers: heldOption
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedInputOutcome(
                rawHasCommand: true,
                rawHasControl: false,
                rawHasOption: true,
                effective: heldOptionCmdShift4
            ),
            .passThrough
        )

        // 7. Held ⌥⌘ + ⌃1 -> .passThrough (effective has ⌃, preserving Spaces switch)
        let heldOptCmdCtrl1 = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: true,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: heldOptCmd
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedInputOutcome(
                rawHasCommand: true,
                rawHasControl: true,
                rawHasOption: true,
                effective: heldOptCmdCtrl1
            ),
            .passThrough
        )

        // 8. Free-hand pure ⌘W -> .handled vs free-hand ⌥⌘Esc / ⌃1 / ⌘⇧4 -> .passThrough
        let freeCmdW = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: noHeld
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedInputOutcome(
                rawHasCommand: true,
                rawHasControl: false,
                rawHasOption: false,
                effective: freeCmdW
            ),
            .handled
        )

        let freeOptCmdEsc = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: true,
            hasShift: false,
            heldSummonModifiers: noHeld
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedInputOutcome(
                rawHasCommand: true,
                rawHasControl: false,
                rawHasOption: true,
                effective: freeOptCmdEsc
            ),
            .passThrough
        )

        let freeCtrl1 = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: false,
            hasControl: true,
            hasOption: false,
            hasShift: false,
            heldSummonModifiers: noHeld
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedInputOutcome(
                rawHasCommand: false,
                rawHasControl: true,
                rawHasOption: false,
                effective: freeCtrl1
            ),
            .passThrough
        )

        let freeCmdShift4 = WheelKeyRouting.strippingHeldSummonModifiers(
            hasCommand: true,
            hasControl: false,
            hasOption: false,
            hasShift: true,
            heldSummonModifiers: noHeld
        )
        XCTAssertEqual(
            GridKeyRouting.unmatchedInputOutcome(
                rawHasCommand: true,
                rawHasControl: false,
                rawHasOption: false,
                effective: freeCmdShift4
            ),
            .passThrough
        )
    }
}
