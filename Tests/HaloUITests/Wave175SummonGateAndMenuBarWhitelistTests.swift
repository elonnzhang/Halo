import XCTest
@testable import HaloUI

final class Wave175SummonGateAndMenuBarWhitelistTests: XCTestCase {
    // MARK: - LauncherSummonGate.evaluate

    func test_summonGate_suppressesCaseVariantAndWhitespacePaddedWhitelistEntries() {
        let lowercasedWhitelist: Set<String> = ["com.microsoft.vscode", "com.apple.dt.xcode"]
        let mixedAndPaddedWhitelist: Set<String> = ["  Com.Microsoft.VSCode \n", "\tCOM.FIGMA.DESKTOP "]

        // Lowercased fast path matches mixed-case and padded frontmost IDs.
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "com.microsoft.VSCode",
                selfBundleID: "com.halo.launcher",
                whitelist: lowercasedWhitelist
            ),
            .suppressWhitelisted(bundleID: "com.microsoft.VSCode")
        )
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "  COM.APPLE.DT.XCODE\n",
                selfBundleID: "com.halo.launcher",
                whitelist: lowercasedWhitelist
            ),
            .suppressWhitelisted(bundleID: "COM.APPLE.DT.XCODE")
        )

        // Fallback path matches mixed-case and whitespace-padded whitelist entries.
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "com.microsoft.vscode",
                selfBundleID: "com.halo.launcher",
                whitelist: mixedAndPaddedWhitelist
            ),
            .suppressWhitelisted(bundleID: "com.microsoft.vscode")
        )
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "  com.figma.Desktop ",
                selfBundleID: "com.halo.launcher",
                whitelist: mixedAndPaddedWhitelist
            ),
            .suppressWhitelisted(bundleID: "com.figma.Desktop")
        )

        // Unrelated frontmost bundle ID still allows summon.
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "com.apple.Safari",
                selfBundleID: "com.halo.launcher",
                whitelist: mixedAndPaddedWhitelist
            ),
            .allow
        )
    }

    func test_summonGate_preservesPrecedenceForModalCapturePIDAndSelfApp() {
        let whitelist: Set<String> = ["com.microsoft.vscode", "com.halo.launcher"]

        // Modal / capture / menus still take precedence over case-variant whitelist matches.
        for (modal, profileMenu, gridMenu, capture) in [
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
                    selfBundleID: "com.halo.launcher",
                    whitelist: whitelist,
                    isCapturingHotkey: capture,
                    frontmostPID: 100,
                    selfPID: 200
                ),
                .suppressSilently
            )
        }

        // PID self-exclusion takes precedence over whitelist even when frontmost matches whitelist.
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "com.microsoft.VSCode",
                selfBundleID: nil,
                whitelist: whitelist,
                frontmostPID: 4242,
                selfPID: 4242
            ),
            .allow
        )

        // Case-insensitive selfBundleID exclusion takes precedence over whitelist.
        XCTAssertEqual(
            LauncherSummonGate.evaluate(
                hasModalWindow: false,
                isProfileMenuOpen: false,
                isGridContextMenuOpen: false,
                frontmostBundleID: "COM.HALO.LAUNCHER",
                selfBundleID: "com.halo.launcher",
                whitelist: whitelist,
                frontmostPID: 100,
                selfPID: 200
            ),
            .allow
        )
    }

    // MARK: - MenuBarWhitelist.toggling

    func test_menuBarWhitelistToggling_removesCaseVariantMatchesAndRoundTripsCleanly() {
        // Toggling canonical casing removes lowercase existing entry instead of appending a duplicate.
        let removed = MenuBarWhitelist.toggling(
            "com.microsoft.VSCode",
            in: ["com.apple.Terminal", "com.microsoft.vscode"]
        )
        XCTAssertEqual(removed.list, ["com.apple.Terminal"])
        XCTAssertFalse(removed.isSuppressed)

        // Toggling removes all case-variant and whitespace-padded matches in one step.
        let removedAllVariants = MenuBarWhitelist.toggling(
            "  com.microsoft.vscode\n",
            in: ["com.microsoft.VSCode", "com.apple.Terminal", "  COM.MICROSOFT.VSCODE ", "\tcom.microsoft.vscode\n"]
        )
        XCTAssertEqual(removedAllVariants.list, ["com.apple.Terminal"])
        XCTAssertFalse(removedAllVariants.isSuppressed)

        // Round-trip: add with canonical casing, then toggle off with uppercase casing.
        let added = MenuBarWhitelist.toggling("com.microsoft.VSCode", in: ["com.apple.Terminal"])
        XCTAssertEqual(added.list, ["com.apple.Terminal", "com.microsoft.VSCode"])
        XCTAssertTrue(added.isSuppressed)

        let toggledOff = MenuBarWhitelist.toggling("COM.MICROSOFT.VSCODE", in: added.list)
        XCTAssertEqual(toggledOff.list, ["com.apple.Terminal"])
        XCTAssertFalse(toggledOff.isSuppressed)

        // Blank inputs remain no-ops.
        let blank = MenuBarWhitelist.toggling("   \n\t", in: ["com.apple.Terminal"])
        XCTAssertEqual(blank.list, ["com.apple.Terminal"])
        XCTAssertFalse(blank.isSuppressed)
    }
}
