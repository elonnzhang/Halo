import XCTest
@testable import HaloUI

final class AppDelegateArcTeardownPolicyTests: XCTestCase {
    func test_allTeardownTriggers_cancelFetchesWhenArcControllerExists() {
        XCTAssertEqual(LauncherArcTeardownTrigger.allCases.count, 9)
        for trigger in LauncherArcTeardownTrigger.allCases {
            XCTAssertEqual(
                LauncherArcTeardownPolicy.action(for: trigger, hasArcController: true),
                .cancelFetchesAndHideArc,
                "Trigger \(trigger) must cancel in-flight AX fetches when ActionArcController is live"
            )
        }
    }

    func test_allTeardownTriggers_fallBackToHideStateOnlyBeforeControllerInit() {
        for trigger in LauncherArcTeardownTrigger.allCases {
            XCTAssertEqual(
                LauncherArcTeardownPolicy.action(for: trigger, hasArcController: false),
                .hideStateOnly,
                "Trigger \(trigger) must safely fall back to state-only teardown before ActionArcController init"
            )
        }
    }

    func test_launcherTeardown_withArcControllerLive_neverLeavesRawStateOnlyPath() {
        let formerlyBypassingTriggers: [LauncherArcTeardownTrigger] = [
            .cancel,
            .layerOneCommitFallthrough,
            .wheelResummon,
            .profileMenuAction,
            .appTermination,
        ]
        for trigger in formerlyBypassingTriggers {
            let action = LauncherArcTeardownPolicy.action(for: trigger, hasArcController: true)
            XCTAssertEqual(
                action,
                .cancelFetchesAndHideArc,
                "Formerly bypassing trigger \(trigger) must cancel AX fetches via ActionArcController"
            )
            XCTAssertNotEqual(action, .hideStateOnly)
        }

        let remainingTriggers: [LauncherArcTeardownTrigger] = [
            .profileSwitch,
            .gridModeTransition,
            .localWindowDismiss,
            .externalClickDismiss,
        ]
        for trigger in remainingTriggers {
            let action = LauncherArcTeardownPolicy.action(for: trigger, hasArcController: true)
            XCTAssertEqual(action, .cancelFetchesAndHideArc)
            XCTAssertNotEqual(action, .hideStateOnly)
        }
    }
}
