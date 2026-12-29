import XCTest
@testable import HaloUI

final class LauncherSecondaryWindowActionTests: XCTestCase {
    // MARK: - LauncherSecondaryWindowActionPolicy direct truth tables

    func test_resolveWheelProfileEdit_exhaustiveTruthTable() {
        XCTAssertEqual(
            LauncherSecondaryWindowActionPolicy.resolveWheelProfileEdit(canOpenSecondaryWindow: false),
            .cancelAndRestoreFocus
        )
        XCTAssertEqual(
            LauncherSecondaryWindowActionPolicy.resolveWheelProfileEdit(canOpenSecondaryWindow: true),
            .openSettings
        )
    }

    func test_resolveArcEmptyCustom_exhaustiveTruthTable() {
        XCTAssertEqual(
            LauncherSecondaryWindowActionPolicy.resolveArcEmptyCustom(canOpenSecondaryWindow: false),
            .cancelAndRestoreFocus
        )
        XCTAssertEqual(
            LauncherSecondaryWindowActionPolicy.resolveArcEmptyCustom(canOpenSecondaryWindow: true),
            .openActionEditor
        )
    }

    func test_shouldRequestSettingsFocus_exhaustiveTruthTable() {
        XCTAssertFalse(
            LauncherSecondaryWindowActionPolicy.shouldRequestSettingsFocus(didOpenSecondaryWindow: false)
        )
        XCTAssertTrue(
            LauncherSecondaryWindowActionPolicy.shouldRequestSettingsFocus(didOpenSecondaryWindow: true)
        )
    }

    // MARK: - Combined 4-combination gate × action policy matrix

    func test_secondaryWindowActionPolicy_combinedWithGate_exhaustive4Combinations() {
        var casesChecked = 0
        for hasModalWindow in [false, true] {
            for isCapturingHotkey in [false, true] {
                casesChecked += 1
                let canOpen = LauncherSecondaryWindowGate.canOpenSecondaryWindow(
                    hasModalWindow: hasModalWindow,
                    isCapturingHotkey: isCapturingHotkey
                )
                let expectedAllowed = !hasModalWindow && !isCapturingHotkey
                XCTAssertEqual(canOpen, expectedAllowed)

                let wheelDecision = LauncherSecondaryWindowActionPolicy.resolveWheelProfileEdit(
                    canOpenSecondaryWindow: canOpen
                )
                XCTAssertEqual(
                    wheelDecision,
                    expectedAllowed ? .openSettings : .cancelAndRestoreFocus,
                    "Wheel profile edit mismatch for hasModalWindow=\(hasModalWindow), isCapturingHotkey=\(isCapturingHotkey)"
                )

                let arcDecision = LauncherSecondaryWindowActionPolicy.resolveArcEmptyCustom(
                    canOpenSecondaryWindow: canOpen
                )
                XCTAssertEqual(
                    arcDecision,
                    expectedAllowed ? .openActionEditor : .cancelAndRestoreFocus,
                    "Arc empty custom mismatch for hasModalWindow=\(hasModalWindow), isCapturingHotkey=\(isCapturingHotkey)"
                )

                XCTAssertEqual(
                    LauncherSecondaryWindowActionPolicy.shouldRequestSettingsFocus(
                        didOpenSecondaryWindow: canOpen
                    ),
                    expectedAllowed,
                    "Settings focus request mismatch for hasModalWindow=\(hasModalWindow), isCapturingHotkey=\(isCapturingHotkey)"
                )
            }
        }
        XCTAssertEqual(casesChecked, 4)
    }

    // MARK: - End-to-end flow invariants (no stranded focus, profile mutation, or focus pollution)

    func test_wheelProfileEditFlow_neverMutatesProfileOrFocusCoordinatorWhenBlocked() {
        struct WheelProfileEditFlow {
            var activeProfile = "profile-a"
            var pendingSettingsSection: String?
            var restoredPreviousFront = false
            var openedSettings = false

            mutating func editProfileInSettings(
                targetProfile: String,
                hasModalWindow: Bool,
                isCapturingHotkey: Bool
            ) {
                let canOpen = LauncherSecondaryWindowGate.canOpenSecondaryWindow(
                    hasModalWindow: hasModalWindow,
                    isCapturingHotkey: isCapturingHotkey
                )
                switch LauncherSecondaryWindowActionPolicy.resolveWheelProfileEdit(
                    canOpenSecondaryWindow: canOpen
                ) {
                case .cancelAndRestoreFocus:
                    restoredPreviousFront = true
                case .openSettings:
                    activeProfile = targetProfile
                    if LauncherSecondaryWindowActionPolicy.shouldRequestSettingsFocus(
                        didOpenSecondaryWindow: canOpen
                    ) {
                        pendingSettingsSection = "apps"
                    }
                    openedSettings = true
                }
            }
        }

        for hasModalWindow in [false, true] {
            for isCapturingHotkey in [false, true] {
                var flow = WheelProfileEditFlow()
                flow.editProfileInSettings(
                    targetProfile: "profile-b",
                    hasModalWindow: hasModalWindow,
                    isCapturingHotkey: isCapturingHotkey
                )
                let allowed = !hasModalWindow && !isCapturingHotkey
                XCTAssertEqual(flow.activeProfile, allowed ? "profile-b" : "profile-a")
                XCTAssertEqual(flow.pendingSettingsSection, allowed ? "apps" : nil)
                XCTAssertEqual(flow.openedSettings, allowed)
                XCTAssertEqual(flow.restoredPreviousFront, !allowed)
            }
        }
    }

    func test_arcEmptyCustomFlow_restoresFocusWhenGateBlocksOrOpenFails() {
        struct ArcEmptyCustomFlow {
            var openedBundleID: String?
            var restoredPreviousFront = false
            var restoredFallbackApp = false

            mutating func commitEmptyCustom(
                bundleID: String,
                hasModalWindow: Bool,
                isCapturingHotkey: Bool,
                openActionEditorSucceeds: Bool = true
            ) {
                let canOpen = LauncherSecondaryWindowGate.canOpenSecondaryWindow(
                    hasModalWindow: hasModalWindow,
                    isCapturingHotkey: isCapturingHotkey
                )
                switch LauncherSecondaryWindowActionPolicy.resolveArcEmptyCustom(
                    canOpenSecondaryWindow: canOpen
                ) {
                case .cancelAndRestoreFocus:
                    restoredPreviousFront = true
                case .openActionEditor:
                    if openActionEditorSucceeds {
                        openedBundleID = bundleID
                    } else {
                        restoredFallbackApp = true
                    }
                }
            }
        }

        // Gate blocked -> cancels & restores previous front app without attempting open.
        for (hasModal, isCapturing) in [(true, false), (false, true), (true, true)] {
            var blocked = ArcEmptyCustomFlow()
            blocked.commitEmptyCustom(
                bundleID: "com.apple.Safari",
                hasModalWindow: hasModal,
                isCapturingHotkey: isCapturing
            )
            XCTAssertNil(blocked.openedBundleID)
            XCTAssertTrue(blocked.restoredPreviousFront)
            XCTAssertFalse(blocked.restoredFallbackApp)
        }

        // Gate open, open succeeds -> opens Action Editor cleanly.
        var allowed = ArcEmptyCustomFlow()
        allowed.commitEmptyCustom(
            bundleID: "com.apple.Safari",
            hasModalWindow: false,
            isCapturingHotkey: false,
            openActionEditorSucceeds: true
        )
        XCTAssertEqual(allowed.openedBundleID, "com.apple.Safari")
        XCTAssertFalse(allowed.restoredPreviousFront)
        XCTAssertFalse(allowed.restoredFallbackApp)

        // Gate open initially, race causes openActionEditor to return false -> restores fallback app.
        var raced = ArcEmptyCustomFlow()
        raced.commitEmptyCustom(
            bundleID: "com.apple.Safari",
            hasModalWindow: false,
            isCapturingHotkey: false,
            openActionEditorSucceeds: false
        )
        XCTAssertNil(raced.openedBundleID)
        XCTAssertFalse(raced.restoredPreviousFront)
        XCTAssertTrue(raced.restoredFallbackApp)
    }
}
