import XCTest
import HaloCore

final class MainMenuPolicyTests: XCTestCase {
    func testShouldRouteKeyEquivalentTruthTable() {
        XCTAssertTrue(
            MainMenuPolicy.shouldRouteKeyEquivalent(
                isLauncherOverlayActive: false,
                isCapturingHotkey: false
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.shouldRouteKeyEquivalent(
                isLauncherOverlayActive: true,
                isCapturingHotkey: false
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.shouldRouteKeyEquivalent(
                isLauncherOverlayActive: false,
                isCapturingHotkey: true
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.shouldRouteKeyEquivalent(
                isLauncherOverlayActive: true,
                isCapturingHotkey: true
            )
        )
    }

    func testCanOpenSettingsFromMenuTruthTable() {
        XCTAssertTrue(
            MainMenuPolicy.canOpenSettingsFromMenu(
                isWelcomePresented: false,
                isCapturingHotkey: false
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.canOpenSettingsFromMenu(
                isWelcomePresented: true,
                isCapturingHotkey: false
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.canOpenSettingsFromMenu(
                isWelcomePresented: false,
                isCapturingHotkey: true
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.canOpenSettingsFromMenu(
                isWelcomePresented: true,
                isCapturingHotkey: true
            )
        )
    }

    func testCanHideApplicationFromMenuTruthTable() {
        XCTAssertTrue(
            MainMenuPolicy.canHideApplicationFromMenu(
                isWelcomePresented: false,
                isCapturingHotkey: false
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.canHideApplicationFromMenu(
                isWelcomePresented: true,
                isCapturingHotkey: false
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.canHideApplicationFromMenu(
                isWelcomePresented: false,
                isCapturingHotkey: true
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.canHideApplicationFromMenu(
                isWelcomePresented: true,
                isCapturingHotkey: true
            )
        )
    }

    func testCanHideOtherApplicationsFromMenuTruthTable() {
        XCTAssertTrue(
            MainMenuPolicy.canHideOtherApplicationsFromMenu(
                isWelcomePresented: false,
                isCapturingHotkey: false
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.canHideOtherApplicationsFromMenu(
                isWelcomePresented: true,
                isCapturingHotkey: false
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.canHideOtherApplicationsFromMenu(
                isWelcomePresented: false,
                isCapturingHotkey: true
            )
        )
        XCTAssertFalse(
            MainMenuPolicy.canHideOtherApplicationsFromMenu(
                isWelcomePresented: true,
                isCapturingHotkey: true
            )
        )
    }
}
