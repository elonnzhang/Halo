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
    private var launchSceneCalls = 0
    private var presenterToggles = 0
    private var studioOpens = 0
    private var practiceOpens = 0
    private var controller: MenuBarController!

    override func setUp() async throws {
        toggled = []
        launchSceneCalls = 0
        presenterToggles = 0
        studioOpens = 0
        practiceOpens = 0
        controller = MenuBarController(
            onSummon: {},
            onSettings: {},
            onProfileSelect: { _ in },
            onToggleSuppressFocusApp: { [weak self] in self?.toggled.append($0) },
            onLaunchActiveScene: { [weak self] in self?.launchSceneCalls += 1 },
            onTogglePresenterMode: { [weak self] in self?.presenterToggles += 1 },
            onOpenStudio: { [weak self] in self?.studioOpens += 1 },
            onOpenPractice: { [weak self] in self?.practiceOpens += 1 },
            onQuit: {}
        )
    }

    override func tearDown() async throws {
        controller?.teardown()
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

    func testToolTipFourCombinationsAndDefaultArgCompatibility() {
        // 1. normal (presenter off, not suppressed)
        XCTAssertEqual(MenuBarFocusPresentation.toolTip(for: nil, presenterModeEnabled: false), "Halo")
        XCTAssertEqual(MenuBarFocusPresentation.toolTip(for: figma, presenterModeEnabled: false), "Halo")

        // 2. suppressed (presenter off, suppressed)
        XCTAssertEqual(
            MenuBarFocusPresentation.toolTip(for: figmaSuppressed, presenterModeEnabled: false),
            "Halo — Suppressed in Figma"
        )

        // 3. presenterOnly (presenter on, not suppressed)
        XCTAssertEqual(
            MenuBarFocusPresentation.toolTip(for: nil, presenterModeEnabled: true),
            "Halo — Presenter mode"
        )
        XCTAssertEqual(
            MenuBarFocusPresentation.toolTip(for: figma, presenterModeEnabled: true),
            "Halo — Presenter mode"
        )

        // 4. presenterAndSuppressed (presenter on, suppressed)
        XCTAssertEqual(
            MenuBarFocusPresentation.toolTip(for: figmaSuppressed, presenterModeEnabled: true),
            "Halo — Presenter mode · Suppressed in Figma"
        )

        // Default-argument backward compatibility
        XCTAssertEqual(MenuBarFocusPresentation.toolTip(for: nil), "Halo")
        XCTAssertEqual(MenuBarFocusPresentation.toolTip(for: figma), "Halo")
        XCTAssertEqual(MenuBarFocusPresentation.toolTip(for: figmaSuppressed), "Halo — Suppressed in Figma")
    }

    // MARK: - Controller wiring

    func testControllerStartsWithItemHiddenAndIconNormal() {
        XCTAssertNil(controller.focusState)
        XCTAssertTrue(controller.focusToggleItem.isHidden)
        XCTAssertEqual(controller.statusItem.button?.alphaValue ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo")
        XCTAssertEqual(controller.statusItem.button?.accessibilityLabel(), "Halo")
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

    func testToggleIgnoresEmptyAndWhitespaceBundleIDs() {
        let original = ["com.apple.Terminal"]
        for blank in ["", "   ", "\t\n  "] {
            let result = MenuBarWhitelist.toggling(blank, in: original)
            XCTAssertEqual(result.list, original)
            XCTAssertFalse(result.isSuppressed)
        }
    }

    func testToggleTrimsPaddedInsertionAndRemovesPaddedExistingEntries() {
        let inserted = MenuBarWhitelist.toggling("  com.apple.Safari \n", in: ["com.apple.Terminal"])
        XCTAssertEqual(inserted.list, ["com.apple.Terminal", "com.apple.Safari"])
        XCTAssertTrue(inserted.isSuppressed)

        // Removing with a clean ID removes all padded variants in the list.
        let removedClean = MenuBarWhitelist.toggling(
            "com.apple.Safari",
            in: [" com.apple.Safari ", "com.apple.Terminal", "\tcom.apple.Safari\n", "com.apple.Safari"]
        )
        XCTAssertEqual(removedClean.list, ["com.apple.Terminal"])
        XCTAssertFalse(removedClean.isSuppressed)

        // Removing with a padded ID matches a clean existing entry.
        let removedPadded = MenuBarWhitelist.toggling(
            "  com.apple.Safari  ",
            in: ["com.apple.Safari", "com.apple.Terminal"]
        )
        XCTAssertEqual(removedPadded.list, ["com.apple.Terminal"])
        XCTAssertFalse(removedPadded.isSuppressed)
    }

    func testRepeatedSetFocusAppIsIdempotent() {
        controller.setFocusApp(figmaSuppressed)
        controller.setFocusApp(figmaSuppressed)
        XCTAssertEqual(controller.focusState, figmaSuppressed)
        XCTAssertEqual(controller.focusToggleItem.title, "Resume Halo in Figma")
        XCTAssertEqual(controller.statusItem.button?.alphaValue ?? -1, 0.45, accuracy: 0.0001)
    }

    // MARK: - Launch Scene

    func testLaunchSceneStartsHidden() {
        XCTAssertTrue(controller.launchSceneItem.isHidden)
    }

    func testLaunchSceneShowsTitledItemWithPinnedApps() {
        controller.setLaunchScene(profileName: "Work", hasPinnedApps: true)
        XCTAssertFalse(controller.launchSceneItem.isHidden)
        XCTAssertEqual(controller.launchSceneItem.title, "Launch “Work”")
    }

    func testLaunchSceneHidesWithoutPinnedApps() {
        controller.setLaunchScene(profileName: "Work", hasPinnedApps: true)
        controller.setLaunchScene(profileName: "Empty", hasPinnedApps: false)
        XCTAssertTrue(controller.launchSceneItem.isHidden)
    }

    func testLaunchSceneTitleTrimsAndFallsBackWhenBlank() {
        XCTAssertEqual(MenuBarFocusPresentation.launchSceneTitle(profileName: "Work"), "Launch “Work”")
        XCTAssertEqual(MenuBarFocusPresentation.launchSceneTitle(profileName: "  Design \n"), "Launch “Design”")
        XCTAssertEqual(MenuBarFocusPresentation.launchSceneTitle(profileName: ""), "Launch Scene")
        XCTAssertEqual(MenuBarFocusPresentation.launchSceneTitle(profileName: "   \t\n "), "Launch Scene")

        controller.setLaunchScene(profileName: "  Focus  ", hasPinnedApps: true)
        XCTAssertFalse(controller.launchSceneItem.isHidden)
        XCTAssertEqual(controller.launchSceneItem.title, "Launch “Focus”")

        // Padded equivalent of the same trimmed name is treated as an idempotent no-op.
        controller.launchSceneItem.title = "SENTINEL"
        controller.setLaunchScene(profileName: "Focus", hasPinnedApps: true)
        XCTAssertEqual(controller.launchSceneItem.title, "SENTINEL")

        // Blank profile name falls back to localized "Launch Scene", never "Launch “   ”".
        controller.setLaunchScene(profileName: "   ", hasPinnedApps: true)
        XCTAssertFalse(controller.launchSceneItem.isHidden)
        XCTAssertEqual(controller.launchSceneItem.title, "Launch Scene")
    }

    func testLaunchSceneHiddenWhenHandlerNilAndTogglesWhenProvided() throws {
        let withoutHandler = MenuBarController(
            onSummon: {},
            onSettings: {},
            onProfileSelect: { _ in },
            onToggleSuppressFocusApp: { _ in },
            onLaunchActiveScene: nil,
            onQuit: {}
        )
        defer { withoutHandler.teardown() }

        XCTAssertTrue(withoutHandler.launchSceneItem.isHidden)
        withoutHandler.setLaunchScene(profileName: "Work", hasPinnedApps: true)
        XCTAssertTrue(
            withoutHandler.launchSceneItem.isHidden,
            "launchSceneItem must remain hidden when onLaunchActiveScene is nil even if hasPinnedApps is true"
        )
        withoutHandler.setLaunchScene(profileName: "Work", hasPinnedApps: false)
        XCTAssertTrue(withoutHandler.launchSceneItem.isHidden)

        // When onLaunchActiveScene is provided, visibility toggles cleanly and clicking fires the handler.
        controller.setLaunchScene(profileName: "Work", hasPinnedApps: true)
        XCTAssertFalse(controller.launchSceneItem.isHidden)
        XCTAssertEqual(controller.launchSceneItem.title, "Launch “Work”")
        let target = try XCTUnwrap(controller.launchSceneItem.target as? NSObject)
        let action = try XCTUnwrap(controller.launchSceneItem.action)
        target.perform(action, with: controller.launchSceneItem)
        XCTAssertEqual(launchSceneCalls, 1)

        controller.setLaunchScene(profileName: "Work", hasPinnedApps: false)
        XCTAssertTrue(controller.launchSceneItem.isHidden)
    }

    // MARK: - Presenter Mode

    func testPresenterItemSitsBetweenLaunchSceneAndSettings() {
        let items = controller.menu.items
        let scene = items.firstIndex { $0 === controller.launchSceneItem }
        let presenter = items.firstIndex { $0 === controller.presenterModeItem }
        let settings = items.firstIndex { $0.title == "Settings…" }
        XCTAssertNotNil(scene)
        XCTAssertNotNil(presenter)
        XCTAssertNotNil(settings)
        XCTAssertLessThan(scene!, presenter!)
        XCTAssertLessThan(presenter!, settings!)
        XCTAssertEqual(controller.presenterModeItem.title, "Presenter mode")
        XCTAssertFalse(controller.presenterModeItem.isHidden)
        XCTAssertEqual(controller.presenterModeItem.state, .off)
    }

    func testSetPresenterModeSyncsCheckMark() {
        controller.setPresenterMode(true)
        XCTAssertEqual(controller.presenterModeItem.state, .on)
        controller.setPresenterMode(true)
        XCTAssertEqual(controller.presenterModeItem.state, .on)
        controller.setPresenterMode(false)
        XCTAssertEqual(controller.presenterModeItem.state, .off)
    }

    func testClickingPresenterItemFiresToggle() throws {
        let item = controller.presenterModeItem
        let target = try XCTUnwrap(item.target as? NSObject)
        let action = try XCTUnwrap(item.action)
        target.perform(action, with: item)
        XCTAssertEqual(presenterToggles, 1)
        XCTAssertEqual(item.state, .off, "the check mark only follows setPresenterMode")
    }

    func testPresenterItemHiddenWithoutHandler() {
        let bare = MenuBarController(
            onSummon: {},
            onSettings: {},
            onProfileSelect: { _ in },
            onToggleSuppressFocusApp: { _ in },
            onQuit: {}
        )
        defer { bare.teardown() }
        XCTAssertTrue(bare.presenterModeItem.isHidden)
        XCTAssertTrue(bare.studioItem.isHidden)
        XCTAssertTrue(bare.practiceItem.isHidden)
    }

    func testPresenterModeUpdatesToolTipWithAndWithoutSuppression() {
        controller.setPresenterMode(true)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo — Presenter mode")
        XCTAssertEqual(controller.statusItem.button?.accessibilityLabel(), "Halo — Presenter mode")

        controller.setFocusApp(figma)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo — Presenter mode")
        XCTAssertEqual(controller.statusItem.button?.accessibilityLabel(), "Halo — Presenter mode")

        controller.setFocusApp(figmaSuppressed)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo — Presenter mode · Suppressed in Figma")
        XCTAssertEqual(controller.statusItem.button?.accessibilityLabel(), "Halo — Presenter mode · Suppressed in Figma")

        controller.setPresenterMode(false)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo — Suppressed in Figma")
        XCTAssertEqual(controller.statusItem.button?.accessibilityLabel(), "Halo — Suppressed in Figma")

        controller.setPresenterMode(true)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo — Presenter mode · Suppressed in Figma")
        XCTAssertEqual(controller.statusItem.button?.accessibilityLabel(), "Halo — Presenter mode · Suppressed in Figma")

        controller.setFocusApp(nil)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo — Presenter mode")
        XCTAssertEqual(controller.statusItem.button?.accessibilityLabel(), "Halo — Presenter mode")

        controller.setPresenterMode(false)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo")
        XCTAssertEqual(controller.statusItem.button?.accessibilityLabel(), "Halo")
    }

    func testAccessibilityLabelStaysSyncedAcrossAllFourStatesAndResets() {
        let button = controller.statusItem.button
        XCTAssertNotNil(button)

        // 1. Normal (no focus, presenter off)
        XCTAssertEqual(button?.accessibilityLabel(), "Halo")
        XCTAssertEqual(button?.accessibilityLabel(), button?.toolTip)

        // Unsuppressed focus app still reports normal label
        controller.setFocusApp(figma)
        XCTAssertEqual(button?.accessibilityLabel(), "Halo")
        XCTAssertEqual(button?.accessibilityLabel(), button?.toolTip)

        // 2. Suppressed (presenter off)
        controller.setFocusApp(figmaSuppressed)
        XCTAssertEqual(button?.accessibilityLabel(), "Halo — Suppressed in Figma")
        XCTAssertEqual(button?.accessibilityLabel(), button?.toolTip)

        // 4. Presenter + suppressed
        controller.setPresenterMode(true)
        XCTAssertEqual(button?.accessibilityLabel(), "Halo — Presenter mode · Suppressed in Figma")
        XCTAssertEqual(button?.accessibilityLabel(), button?.toolTip)

        // 3. Presenter-only when focus clears
        controller.setFocusApp(nil)
        XCTAssertEqual(button?.accessibilityLabel(), "Halo — Presenter mode")
        XCTAssertEqual(button?.accessibilityLabel(), button?.toolTip)

        // Reset back to normal when presenter turns off
        controller.setPresenterMode(false)
        XCTAssertEqual(button?.accessibilityLabel(), "Halo")
        XCTAssertEqual(button?.accessibilityLabel(), button?.toolTip)

        // Suppressed resets cleanly to normal when focus clears
        controller.setFocusApp(figmaSuppressed)
        XCTAssertEqual(button?.accessibilityLabel(), "Halo — Suppressed in Figma")
        controller.setFocusApp(nil)
        XCTAssertEqual(button?.accessibilityLabel(), "Halo")
        XCTAssertEqual(button?.accessibilityLabel(), button?.toolTip)
    }

    // MARK: - Studio & Practice quick-launch

    func testStudioAndPracticeItemsSitAboveSettingsAndFireHandlers() throws {
        let items = controller.menu.items
        let presenter = try XCTUnwrap(items.firstIndex { $0 === controller.presenterModeItem })
        let studio = try XCTUnwrap(items.firstIndex { $0 === controller.studioItem })
        let practice = try XCTUnwrap(items.firstIndex { $0 === controller.practiceItem })
        let settings = try XCTUnwrap(items.firstIndex { $0.title == "Settings…" })

        XCTAssertLessThan(presenter, studio)
        XCTAssertLessThan(studio, practice)
        XCTAssertLessThan(practice, settings)
        XCTAssertEqual(controller.studioItem.title, "Halo Studio…")
        XCTAssertEqual(controller.practiceItem.title, "Practice Mode…")
        XCTAssertFalse(controller.studioItem.isHidden)
        XCTAssertFalse(controller.practiceItem.isHidden)

        let studioTarget = try XCTUnwrap(controller.studioItem.target as? NSObject)
        let studioAction = try XCTUnwrap(controller.studioItem.action)
        studioTarget.perform(studioAction, with: controller.studioItem)
        XCTAssertEqual(studioOpens, 1)

        let practiceTarget = try XCTUnwrap(controller.practiceItem.target as? NSObject)
        let practiceAction = try XCTUnwrap(controller.practiceItem.action)
        practiceTarget.perform(practiceAction, with: controller.practiceItem)
        XCTAssertEqual(practiceOpens, 1)
    }

    // MARK: - Profiles

    func testSingleProfileHidesSubmenu() {
        controller.setProfiles([(id: UUID(), name: "Default", isActive: true)])
        XCTAssertTrue(controller.profileItem.isHidden)
        XCTAssertEqual(controller.profileMenu.items.map(\.title), ["Default"])
    }

    func testMultipleProfilesShowSubmenuAndCheckActive() {
        let work = UUID()
        let home = UUID()
        controller.setProfiles([
            (id: work, name: "Work", isActive: false),
            (id: home, name: "Home", isActive: true),
        ])
        XCTAssertFalse(controller.profileItem.isHidden)
        let items = controller.profileMenu.items
        XCTAssertEqual(items.map(\.title), ["Work", "Home"])
        XCTAssertEqual(items.map(\.state), [.off, .on])
        XCTAssertEqual(items.compactMap { $0.representedObject as? UUID }, [work, home])
    }

    func testSetProfilesReplacesPreviousEntries() {
        controller.setProfiles([
            (id: UUID(), name: "A", isActive: true),
            (id: UUID(), name: "B", isActive: false),
        ])
        controller.setProfiles([(id: UUID(), name: "C", isActive: true)])
        XCTAssertEqual(controller.profileMenu.items.map(\.title), ["C"])
        XCTAssertTrue(controller.profileItem.isHidden)
    }

    func testProfileItemTitleShowsActiveProfileAndFallsBackWhenEmpty() {
        XCTAssertEqual(MenuBarFocusPresentation.profileMenuTitle(activeProfileName: "Work"), "Profile · Work")
        XCTAssertEqual(MenuBarFocusPresentation.profileMenuTitle(activeProfileName: nil), "Profile")
        XCTAssertEqual(MenuBarFocusPresentation.profileMenuTitle(activeProfileName: "   "), "Profile")

        let work = UUID()
        let home = UUID()
        controller.setProfiles([
            (id: work, name: "Work", isActive: true),
            (id: home, name: "Home", isActive: false),
        ])
        XCTAssertEqual(controller.profileItem.title, "Profile · Work")

        controller.setProfiles([
            (id: work, name: "Work", isActive: false),
            (id: home, name: "Home", isActive: true),
        ])
        XCTAssertEqual(controller.profileItem.title, "Profile · Home")

        controller.setProfiles([
            (id: work, name: "   ", isActive: true),
            (id: home, name: "Home", isActive: false),
        ])
        XCTAssertEqual(controller.profileItem.title, "Profile")

        controller.setProfiles([
            (id: work, name: "Work", isActive: false),
            (id: home, name: "Home", isActive: false),
        ])
        XCTAssertEqual(controller.profileItem.title, "Profile")
    }

    func testSummonItemTitleUpdatesWithShortcutHintAndFallsBackWhenEmpty() {
        XCTAssertEqual(MenuBarFocusPresentation.summonItemTitle(shortcutLabel: "⌥⌘ Space"), "Summon Halo (⌥⌘ Space)")
        XCTAssertEqual(MenuBarFocusPresentation.summonItemTitle(shortcutLabel: nil), "Summon Halo")
        XCTAssertEqual(MenuBarFocusPresentation.summonItemTitle(shortcutLabel: "  "), "Summon Halo")

        XCTAssertEqual(controller.summonItem.title, "Summon Halo")

        controller.setSummonShortcut("⌥⌘ Space")
        XCTAssertEqual(controller.summonItem.title, "Summon Halo (⌥⌘ Space)")

        controller.setSummonShortcut("⌥Space")
        XCTAssertEqual(controller.summonItem.title, "Summon Halo (⌥Space)")

        controller.setSummonShortcut("")
        XCTAssertEqual(controller.summonItem.title, "Summon Halo")

        controller.setSummonShortcut(nil)
        XCTAssertEqual(controller.summonItem.title, "Summon Halo")
    }

    func testRepeatedIdenticalSetProfilesPreservesMenuItemIdentityAndUpdatesOnChange() {
        let work = UUID()
        let home = UUID()
        let initial: [(id: UUID, name: String, isActive: Bool)] = [
            (id: work, name: "Work", isActive: true),
            (id: home, name: "Home", isActive: false),
        ]

        controller.setProfiles(initial)
        let firstItems = controller.profileMenu.items
        XCTAssertEqual(firstItems.count, 2)

        // Identical input is a true no-op: exact NSMenuItem instances are preserved.
        controller.setProfiles(initial)
        let secondItems = controller.profileMenu.items
        XCTAssertEqual(secondItems.count, 2)
        XCTAssertTrue(firstItems[0] === secondItems[0])
        XCTAssertTrue(firstItems[1] === secondItems[1])

        // Changing active profile rebuilds immediately.
        controller.setProfiles([
            (id: work, name: "Work", isActive: false),
            (id: home, name: "Home", isActive: true),
        ])
        let thirdItems = controller.profileMenu.items
        XCTAssertEqual(thirdItems.count, 2)
        XCTAssertFalse(firstItems[0] === thirdItems[0])
        XCTAssertEqual(thirdItems.map(\.state), [.off, .on])
        XCTAssertEqual(controller.profileItem.title, "Profile · Home")
    }

    func testRepeatedIdenticalMenuSettersAreNoOpsAndStillUpdateOnChange() {
        // Summon shortcut: repeated identical value skips rewrite; changed value updates.
        controller.setSummonShortcut("⌥⌘ Space")
        XCTAssertEqual(controller.summonItem.title, "Summon Halo (⌥⌘ Space)")
        controller.summonItem.title = "SENTINEL"
        controller.setSummonShortcut("  ⌥⌘ Space  ")
        XCTAssertEqual(controller.summonItem.title, "SENTINEL", "identical normalized shortcut should be a no-op")
        controller.setSummonShortcut("⌃Space")
        XCTAssertEqual(controller.summonItem.title, "Summon Halo (⌃Space)")

        // Launch scene: repeated identical state skips rewrite; changed state updates.
        controller.setLaunchScene(profileName: "Work", hasPinnedApps: true)
        XCTAssertFalse(controller.launchSceneItem.isHidden)
        XCTAssertEqual(controller.launchSceneItem.title, "Launch “Work”")
        controller.launchSceneItem.title = "SENTINEL"
        controller.setLaunchScene(profileName: "Work", hasPinnedApps: true)
        XCTAssertEqual(controller.launchSceneItem.title, "SENTINEL", "identical launch scene should be a no-op")
        controller.setLaunchScene(profileName: "Design", hasPinnedApps: true)
        XCTAssertEqual(controller.launchSceneItem.title, "Launch “Design”")
        controller.setLaunchScene(profileName: "Design", hasPinnedApps: false)
        XCTAssertTrue(controller.launchSceneItem.isHidden)
        // Repeated hidden call with a different profile name stays a no-op.
        controller.launchSceneItem.title = "HIDDEN_SENTINEL"
        controller.setLaunchScene(profileName: "Other", hasPinnedApps: false)
        XCTAssertTrue(controller.launchSceneItem.isHidden)
        XCTAssertEqual(controller.launchSceneItem.title, "HIDDEN_SENTINEL")

        // Presenter mode: repeated identical value skips tooltip/state rewrite; changed value updates.
        controller.setPresenterMode(true)
        XCTAssertEqual(controller.presenterModeItem.state, .on)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo — Presenter mode")
        controller.statusItem.button?.toolTip = "SENTINEL"
        controller.setPresenterMode(true)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "SENTINEL", "identical presenter mode should be a no-op")
        controller.setPresenterMode(false)
        XCTAssertEqual(controller.presenterModeItem.state, .off)
        XCTAssertEqual(controller.statusItem.button?.toolTip, "Halo")
    }

    // MARK: - Lifecycle & deinit cleanup

    func testControllerDeallocatesCleanlyWithoutExplicitTeardown() {
        weak var weakController: MenuBarController?
        var removedCount = 0

        do {
            let local = MenuBarController(
                onSummon: {},
                onSettings: {},
                onProfileSelect: { _ in },
                onToggleSuppressFocusApp: { _ in },
                onQuit: {}
            )
            weakController = local
            local.onDidRemoveStatusItemForTesting = { _ in
                removedCount += 1
            }
        }

        XCTAssertNil(weakController)
        XCTAssertEqual(removedCount, 1)
    }

    func testTeardownIsIdempotentAndSafeBeforeDeinit() {
        weak var weakController: MenuBarController?
        var removedCount = 0

        do {
            let local = MenuBarController(
                onSummon: {},
                onSettings: {},
                onProfileSelect: { _ in },
                onToggleSuppressFocusApp: { _ in },
                onQuit: {}
            )
            weakController = local
            local.onDidRemoveStatusItemForTesting = { _ in
                removedCount += 1
            }

            local.teardown()
            XCTAssertEqual(removedCount, 1)
            // Repeated teardown() must be a safe no-op.
            local.teardown()
            XCTAssertEqual(removedCount, 1)
        }

        // deinit must not remove the status item a second time after teardown().
        XCTAssertNil(weakController)
        XCTAssertEqual(removedCount, 1)
    }

    func testExternalStatusItemRemovalFollowedByDeinitIsSafe() {
        weak var weakController: MenuBarController?

        do {
            let local = MenuBarController(
                onSummon: {},
                onSettings: {},
                onProfileSelect: { _ in },
                onToggleSuppressFocusApp: { _ in },
                onQuit: {}
            )
            weakController = local
            NSStatusBar.system.removeStatusItem(local.statusItem)
        }

        XCTAssertNil(weakController)
    }

    // MARK: - Modal-session menu validation & guards

    func testMenuBarActionPolicyTruthTable() {
        // Backward-compatible 2-argument default (isCapturingHotkey defaults to false).
        XCTAssertTrue(MenuBarActionPolicy.isActionEnabled(isQuit: false, hasModalWindow: false))
        XCTAssertFalse(MenuBarActionPolicy.isActionEnabled(isQuit: false, hasModalWindow: true))
        XCTAssertTrue(MenuBarActionPolicy.isActionEnabled(isQuit: true, hasModalWindow: false))
        XCTAssertTrue(MenuBarActionPolicy.isActionEnabled(isQuit: true, hasModalWindow: true))

        // Exhaustive 8-case truth table for (isQuit, hasModalWindow, isCapturingHotkey).
        let cases: [(isQuit: Bool, hasModalWindow: Bool, isCapturingHotkey: Bool, expected: Bool)] = [
            (false, false, false, true),
            (false, false, true,  false),
            (false, true,  false, false),
            (false, true,  true,  false),
            (true,  false, false, true),
            (true,  false, true,  true),
            (true,  true,  false, true),
            (true,  true,  true,  true),
        ]
        XCTAssertEqual(cases.count, 8)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.isQuit ? 4 : 0) | (c.hasModalWindow ? 2 : 0) | (c.isCapturingHotkey ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                MenuBarActionPolicy.isActionEnabled(
                    isQuit: c.isQuit,
                    hasModalWindow: c.hasModalWindow,
                    isCapturingHotkey: c.isCapturingHotkey
                ),
                c.expected,
                "Mismatch for isQuit=\(c.isQuit) hasModalWindow=\(c.hasModalWindow) isCapturingHotkey=\(c.isCapturingHotkey)"
            )
        }
        XCTAssertEqual(seen.count, 8, "Truth table must cover all 8 combinations")
    }

    func testValidateMenuItemDisablesNonQuitItemsDuringModalAndRestoresAfter() throws {
        var modalActive = true
        controller.hasModalWindowOverride = { modalActive }
        controller.setFocusApp(figma)
        controller.setLaunchScene(profileName: "Work", hasPinnedApps: true)
        controller.setProfiles([
            (id: UUID(), name: "Work", isActive: true),
            (id: UUID(), name: "Home", isActive: false),
        ])

        let nonQuitMainItems = [
            controller.summonItem,
            controller.focusToggleItem,
            controller.launchSceneItem,
            controller.presenterModeItem,
            controller.studioItem,
            controller.practiceItem,
            controller.settingsItem,
        ]
        let profileItems = controller.profileMenu.items
        XCTAssertEqual(profileItems.count, 2)

        controller.menu.update()
        controller.profileMenu.update()

        for item in nonQuitMainItems + profileItems {
            let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
            XCTAssertFalse(
                validator.validateMenuItem(item),
                "expected \(item.title) to be disabled while a modal window is active"
            )
            XCTAssertFalse(
                item.isEnabled,
                "expected menu.update() to disable \(item.title) while a modal window is active"
            )
        }

        let quitValidator = try XCTUnwrap(controller.quitItem.target as? NSMenuItemValidation)
        XCTAssertTrue(quitValidator.validateMenuItem(controller.quitItem))
        XCTAssertTrue(controller.quitItem.isEnabled)

        modalActive = false
        controller.menu.update()
        controller.profileMenu.update()

        for item in nonQuitMainItems + profileItems + [controller.quitItem] {
            let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
            XCTAssertTrue(
                validator.validateMenuItem(item),
                "expected \(item.title) to re-enable once the modal window closes"
            )
            XCTAssertTrue(item.isEnabled)
        }
    }

    func testValidateMenuItemPreservesNonModalDisabledItemsWhenNoModalActive() throws {
        let bare = MenuBarController(
            onSummon: {},
            onSettings: {},
            onProfileSelect: { _ in },
            onToggleSuppressFocusApp: { _ in },
            onQuit: {}
        )
        defer { bare.teardown() }
        bare.hasModalWindowOverride = { false }

        bare.menu.update()

        // Without focus app or optional handlers, those items remain disabled even outside modals.
        for item in [
            bare.focusToggleItem,
            bare.launchSceneItem,
            bare.presenterModeItem,
            bare.studioItem,
            bare.practiceItem,
        ] {
            let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
            XCTAssertFalse(validator.validateMenuItem(item))
            XCTAssertFalse(item.isEnabled)
        }

        XCTAssertTrue(bare.summonItem.isEnabled)
        XCTAssertTrue(bare.settingsItem.isEnabled)
        XCTAssertTrue(bare.quitItem.isEnabled)
    }

    func testDirectActionsBlockedDuringModalExceptQuit() throws {
        var summonCalls = 0
        var settingsCalls = 0
        var profileSelections: [UUID] = []
        var focusToggles: [String] = []
        var sceneCalls = 0
        var presenterCalls = 0
        var studioCalls = 0
        var practiceCalls = 0
        var quitCalls = 0
        var modalActive = true

        let guarded = MenuBarController(
            onSummon: { summonCalls += 1 },
            onSettings: { settingsCalls += 1 },
            onProfileSelect: { profileSelections.append($0) },
            onToggleSuppressFocusApp: { focusToggles.append($0) },
            onLaunchActiveScene: { sceneCalls += 1 },
            onTogglePresenterMode: { presenterCalls += 1 },
            onOpenStudio: { studioCalls += 1 },
            onOpenPractice: { practiceCalls += 1 },
            onQuit: { quitCalls += 1 }
        )
        defer { guarded.teardown() }
        guarded.hasModalWindowOverride = { modalActive }
        guarded.setFocusApp(figma)
        guarded.setLaunchScene(profileName: "Work", hasPinnedApps: true)
        let workID = UUID()
        let homeID = UUID()
        guarded.setProfiles([
            (id: workID, name: "Work", isActive: true),
            (id: homeID, name: "Home", isActive: false),
        ])

        func trigger(_ item: NSMenuItem) throws {
            let target = try XCTUnwrap(item.target as? NSObject)
            let action = try XCTUnwrap(item.action)
            target.perform(action, with: item)
        }

        // While modal is active, direct invocation of every non-Quit action is blocked.
        try trigger(guarded.summonItem)
        try trigger(guarded.focusToggleItem)
        try trigger(try XCTUnwrap(guarded.profileMenu.items.last))
        try trigger(guarded.launchSceneItem)
        try trigger(guarded.presenterModeItem)
        try trigger(guarded.studioItem)
        try trigger(guarded.practiceItem)
        try trigger(guarded.settingsItem)
        try trigger(guarded.quitItem)

        XCTAssertEqual(summonCalls, 0)
        XCTAssertEqual(focusToggles, [])
        XCTAssertEqual(profileSelections, [])
        XCTAssertEqual(sceneCalls, 0)
        XCTAssertEqual(presenterCalls, 0)
        XCTAssertEqual(studioCalls, 0)
        XCTAssertEqual(practiceCalls, 0)
        XCTAssertEqual(settingsCalls, 0)
        XCTAssertEqual(quitCalls, 1, "Quit Halo must remain callable during a modal session")

        // Once the modal window closes, every action fires normally.
        modalActive = false
        try trigger(guarded.summonItem)
        try trigger(guarded.focusToggleItem)
        try trigger(try XCTUnwrap(guarded.profileMenu.items.last))
        try trigger(guarded.launchSceneItem)
        try trigger(guarded.presenterModeItem)
        try trigger(guarded.studioItem)
        try trigger(guarded.practiceItem)
        try trigger(guarded.settingsItem)
        try trigger(guarded.quitItem)

        XCTAssertEqual(summonCalls, 1)
        XCTAssertEqual(focusToggles, [figma.bundleID])
        XCTAssertEqual(profileSelections, [homeID])
        XCTAssertEqual(sceneCalls, 1)
        XCTAssertEqual(presenterCalls, 1)
        XCTAssertEqual(studioCalls, 1)
        XCTAssertEqual(practiceCalls, 1)
        XCTAssertEqual(settingsCalls, 1)
        XCTAssertEqual(quitCalls, 2)
    }

    func testValidateAndDirectActionsBlockedDuringHotkeyCaptureExceptQuit() throws {
        var summonCalls = 0
        var settingsCalls = 0
        var profileSelections: [UUID] = []
        var focusToggles: [String] = []
        var sceneCalls = 0
        var presenterCalls = 0
        var studioCalls = 0
        var practiceCalls = 0
        var quitCalls = 0
        var capturing = true

        let guarded = MenuBarController(
            onSummon: { summonCalls += 1 },
            onSettings: { settingsCalls += 1 },
            onProfileSelect: { profileSelections.append($0) },
            onToggleSuppressFocusApp: { focusToggles.append($0) },
            onLaunchActiveScene: { sceneCalls += 1 },
            onTogglePresenterMode: { presenterCalls += 1 },
            onOpenStudio: { studioCalls += 1 },
            onOpenPractice: { practiceCalls += 1 },
            onQuit: { quitCalls += 1 }
        )
        defer { guarded.teardown() }
        guarded.hasModalWindowOverride = { false }
        guarded.isCapturingHotkey = { capturing }
        guarded.setFocusApp(figma)
        guarded.setLaunchScene(profileName: "Work", hasPinnedApps: true)
        let workID = UUID()
        let homeID = UUID()
        guarded.setProfiles([
            (id: workID, name: "Work", isActive: true),
            (id: homeID, name: "Home", isActive: false),
        ])

        let nonQuitItems = [
            guarded.summonItem,
            guarded.focusToggleItem,
            guarded.launchSceneItem,
            guarded.presenterModeItem,
            guarded.studioItem,
            guarded.practiceItem,
            guarded.settingsItem,
        ] + guarded.profileMenu.items

        guarded.menu.update()
        guarded.profileMenu.update()

        for item in nonQuitItems {
            let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
            XCTAssertFalse(validator.validateMenuItem(item), "expected \(item.title) disabled during hotkey capture")
            XCTAssertFalse(item.isEnabled)
        }
        let quitValidator = try XCTUnwrap(guarded.quitItem.target as? NSMenuItemValidation)
        XCTAssertTrue(quitValidator.validateMenuItem(guarded.quitItem))
        XCTAssertTrue(guarded.quitItem.isEnabled)

        func trigger(_ item: NSMenuItem) throws {
            let target = try XCTUnwrap(item.target as? NSObject)
            let action = try XCTUnwrap(item.action)
            target.perform(action, with: item)
        }

        for item in [
            guarded.summonItem,
            guarded.focusToggleItem,
            try XCTUnwrap(guarded.profileMenu.items.last),
            guarded.launchSceneItem,
            guarded.presenterModeItem,
            guarded.studioItem,
            guarded.practiceItem,
            guarded.settingsItem,
            guarded.quitItem,
        ] {
            try trigger(item)
        }

        XCTAssertEqual(summonCalls, 0)
        XCTAssertEqual(focusToggles, [])
        XCTAssertEqual(profileSelections, [])
        XCTAssertEqual(sceneCalls, 0)
        XCTAssertEqual(presenterCalls, 0)
        XCTAssertEqual(studioCalls, 0)
        XCTAssertEqual(practiceCalls, 0)
        XCTAssertEqual(settingsCalls, 0)
        XCTAssertEqual(quitCalls, 1, "Quit Halo must remain callable during hotkey capture")

        capturing = false
        guarded.menu.update()
        guarded.profileMenu.update()

        for item in nonQuitItems + [guarded.quitItem] {
            let validator = try XCTUnwrap(item.target as? NSMenuItemValidation)
            XCTAssertTrue(validator.validateMenuItem(item), "expected \(item.title) re-enabled after hotkey capture")
            XCTAssertTrue(item.isEnabled)
        }

        for item in [
            guarded.summonItem,
            guarded.focusToggleItem,
            try XCTUnwrap(guarded.profileMenu.items.last),
            guarded.launchSceneItem,
            guarded.presenterModeItem,
            guarded.studioItem,
            guarded.practiceItem,
            guarded.settingsItem,
            guarded.quitItem,
        ] {
            try trigger(item)
        }

        XCTAssertEqual(summonCalls, 1)
        XCTAssertEqual(focusToggles, [figma.bundleID])
        XCTAssertEqual(profileSelections, [homeID])
        XCTAssertEqual(sceneCalls, 1)
        XCTAssertEqual(presenterCalls, 1)
        XCTAssertEqual(studioCalls, 1)
        XCTAssertEqual(practiceCalls, 1)
        XCTAssertEqual(settingsCalls, 1)
        XCTAssertEqual(quitCalls, 2)
    }
}
