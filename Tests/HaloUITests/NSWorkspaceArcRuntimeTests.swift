import AppKit
import XCTest
@testable import HaloUI

final class NSWorkspaceArcRuntimeTests: XCTestCase {
    private typealias Candidate = NSWorkspaceArcRuntime.ArcProcessCandidate

    func testSelectTargetsReturnsEmptyForEmptyOrWhitespaceBundleID() {
        let candidates = [
            Candidate(processIdentifier: 101, isTerminated: false, activationPolicy: .regular),
            Candidate(processIdentifier: 102, isTerminated: false, activationPolicy: .accessory),
        ]

        XCTAssertTrue(
            NSWorkspaceArcRuntime.selectTargets(
                bundleID: "",
                selfBundleID: "com.halo.launcher",
                candidates: candidates
            ).isEmpty
        )
        XCTAssertTrue(
            NSWorkspaceArcRuntime.selectTargets(
                bundleID: "   \n\t  ",
                selfBundleID: "com.halo.launcher",
                candidates: candidates
            ).isEmpty
        )
    }

    func testSelectTargetsExcludesSelfBundleIDExactCaseInsensitiveAndWhitespacePadded() {
        let candidates = [
            Candidate(processIdentifier: 201, isTerminated: false, activationPolicy: .regular),
            Candidate(processIdentifier: 202, isTerminated: false, activationPolicy: .accessory),
        ]

        for target in [
            "com.halo.launcher",
            "COM.HALO.LAUNCHER",
            "Com.Halo.Launcher",
            "  com.halo.launcher  ",
            "\tCOM.HALO.launcher\n",
        ] {
            XCTAssertTrue(
                NSWorkspaceArcRuntime.selectTargets(
                    bundleID: target,
                    selfBundleID: "  com.halo.launcher ",
                    candidates: candidates
                ).isEmpty,
                "Expected self target \(target.debugDescription) to be excluded"
            )
        }
    }

    func testSelectTargetsReturnsAllLiveRegularInstancesIgnoringOthers() {
        let regularFirst = Candidate(processIdentifier: 301, isTerminated: false, activationPolicy: .regular)
        let regularSecond = Candidate(processIdentifier: 305, isTerminated: false, activationPolicy: .regular)
        let candidates = [
            Candidate(processIdentifier: 300, isTerminated: false, activationPolicy: .prohibited),
            regularFirst,
            Candidate(processIdentifier: 302, isTerminated: false, activationPolicy: .accessory),
            Candidate(processIdentifier: 303, isTerminated: true, activationPolicy: .regular),
            Candidate(processIdentifier: 0, isTerminated: false, activationPolicy: .regular),
            Candidate(processIdentifier: -4, isTerminated: false, activationPolicy: .regular),
            regularSecond,
        ]

        let selected = NSWorkspaceArcRuntime.selectTargets(
            bundleID: "  com.example.multi  ",
            selfBundleID: "com.halo.launcher",
            candidates: candidates
        )

        XCTAssertEqual(selected, [regularFirst, regularSecond])
    }

    func testSelectTargetsFallsBackToAllLiveAccessoryInstancesWhenNoRegularExists() {
        let accessoryFirst = Candidate(processIdentifier: 401, isTerminated: false, activationPolicy: .accessory)
        let accessorySecond = Candidate(processIdentifier: 404, isTerminated: false, activationPolicy: .accessory)
        let candidates = [
            Candidate(processIdentifier: 400, isTerminated: false, activationPolicy: .prohibited),
            accessoryFirst,
            Candidate(processIdentifier: 402, isTerminated: true, activationPolicy: .regular),
            Candidate(processIdentifier: 403, isTerminated: true, activationPolicy: .accessory),
            Candidate(processIdentifier: 0, isTerminated: false, activationPolicy: .accessory),
            accessorySecond,
        ]

        let selected = NSWorkspaceArcRuntime.selectTargets(
            bundleID: "com.example.menubar",
            selfBundleID: nil,
            candidates: candidates
        )

        XCTAssertEqual(selected, [accessoryFirst, accessorySecond])
    }

    func testSelectTargetsReturnsEmptyWhenOnlyProhibitedTerminatedOrNonPositivePID() {
        let candidates = [
            Candidate(processIdentifier: 501, isTerminated: false, activationPolicy: .prohibited),
            Candidate(processIdentifier: 502, isTerminated: true, activationPolicy: .regular),
            Candidate(processIdentifier: 503, isTerminated: true, activationPolicy: .accessory),
            Candidate(processIdentifier: 0, isTerminated: false, activationPolicy: .regular),
            Candidate(processIdentifier: -10, isTerminated: false, activationPolicy: .accessory),
        ]

        let selected = NSWorkspaceArcRuntime.selectTargets(
            bundleID: "com.example.daemon",
            selfBundleID: "com.halo.launcher",
            candidates: candidates
        )

        XCTAssertTrue(selected.isEmpty)
    }
}
