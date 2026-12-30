import Foundation
import XCTest
@testable import HaloCore

final class Wave179ProfileTransferLookupTests: XCTestCase {
    private func freshDefaults() -> UserDefaults { makeIsolatedDefaults() }

    // MARK: - InstalledAppLookup construction & lookup

    func test_installedAppLookup_normalizesCaseWhitespaceAndBlankKeys() {
        let lookup = ProfileTransfer.InstalledAppLookup([
            "  com.microsoft.VSCode \n": true,
            "com.apple.Safari": false,
            "": true,
            "   \t\n ": true,
        ])

        XCTAssertEqual(lookup.count, 2)
        XCTAssertFalse(lookup.isEmpty)

        XCTAssertTrue(lookup.isInstalled("com.microsoft.VSCode"))
        XCTAssertTrue(lookup.isInstalled("com.microsoft.vscode"))
        XCTAssertTrue(lookup.isInstalled("  COM.MICROSOFT.VSCODE\t"))
        XCTAssertFalse(lookup.isInstalled("com.apple.Safari"))
        XCTAssertFalse(lookup.isInstalled("COM.APPLE.SAFARI"))
        XCTAssertFalse(lookup.isInstalled("com.unknown.App"))
        XCTAssertFalse(lookup.isInstalled(""))
        XCTAssertFalse(lookup.isInstalled("   \n "))

        let empty = ProfileTransfer.InstalledAppLookup()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(empty.count, 0)
        XCTAssertFalse(empty.isInstalled("com.microsoft.VSCode"))
    }

    func test_installedAppLookup_resolvesConflictingCaseVariantsDeterministicallyTrueWins() {
        let mapA = ProfileTransfer.InstalledAppLookup([
            "com.apple.Safari": false,
            "COM.APPLE.SAFARI": true,
            "com.apple.Notes": false,
            " COM.APPLE.NOTES ": false,
        ])
        let mapB = ProfileTransfer.InstalledAppLookup([
            "COM.APPLE.SAFARI": false,
            "  com.apple.safari ": true,
            "com.apple.notes": false,
            "COM.APPLE.NOTES": false,
        ])

        XCTAssertEqual(mapA, mapB)
        XCTAssertTrue(mapA.isInstalled("com.apple.Safari"))
        XCTAssertTrue(mapA.isInstalled("com.apple.safari"))
        XCTAssertTrue(mapB.isInstalled("COM.APPLE.SAFARI"))
        XCTAssertFalse(mapA.isInstalled("com.apple.Notes"))
        XCTAssertFalse(mapB.isInstalled("com.apple.notes"))
    }

    // MARK: - ProfileTransfer.makeInstalledLookup

    func test_makeInstalledLookup_deduplicatesCaseVariantsBeforeProbingAndSkipsBlanks() {
        var probed: [String] = []
        let installedLowercased: Set<String> = ["com.microsoft.vscode", "com.apple.safari"]

        let lookup = ProfileTransfer.makeInstalledLookup(
            for: [
                "",
                "  \n\t ",
                "  com.microsoft.VSCode ",
                "com.microsoft.vscode",
                "COM.MICROSOFT.VSCODE",
                "com.missing.Tool",
                "COM.MISSING.TOOL",
                "com.apple.Safari",
                "com.apple.safari",
            ]
        ) { bundleID in
            probed.append(bundleID)
            return installedLowercased.contains(bundleID.lowercased())
        }

        XCTAssertEqual(probed, [
            "com.microsoft.VSCode",
            "com.missing.Tool",
            "com.apple.Safari",
        ])
        XCTAssertEqual(lookup.count, 3)
        XCTAssertTrue(lookup.isInstalled("COM.MICROSOFT.VSCODE"))
        XCTAssertTrue(lookup.isInstalled("com.apple.safari"))
        XCTAssertFalse(lookup.isInstalled("com.missing.tool"))
    }

    func test_makeInstalledLookup_propagatesCancellationAndStopsProbing() {
        var probed: [String] = []

        XCTAssertThrowsError(
            try ProfileTransfer.makeInstalledLookup(
                for: ["com.apple.Safari", "com.apple.Notes", "com.apple.Mail"]
            ) { bundleID in
                probed.append(bundleID)
                if bundleID == "com.apple.Notes" {
                    throw CancellationError()
                }
                return true
            }
        ) { error in
            XCTAssertTrue(error is CancellationError)
        }

        XCTAssertEqual(probed, ["com.apple.Safari", "com.apple.Notes"])
    }

    // MARK: - End-to-end Preview & Confirm Import ("Skip missing apps") Case Parity

    @MainActor
    func test_previewAndSkipMissingImport_agreeCaseInsensitivelyAcrossPinsOverflowTriggersOverridesAndActions() {
        let vscodeAction = HaloAction(label: "Command Palette", kind: .keyboardShortcut, payload: "cmd+shift+p")
        let safariAction = HaloAction(label: "New Tab", kind: .keyboardShortcut, payload: "cmd+t")
        let missingAction = HaloAction(label: "Ghost Action", kind: .keyboardShortcut, payload: "cmd+g")
        let blue = IdentityColor(lightness: 0.62, chroma: 0.18, hue: 220)
        let green = IdentityColor(lightness: 0.64, chroma: 0.16, hue: 140)
        let red = IdentityColor(lightness: 0.60, chroma: 0.18, hue: 20)

        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Primary",
                slotCount: 4,
                pinnedBundleIDs: ["com.microsoft.VSCode", "com.missing.App", nil, nil],
                overflowPins: ["com.apple.Safari", "com.missing.Overflow"],
                identityOverrides: [
                    "COM.APPLE.SAFARI": blue,
                    "com.missing.App": red,
                ],
                triggerBundleIDs: ["com.apple.dt.Xcode", "com.missing.Trigger"],
                customActions: [
                    "COM.MICROSOFT.VSCODE": [vscodeAction],
                    "COM.MISSING.APP": [missingAction],
                ]
            ),
            ExportedProfile(
                name: "Secondary",
                slotCount: 4,
                pinnedBundleIDs: ["COM.MICROSOFT.VSCODE", "COM.MISSING.APP", nil, nil],
                overflowPins: ["COM.APPLE.SAFARI"],
                identityOverrides: [
                    "com.microsoft.vscode": green,
                ],
                triggerBundleIDs: ["COM.APPLE.DT.XCODE", "com.figma.Desktop"],
                customActions: [
                    "com.apple.safari": [safariAction],
                ]
            ),
        ])

        let installedLowercased: Set<String> = [
            "com.microsoft.vscode",
            "com.apple.safari",
            "com.apple.dt.xcode",
            "com.figma.desktop",
        ]
        var probedBundleIDs: [String] = []
        let referenced = ProfileTransfer.referencedBundleIDs(in: doc)
        let lookup = ProfileTransfer.makeInstalledLookup(for: referenced) { bundleID in
            probedBundleIDs.append(bundleID)
            return installedLowercased.contains(bundleID.lowercased())
        }

        // Each distinct case-insensitive bundle ID is probed exactly once.
        XCTAssertEqual(probedBundleIDs.count, Set(probedBundleIDs.map { $0.lowercased() }).count)
        XCTAssertEqual(probedBundleIDs, referenced)

        let preview = ProfileTransfer.preview(
            doc,
            existingProfileNames: ["Default"],
            isAppInstalled: { lookup.isInstalled($0) }
        )

        // Profile 0 preview: installed vs missing.
        XCTAssertEqual(
            preview.profiles[0].installedBundleIDs,
            ["com.microsoft.VSCode", "com.apple.Safari", "com.apple.dt.Xcode"]
        )
        XCTAssertEqual(
            preview.profiles[0].missingBundleIDs,
            ["com.missing.App", "com.missing.Overflow", "com.missing.Trigger"]
        )
        XCTAssertEqual(
            preview.profiles[0].actionBreakdown(skipMissingApps: true),
            ActionImportBreakdown(willAddCount: 1, skippedExistingCount: 0)
        )
        XCTAssertEqual(
            preview.profiles[0].triggerBreakdown(skipMissingApps: true).willAddBundleIDs,
            ["com.apple.dt.Xcode"]
        )

        // Profile 1 preview: case-variant pins/overflow/actions still resolve as installed!
        XCTAssertEqual(
            preview.profiles[1].installedBundleIDs,
            ["COM.MICROSOFT.VSCODE", "COM.APPLE.SAFARI", "COM.APPLE.DT.XCODE", "com.figma.Desktop"]
        )
        XCTAssertEqual(preview.profiles[1].missingBundleIDs, ["COM.MISSING.APP"])
        XCTAssertEqual(
            preview.profiles[1].actionBreakdown(skipMissingApps: true),
            ActionImportBreakdown(willAddCount: 1, skippedExistingCount: 0)
        )
        XCTAssertEqual(
            preview.profiles[1].triggerBreakdown(skipMissingApps: true),
            TriggerImportBreakdown(
                willAddBundleIDs: ["com.figma.Desktop"],
                skippedConflictingBundleIDs: ["COM.APPLE.DT.XCODE"]
            )
        )

        // Document-level action breakdown skipping missing apps counts both VSCode & Safari actions.
        XCTAssertEqual(
            preview.actionBreakdown(skipMissingApps: true),
            ActionImportBreakdown(willAddCount: 2, skippedExistingCount: 0)
        )

        // Confirm Import with skipMissingApps using the exact same lookup agrees 100% with preview.
        let prefs = AppPreferences(defaults: freshDefaults())
        let imported = prefs.importProfiles(
            from: preview.document,
            skipMissingApps: { lookup.isInstalled($0) }
        )

        XCTAssertEqual(imported.count, 2)
        XCTAssertEqual(imported[0].pinnedBundleIDs, ["com.microsoft.VSCode", nil, nil, nil])
        XCTAssertEqual(imported[0].overflowPinnedBundleIDs, ["com.apple.Safari"])
        XCTAssertEqual(imported[0].triggerBundleIDs, ["com.apple.dt.Xcode"])
        XCTAssertEqual(imported[0].identityOverrides, ["COM.APPLE.SAFARI": blue])

        XCTAssertEqual(imported[1].pinnedBundleIDs, ["COM.MICROSOFT.VSCODE", nil, nil, nil])
        XCTAssertEqual(imported[1].overflowPinnedBundleIDs, ["COM.APPLE.SAFARI"])
        XCTAssertEqual(imported[1].triggerBundleIDs, ["com.figma.Desktop"])
        XCTAssertEqual(imported[1].identityOverrides, ["com.microsoft.vscode": green])

        XCTAssertEqual(prefs.actions(forBundleID: "com.microsoft.VSCode"), [vscodeAction])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari"), [safariAction])
        XCTAssertTrue(prefs.actions(forBundleID: "com.missing.App").isEmpty)
    }
}
