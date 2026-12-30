import XCTest
@testable import HaloCore

final class Wave174BundleIDCaseInsensitivityTests: XCTestCase {
    // MARK: - ProfileAutoSwitcher

    func test_autoSwitcher_matchesCaseVariantTriggerBundleID() {
        let defaultProfile = BindingProfile(name: "Default")
        let codingProfile = BindingProfile(
            name: "Coding",
            triggerBundleIDs: ["com.apple.dt.Xcode", "  Com.Microsoft.VSCode "]
        )
        let profiles = [defaultProfile, codingProfile]
        var switcher = ProfileAutoSwitcher()

        XCTAssertEqual(
            switcher.targetProfile(
                forFrontmostBundleID: "COM.APPLE.DT.XCODE",
                profiles: profiles,
                activeProfileID: defaultProfile.id,
                isEnabled: true
            ),
            codingProfile.id
        )

        XCTAssertEqual(
            switcher.targetProfile(
                forFrontmostBundleID: "  com.microsoft.vscode\n",
                profiles: profiles,
                activeProfileID: defaultProfile.id,
                isEnabled: true
            ),
            codingProfile.id
        )

        // Already active on the matched profile returns nil.
        XCTAssertNil(
            switcher.targetProfile(
                forFrontmostBundleID: "com.apple.dt.xcode",
                profiles: profiles,
                activeProfileID: codingProfile.id,
                isEnabled: true
            )
        )
    }

    func test_autoSwitcher_manualOverrideStaysStickyAcrossCaseVariantsAndClearsOnDifferentApp() {
        let defaultProfile = BindingProfile(name: "Default")
        let codingProfile = BindingProfile(
            name: "Coding",
            triggerBundleIDs: ["com.apple.dt.Xcode"]
        )
        let designProfile = BindingProfile(
            name: "Design",
            triggerBundleIDs: ["com.figma.Desktop"]
        )
        let profiles = [defaultProfile, codingProfile, designProfile]
        var switcher = ProfileAutoSwitcher()

        // Preserve original trimmed casing on manual override.
        switcher.noteManualSwitch(whileFrontmost: "  com.apple.dt.Xcode ")
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // Case-variant frontmost updates keep the override sticky.
        switcher.noteFrontmostApp("COM.APPLE.DT.XCODE")
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        XCTAssertNil(
            switcher.targetProfile(
                forFrontmostBundleID: "com.apple.dt.xcode",
                profiles: profiles,
                activeProfileID: defaultProfile.id,
                isEnabled: true
            )
        )
        XCTAssertEqual(switcher.manualOverrideAppBundleID, "com.apple.dt.Xcode")

        // Switching to a different app via noteFrontmostApp clears the override.
        switcher.noteFrontmostApp("com.apple.Safari")
        XCTAssertNil(switcher.manualOverrideAppBundleID)

        // Returning to Xcode with a different casing now auto-switches again.
        XCTAssertEqual(
            switcher.targetProfile(
                forFrontmostBundleID: "COM.APPLE.DT.XCODE",
                profiles: profiles,
                activeProfileID: defaultProfile.id,
                isEnabled: true
            ),
            codingProfile.id
        )

        // Switching directly to another bound app via targetProfile clears override and matches case-insensitively.
        switcher.noteManualSwitch(whileFrontmost: "com.apple.dt.Xcode")
        XCTAssertEqual(
            switcher.targetProfile(
                forFrontmostBundleID: "COM.FIGMA.DESKTOP",
                profiles: profiles,
                activeProfileID: defaultProfile.id,
                isEnabled: true
            ),
            designProfile.id
        )
        XCTAssertNil(switcher.manualOverrideAppBundleID)
    }

    // MARK: - ConfigDoctor

    @MainActor
    func test_configDoctor_detectsAndCleansCaseVariantDuplicatePinsAndStaleOverflow() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let installedLowercased: Set<String> = [
            "com.apple.safari",
            "com.apple.terminal",
            "com.apple.notes",
        ]
        let isInstalled: (String) -> Bool = { installedLowercased.contains($0.lowercased()) }

        prefs.mutateProfiles { profiles in
            profiles[0].slotCount = 4
            profiles[0].pinnedBundleIDs = [
                "com.apple.Safari",
                "COM.APPLE.SAFARI",
                "com.apple.Terminal",
                nil,
            ]
            profiles[0].overflowPinnedBundleIDs = [
                "com.apple.safari",
                "COM.APPLE.Safari",
                "com.apple.Notes",
            ]
            return true
        }
        let profileID = prefs.profiles[0].id

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: isInstalled)
        XCTAssertEqual(report.findings(in: .missingPinnedApps), [])
        XCTAssertEqual(report.findings(in: .duplicatePins), [
            .duplicatePin(
                profileID: profileID,
                profileName: prefs.profiles[0].name,
                slotIndices: [0, 1],
                bundleID: "com.apple.Safari"
            ),
        ])
        XCTAssertEqual(report.findings(in: .staleOverflowPins), [
            .staleOverflowPin(
                profileID: profileID,
                profileName: prefs.profiles[0].name,
                bundleID: "com.apple.safari"
            ),
        ])
        XCTAssertEqual(report.issueCount, 2)

        let cleanup = ConfigDoctor.applyCleanup(
            report: report,
            to: prefs,
            isAppInstalled: isInstalled
        )
        XCTAssertEqual(cleanup.deduplicatedPins, 1)
        XCTAssertEqual(cleanup.removedOverflowPins, 2)
        XCTAssertEqual(cleanup.totalFixed, 3)

        XCTAssertEqual(
            prefs.profiles[0].pinnedBundleIDs,
            ["com.apple.Safari", nil, "com.apple.Terminal", nil]
        )
        XCTAssertEqual(prefs.profiles[0].overflowPinnedBundleIDs, ["com.apple.Notes"])

        let afterReport = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: isInstalled)
        XCTAssertTrue(afterReport.isHealthy)
        XCTAssertEqual(afterReport.issueCount, 0)

        let repeatCleanup = ConfigDoctor.applyCleanup(
            report: report,
            to: prefs,
            isAppInstalled: isInstalled
        )
        XCTAssertEqual(repeatCleanup.totalFixed, 0)
    }

    @MainActor
    func test_configDoctor_detectsAndCleansCaseVariantConflictingTriggers() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let installedLowercased: Set<String> = [
            "com.apple.dt.xcode",
            "com.apple.terminal",
        ]
        let isInstalled: (String) -> Bool = { installedLowercased.contains($0.lowercased()) }

        let imported = prefs.importProfiles(from: ProfileTransferDocument(profiles: [
            ExportedProfile(name: "Profile B", slotCount: 4, pinnedBundleIDs: [nil, nil, nil, nil]),
        ]))
        let profileAID = prefs.profiles[0].id
        let profileBID = imported[0].id

        prefs.mutateProfiles { profiles in
            profiles[0].name = "Profile A"
            profiles[0].triggerBundleIDs = ["com.apple.dt.Xcode", "com.apple.dt.xcode"]
            profiles[1].triggerBundleIDs = ["COM.APPLE.DT.XCODE", "com.apple.dt.xcode", "com.apple.Terminal"]
            return true
        }

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: isInstalled)
        XCTAssertEqual(report.findings(in: .conflictingTriggers), [
            .conflictingAppTrigger(
                profileID: profileBID,
                profileName: "Profile B",
                ownerProfileName: "Profile A",
                bundleID: "COM.APPLE.DT.XCODE"
            ),
        ])
        XCTAssertEqual(report.issueCount, 1)

        let cleanup = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.conflictingTriggers],
            to: prefs,
            isAppInstalled: isInstalled
        )
        XCTAssertEqual(cleanup.resolvedTriggerConflicts, 2)
        XCTAssertEqual(cleanup.totalFixed, 2)

        XCTAssertEqual(
            prefs.profiles.first { $0.id == profileAID }?.triggerBundleIDs,
            ["com.apple.dt.Xcode", "com.apple.dt.xcode"]
        )
        XCTAssertEqual(
            prefs.profiles.first { $0.id == profileBID }?.triggerBundleIDs,
            ["com.apple.Terminal"]
        )

        let afterReport = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: isInstalled)
        XCTAssertTrue(afterReport.isHealthy)
        XCTAssertEqual(afterReport.issueCount, 0)

        let repeatCleanup = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.conflictingTriggers],
            to: prefs,
            isAppInstalled: isInstalled
        )
        XCTAssertEqual(repeatCleanup.totalFixed, 0)
    }

    @MainActor
    func test_configDoctor_deduplicatesAndCleansCaseVariantMissingActionsAndWhitelist() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let installedLowercased: Set<String> = [
            "com.apple.safari",
            "com.apple.finder",
        ]
        let isInstalled: (String) -> Bool = { installedLowercased.contains($0.lowercased()) }
        let doesPathExist: (String) -> Bool = { $0 == "/exists" }

        let deadAction1 = HaloAction(label: "Dead1", kind: .runShortcut, payload: "Old1")
        let deadAction2 = HaloAction(label: "Dead2", kind: .runShortcut, payload: "Old2")
        let validSafariAction = HaloAction(label: "New Tab", kind: .keyboardShortcut, payload: "cmd+t")
        let goodFinderFolder = HaloAction(label: "Docs", kind: .openFolder, payload: "/exists")
        let brokenFinderFolder = HaloAction(label: "MissingDir", kind: .openFolder, payload: "/missing")
        let goodFinderLink = HaloAction(label: "Site", kind: .openURL, payload: "https://example.com")
        let brokenFinderLink = HaloAction(label: "BadLink", kind: .openURL, payload: "not a url")

        prefs.setActions([deadAction1], forBundleID: "com.missing.App")
        prefs.setActions([deadAction2], forBundleID: "COM.MISSING.APP")
        prefs.setActions([validSafariAction], forBundleID: "com.apple.Safari")
        prefs.setActions([goodFinderFolder, brokenFinderFolder], forBundleID: "com.apple.Finder")
        prefs.setActions([goodFinderLink, brokenFinderLink], forBundleID: "com.apple.finder")

        // Include cross-category case variant ("com.Missing.App" in whitelist vs "COM.MISSING.APP" in actions)
        // plus duplicate case-variant whitelist entries.
        prefs.whitelistedBundleIDs = [
            "com.apple.Safari",
            "com.missing.White",
            "COM.MISSING.WHITE",
            "com.Missing.App",
        ]

        let report = ConfigDoctor.diagnose(
            preferences: prefs,
            isAppInstalled: isInstalled,
            doesPathExist: doesPathExist
        )

        XCTAssertEqual(report.findings(in: .missingActionTargets), [
            .missingActionTarget(bundleID: "COM.MISSING.APP"),
        ])
        XCTAssertEqual(report.findings(in: .missingWhitelistApps), [
            .missingWhitelistApp(bundleID: "com.missing.White"),
            .missingWhitelistApp(bundleID: "com.Missing.App"),
        ])
        XCTAssertEqual(report.findings(in: .brokenActionPayloads), [
            .brokenActionPayload(
                bundleID: "com.apple.Finder",
                actionID: brokenFinderFolder.id,
                actionLabel: brokenFinderFolder.label,
                kind: .openFolder
            ),
            .brokenActionPayload(
                bundleID: "com.apple.finder",
                actionID: brokenFinderLink.id,
                actionLabel: brokenFinderLink.label,
                kind: .openURL
            ),
        ])

        // candidateInstallCheckBundleIDs deduplicates case variants across categories,
        // preserving first-seen trimmed casing.
        let candidates = ConfigDoctor.candidateInstallCheckBundleIDs(
            in: report,
            categories: Set(ConfigDoctorCategory.allCases)
        )
        XCTAssertEqual(candidates, ["COM.MISSING.APP", "com.missing.White"])

        // Simulate ConfigDoctorSheet's exact installStatus cache built only from candidateInstallCheckBundleIDs.
        var installStatus: [String: Bool] = [:]
        for bundleID in candidates {
            installStatus[bundleID] = isInstalled(bundleID)
        }

        let cleanup = ConfigDoctor.applyCleanup(
            report: report,
            to: prefs,
            isAppInstalled: { installStatus[$0] ?? true },
            doesPathExist: doesPathExist
        )
        XCTAssertEqual(cleanup.removedActionTargets, 2)
        XCTAssertEqual(cleanup.removedBrokenActions, 2)
        XCTAssertEqual(cleanup.removedWhitelistEntries, 3)
        XCTAssertEqual(cleanup.totalFixed, 7)

        XCTAssertEqual(prefs.actions(forBundleID: "com.missing.App"), [])
        XCTAssertEqual(prefs.actions(forBundleID: "COM.MISSING.APP"), [])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari"), [validSafariAction])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [goodFinderFolder])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.finder"), [goodFinderLink])
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.apple.Safari"])

        let afterReport = ConfigDoctor.diagnose(
            preferences: prefs,
            isAppInstalled: isInstalled,
            doesPathExist: doesPathExist
        )
        XCTAssertTrue(afterReport.isHealthy)
        XCTAssertEqual(afterReport.issueCount, 0)
    }
}
