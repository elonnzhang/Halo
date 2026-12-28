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

    // MARK: - selectLiveRunningTarget & primaryArcTarget

    func testSelectLiveRunningTargetReturnsNilForBlankOrWhitespaceBundleID() {
        let candidates = [
            Candidate(processIdentifier: 601, isTerminated: false, activationPolicy: .regular),
            Candidate(processIdentifier: 602, isTerminated: false, activationPolicy: .accessory),
        ]

        XCTAssertNil(
            NSWorkspaceArcRuntime.selectLiveRunningTarget(
                bundleID: "",
                candidates: candidates
            )
        )
        XCTAssertNil(
            NSWorkspaceArcRuntime.selectLiveRunningTarget(
                bundleID: "  \t\n ",
                candidates: candidates
            )
        )
    }

    func testSelectLiveRunningTargetPrefersFirstRegularAndTrimsBundleID() {
        let regularFirst = Candidate(processIdentifier: 701, isTerminated: false, activationPolicy: .regular)
        let regularSecond = Candidate(processIdentifier: 705, isTerminated: false, activationPolicy: .regular)
        let candidates = [
            Candidate(processIdentifier: 700, isTerminated: false, activationPolicy: .prohibited),
            Candidate(processIdentifier: 702, isTerminated: false, activationPolicy: .accessory),
            Candidate(processIdentifier: 703, isTerminated: true, activationPolicy: .regular),
            Candidate(processIdentifier: 0, isTerminated: false, activationPolicy: .regular),
            Candidate(processIdentifier: -5, isTerminated: false, activationPolicy: .regular),
            regularFirst,
            regularSecond,
        ]

        let selected = NSWorkspaceArcRuntime.selectLiveRunningTarget(
            bundleID: "  com.example.app \n",
            candidates: candidates
        )

        XCTAssertEqual(selected, regularFirst)
    }

    func testSelectLiveRunningTargetFallsBackToFirstAccessoryWhenNoRegularExists() {
        let accessoryFirst = Candidate(processIdentifier: 801, isTerminated: false, activationPolicy: .accessory)
        let accessorySecond = Candidate(processIdentifier: 804, isTerminated: false, activationPolicy: .accessory)
        let candidates = [
            Candidate(processIdentifier: 800, isTerminated: false, activationPolicy: .prohibited),
            Candidate(processIdentifier: 802, isTerminated: true, activationPolicy: .regular),
            Candidate(processIdentifier: 0, isTerminated: false, activationPolicy: .accessory),
            Candidate(processIdentifier: -2, isTerminated: false, activationPolicy: .accessory),
            accessoryFirst,
            accessorySecond,
        ]

        let selected = NSWorkspaceArcRuntime.selectLiveRunningTarget(
            bundleID: "com.example.menubar",
            candidates: candidates
        )

        XCTAssertEqual(selected, accessoryFirst)
    }

    func testSelectLiveRunningTargetExcludesProhibitedTerminatedAndNonPositivePID() {
        let candidates = [
            Candidate(processIdentifier: 901, isTerminated: false, activationPolicy: .prohibited),
            Candidate(processIdentifier: 902, isTerminated: true, activationPolicy: .regular),
            Candidate(processIdentifier: 903, isTerminated: true, activationPolicy: .accessory),
            Candidate(processIdentifier: 0, isTerminated: false, activationPolicy: .regular),
            Candidate(processIdentifier: -12, isTerminated: false, activationPolicy: .accessory),
        ]

        XCTAssertNil(
            NSWorkspaceArcRuntime.selectLiveRunningTarget(
                bundleID: "com.example.helper",
                candidates: candidates
            )
        )
    }

    func testPrimaryArcTargetExcludesSelfBundleIDAndBlankTargets() {
        XCTAssertNil(
            NSWorkspaceArcRuntime.primaryArcTarget(
                forBundleID: "   \n\t ",
                selfBundleID: "com.halo.launcher"
            )
        )
        XCTAssertNil(
            NSRunningApplication.haloLiveInstance(forBundleID: "   \n\t ")
        )

        // Finder is a standard running regular app on macOS; verify self-exclusion
        // blocks it when `selfBundleID` matches (case-insensitively and whitespace-padded),
        // while a non-matching `selfBundleID` resolves the live Finder process.
        if let finder = NSRunningApplication.haloLiveInstance(forBundleID: "com.apple.finder") {
            XCTAssertGreaterThan(finder.processIdentifier, 0)
            XCTAssertNotEqual(finder.activationPolicy, .prohibited)

            XCTAssertNil(
                NSWorkspaceArcRuntime.primaryArcTarget(
                    forBundleID: "com.apple.finder",
                    selfBundleID: "com.apple.finder"
                )
            )
            XCTAssertNil(
                NSWorkspaceArcRuntime.primaryArcTarget(
                    forBundleID: "  COM.APPLE.FINDER \t",
                    selfBundleID: " com.apple.finder "
                )
            )

            let resolved = NSWorkspaceArcRuntime.primaryArcTarget(
                forBundleID: "  com.apple.finder  ",
                selfBundleID: "com.halo.launcher"
            )
            XCTAssertEqual(resolved?.processIdentifier, finder.processIdentifier)
        }
    }

    // MARK: - liveRunningBundleIDs

    func testLiveRunningBundleIDsFiltersPoliciesPIDsTerminationAndWhitespace() {
        typealias LiveCandidate = NSWorkspaceArcRuntime.LiveRunningCandidate
        let candidates: [LiveCandidate] = [
            LiveCandidate(bundleIdentifier: "com.example.regular", processIdentifier: 1001, isTerminated: false, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "  com.example.accessory \n", processIdentifier: 1002, isTerminated: false, activationPolicy: .accessory),
            LiveCandidate(bundleIdentifier: "com.example.prohibited", processIdentifier: 1003, isTerminated: false, activationPolicy: .prohibited),
            LiveCandidate(bundleIdentifier: "com.example.zeroPid", processIdentifier: 0, isTerminated: false, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "com.example.negPid", processIdentifier: -42, isTerminated: false, activationPolicy: .accessory),
            LiveCandidate(bundleIdentifier: "com.example.terminatedRegular", processIdentifier: 1004, isTerminated: true, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "com.example.terminatedAccessory", processIdentifier: 1005, isTerminated: true, activationPolicy: .accessory),
            LiveCandidate(bundleIdentifier: nil, processIdentifier: 1006, isTerminated: false, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "", processIdentifier: 1007, isTerminated: false, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "   \t\n ", processIdentifier: 1008, isTerminated: false, activationPolicy: .accessory),
            // Bundle with both a prohibited helper and a live regular app should still be included.
            LiveCandidate(bundleIdentifier: "com.example.mixed", processIdentifier: 1009, isTerminated: false, activationPolicy: .prohibited),
            LiveCandidate(bundleIdentifier: "\tcom.example.mixed ", processIdentifier: 1010, isTerminated: false, activationPolicy: .regular),
        ]

        let result = NSWorkspaceArcRuntime.liveRunningBundleIDs(from: candidates)

        XCTAssertEqual(
            result,
            Set([
                "com.example.regular",
                "com.example.accessory",
                "com.example.mixed",
            ])
        )
    }

    func testHaloLiveRunningBundleIDsEmptyAndFinderConsistency() {
        XCTAssertTrue(NSRunningApplication.haloLiveRunningBundleIDs(from: []).isEmpty)
        if NSRunningApplication.haloLiveInstance(forBundleID: "com.apple.finder") != nil {
            XCTAssertTrue(
                NSRunningApplication.haloLiveRunningBundleIDs().contains("com.apple.finder")
            )
        }
    }
}
