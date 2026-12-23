import XCTest
import AppKit
@testable import HaloUI

/// Focus-aware menu bar: the quick whitelist toggle, the dimmed status
/// icon, and the whitelist edit behind the toggle. Tests run without the
/// app bundle's strings, so `NSLocalizedString` returns the English keys.
@MainActor
final class MenuBarWhitelistTests: XCTestCase {
    private let figma = MenuBarFocusState(bundleID: "com.figma.Desktop",
                                          appName: "Figma",
                                          isSuppressed: false)
    private var figmaSuppressed: MenuBarFocusState {
        MenuBarFocusState(bundleID: figma.bundleID, appName: figma.appName, isSuppressed: true)
    }

    private var toggled: [String] = []
    private var controller: MenuBarController!

    override func setUp() async throws {
        toggled = []
        controller = MenuBarController(
            onSummon: {},
            onSettings: {},
            onProfileSelect: { _ in },
            onToggleSuppressFocusApp: { [weak self] in self?.toggled.append($0) },
            onQuit: {}
        )
    }

    override func tearDown() async throws {
        if let controller {
            NSStatusBar.system.removeStatusItem(controller.statusItem)
        }
        controller = nil
    }

    // MARK: - Pure presentation

    func testPresentationWithoutFocusApp() {
        XCTAssertTrue(MenuBarFocusPresentation.isToggleHidden(for: nil))
        XCTAssertEqual(MenuBarFocusPresentation.iconAlpha(for: nil), 1.0)
        XCTAssertEqual(MenuBarFocusPresentation.toolTip(for: nil), "Halo")
    }

    func testPresentationUnsuppressed() {
        XCTAssertFalse(MenuBarFocusPresentation.isToggleHidden(for: figma))
        XCTAssertEqual(MenuBarFocusPresentation.toggleTitle(for: figma), "Suppress Halo in Figma")
        XCTAssertEqual(MenuBarFocusPresentation.iconAlpha(for: figma), 1.0)
        XCTAssertEqual(MenuBarFocusPresentation.toolTip(for: figma), "Halo")
    }

    func testPresentationSuppressed() {
        let state = figmaSuppressed
        XCTAssertFalse(MenuBarFocusPresentation.isToggleHidden(for: state))
        XCTAssertEqual(MenuBarFocusPresentation.toggleTitle(for: state), "Resume Halo in Figma")
        XCTAssertEqual(MenuBarFocusPresentation.iconAlpha(for: state), 0.45, accuracy: 0.0001)
        XCTAssertEqual(MenuBarFocusPresentation.toolTip(for: state), "Halo — Suppressed in Figma")
    }

    // MARK: - Controller wiring

    func testControllerStartsWithItemHiddenAndIconNormal() {
        XCTAssertNil(controller.focusState)
        XCTAssertTrue(controller.focusToggleItem.isHidden)
        XCTAssertEqual(controller.statusItem.button?.alphaValue ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo")
    }

    func testToggleItemSitsBetweenSummonAndProfile() {
        let titles = controller.menu.items.map(\.title)
        let summon = titles.firstIndex(of: "Summon Halo")
        let toggle = controller.menu.items.firstIndex { $0 === controller.focusToggleItem }
        let profile = titles.firstIndex(of: "Profile")
        XCTAssertNotNil(summon)
        XCTAssertNotNil(toggle)
        XCTAssertNotNil(profile)
        XCTAssertLessThan(summon!, toggle!)
        XCTAssertLessThan(toggle!, profile!)
        XCTAssertTrue(titles.contains("Settings…"))
        XCTAssertTrue(titles.contains("Quit Halo"))
    }

    func testControllerUnsuppressedState() {
        controller.setFocusApp(figma)
        let item = controller.focusToggleItem
        XCTAssertFalse(item.isHidden)
        XCTAssertEqual(item.title, "Suppress Halo in Figma")
        XCTAssertEqual(item.state, .off)
        XCTAssertEqual(controller.statusItem.button?.alphaValue ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo")
    }

    func testControllerSuppressedState() {
        controller.setFocusApp(figmaSuppressed)
        let item = controller.focusToggleItem
        XCTAssertFalse(item.isHidden)
        XCTAssertEqual(item.title, "Resume Halo in Figma")
        XCTAssertEqual(item.state, .off)
        XCTAssertEqual(controller.statusItem.button?.alphaValue ?? -1, 0.45, accuracy: 0.0001)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo — Suppressed in Figma")
    }

    func testControllerReturnsToNormalWhenFocusClears() {
        controller.setFocusApp(figmaSuppressed)
        controller.setFocusApp(nil)
        XCTAssertNil(controller.focusState)
        XCTAssertTrue(controller.focusToggleItem.isHidden)
        XCTAssertEqual(controller.statusItem.button?.alphaValue ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo")
    }

    func testClickingToggleReportsFocusedBundleID() throws {
        controller.setFocusApp(figma)
        let item = controller.focusToggleItem
        let target = try XCTUnwrap(item.target as? NSObject)
        let action = try XCTUnwrap(item.action)
        target.perform(action, with: item)
        XCTAssertEqual(toggled, ["com.figma.Desktop"])
    }

    // MARK: - Whitelist toggle

    func testToggleAddsMissingBundleID() {
        let result = MenuBarWhitelist.toggling("com.figma.Desktop", in: ["com.apple.Terminal"])
        XCTAssertEqual(result.list, ["com.apple.Terminal", "com.figma.Desktop"])
        XCTAssertTrue(result.isSuppressed)
    }

    func testToggleRemovesExistingBundleID() {
        let result = MenuBarWhitelist.toggling("com.figma.Desktop",
                                               in: ["com.figma.Desktop", "com.apple.Terminal"])
        XCTAssertEqual(result.list, ["com.apple.Terminal"])
        XCTAssertFalse(result.isSuppressed)
    }

    func testToggleTwiceRestoresOriginalList() {
        let original = ["com.apple.Terminal", "com.microsoft.rdc.macos"]
        let once = MenuBarWhitelist.toggling("com.figma.Desktop", in: original)
        let twice = MenuBarWhitelist.toggling("com.figma.Desktop", in: once.list)
        XCTAssertEqual(twice.list, original)
        XCTAssertFalse(twice.isSuppressed)
    }

    func testToggleRemovesDuplicateEntries() {
        let result = MenuBarWhitelist.toggling("com.figma.Desktop",
                                               in: ["com.figma.Desktop", "a", "com.figma.Desktop"])
        XCTAssertEqual(result.list, ["a"])
        XCTAssertFalse(result.isSuppressed)
    }

    func testRepeatedSetFocusAppIsIdempotent() {
        controller.setFocusApp(figmaSuppressed)
        controller.setFocusApp(figmaSuppressed)
        XCTAssertEqual(controller.focusState, figmaSuppressed)
        XCTAssertEqual(controller.focusToggleItem.title, "Resume Halo in Figma")
        XCTAssertEqual(controller.statusItem.button?.alphaValue ?? -1, 0.45, accuracy: 0.0001)
    }
}
