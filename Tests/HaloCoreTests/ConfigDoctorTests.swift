import Combine
import XCTest
@testable import HaloCore

final class ConfigDoctorTests: XCTestCase {
    // MARK: - Pure diagnosis tests

    func test_diagnose_healthyConfig_returnsEmptyReport() {
        let installed: Set<String> = [
            "com.apple.Safari",
            "com.apple.Terminal",
            "com.apple.Notes",
            "com.apple.dt.Xcode",
        ]
        let profile = BindingProfile(
            name: "Work",
            pinnedBundleIDs: ["com.apple.Safari", nil, "com.apple.Terminal", nil],
            overflowPinnedBundleIDs: ["com.apple.Notes"],
            slotCount: 4
        )
        let actions: [String: [HaloAction]] = [
            "com.apple.Safari": [HaloAction(label: "New Tab", kind: .keyboardShortcut, payload: "cmd+t")],
        ]
        let whitelist = ["com.apple.dt.Xcode"]

        let report = ConfigDoctor.diagnose(
            profiles: [profile],
            actions: actions,
            whitelist: whitelist,
            isAppInstalled: { installed.contains($0) }
        )

        XCTAssertTrue(report.isHealthy)
        XCTAssertEqual(report.issueCount, 0)
        XCTAssertTrue(report.nonEmptyCategories.isEmpty)
    }

    func test_diagnose_detectsAllFiveCategories() {
        let installed: Set<String> = [
            "com.apple.Safari",
            "com.apple.Notes",
            "com.apple.Terminal",
        ]
        let p1 = BindingProfile(
            name: "Main",
            pinnedBundleIDs: [
                "com.apple.Safari",
                "com.missing.Pin",
                "com.apple.Safari",
                nil,
            ],
            overflowPinnedBundleIDs: [
                "com.missing.Overflow",
                "com.apple.Safari", // stale because already pinned in active wheel
                "com.apple.Notes",  // valid overflow
            ],
            slotCount: 4
        )
        let actions: [String: [HaloAction]] = [
            "com.apple.Safari": [HaloAction(label: "OK", kind: .runShortcut, payload: "Test")],
            "com.missing.Action": [HaloAction(label: "Gone", kind: .runShortcut, payload: "Old")],
        ]
        let whitelist = ["com.apple.Terminal", "com.missing.Whitelist"]

        let report = ConfigDoctor.diagnose(
            profiles: [p1],
            actions: actions,
            whitelist: whitelist,
            isAppInstalled: { installed.contains($0) }
        )

        XCTAssertFalse(report.isHealthy)
        XCTAssertEqual(report.findings(in: .missingPinnedApps), [
            .missingPinnedApp(profileID: p1.id, profileName: "Main", slotIndex: 1, bundleID: "com.missing.Pin"),
        ])
        XCTAssertEqual(report.findings(in: .duplicatePins), [
            .duplicatePin(profileID: p1.id, profileName: "Main", slotIndices: [0, 2], bundleID: "com.apple.Safari"),
        ])
        XCTAssertEqual(report.findings(in: .staleOverflowPins), [
            .staleOverflowPin(profileID: p1.id, profileName: "Main", bundleID: "com.missing.Overflow"),
            .staleOverflowPin(profileID: p1.id, profileName: "Main", bundleID: "com.apple.Safari"),
        ])
        XCTAssertEqual(report.findings(in: .missingActionTargets), [
            .missingActionTarget(bundleID: "com.missing.Action"),
        ])
        XCTAssertEqual(report.findings(in: .missingWhitelistApps), [
            .missingWhitelistApp(bundleID: "com.missing.Whitelist"),
        ])
        XCTAssertEqual(report.issueCount, 6)
    }

    // MARK: - Cleanup & idempotency on isolated AppPreferences

    @MainActor
    func test_applyCleanup_removesBrokenEntries_preservesValidData_andIsIdempotent() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)

        let installed: Set<String> = [
            "com.apple.Safari",
            "com.apple.Terminal",
            "com.apple.Notes",
            "com.apple.dt.Xcode",
        ]
        let overrideColor = IdentityColor(lightness: 0.6, chroma: 0.15, hue: 120)

        // Seed Default profile with: valid pin, missing pin, duplicate pin,
        // stale overflow (both missing & already-pinned), valid overflow, and identity override.
        prefs.slotCount = 6
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        prefs.setPinnedBundleID("com.missing.App", at: 1)
        prefs.setPinnedBundleID("com.apple.Terminal", at: 4)
        prefs.setPinnedBundleID("com.apple.Notes", at: 5)
        // Shrink to 5 so Notes spills into valid overflow, then inject a corrupt duplicate pin
        // directly (simulating a legacy/hand-edited plist) since `setPinnedBundleID` and
        // `resizing(slotCount:)` self-heal visible duplicates.
        prefs.slotCount = 5
        prefs.mutateProfiles { profiles in
            profiles[0].pinnedBundleIDs[3] = "com.apple.Safari"
            return true
        }
        prefs.setIdentityOverride(overrideColor, for: "com.apple.Safari")

        // Second profile with stale overflow (missing + already-pinned) + missing pin,
        // seeded directly as legacy stored state since `.haloprofile` import now strips
        // already-pinned overflow entries upfront.
        let secondary = BindingProfile(
            name: "Secondary",
            pinnedBundleIDs: ["com.apple.Safari", "com.missing.Second", nil, nil],
            overflowPinnedBundleIDs: ["com.missing.Overflow", "com.apple.Safari", "com.apple.Notes"],
            slotCount: 4
        )
        prefs.appendProfiles([secondary], switchingToFirst: false)
        let secondaryID = secondary.id

        // Orphaned + valid actions.
        let validAction = HaloAction(label: "Run", kind: .runShortcut, payload: "Good")
        let deadAction = HaloAction(label: "Dead", kind: .runShortcut, payload: "Bad")
        prefs.setActions([validAction], forBundleID: "com.apple.Safari")
        prefs.setActions([deadAction], forBundleID: "com.missing.ActionApp")

        // Whitelist with valid + missing.
        prefs.whitelistedBundleIDs = ["com.apple.dt.Xcode", "com.missing.WhiteApp", "com.apple.Terminal"]

        let reportBefore = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertFalse(reportBefore.isHealthy)
        XCTAssertEqual(reportBefore.findings(in: .missingPinnedApps).count, 2)
        XCTAssertEqual(reportBefore.findings(in: .duplicatePins).count, 1)
        XCTAssertEqual(reportBefore.findings(in: .staleOverflowPins).count, 2)
        XCTAssertEqual(reportBefore.findings(in: .missingActionTargets).count, 1)
        XCTAssertEqual(reportBefore.findings(in: .missingWhitelistApps).count, 1)

        // First cleanup fixes everything.
        let firstCleanup = ConfigDoctor.applyCleanup(report: reportBefore, to: prefs)
        XCTAssertEqual(firstCleanup.clearedMissingPins, 2)
        XCTAssertEqual(firstCleanup.deduplicatedPins, 1)
        XCTAssertEqual(firstCleanup.removedOverflowPins, 2)
        XCTAssertEqual(firstCleanup.removedActionTargets, 1)
        XCTAssertEqual(firstCleanup.removedWhitelistEntries, 1)
        XCTAssertEqual(firstCleanup.totalFixed, 7)

        // Verify valid data remained intact.
        let defaultProfile = prefs.profiles.first { $0.name == "Default" }!
        XCTAssertEqual(defaultProfile.pinnedBundleIDs, ["com.apple.Safari", nil, nil, nil, "com.apple.Terminal"])
        XCTAssertEqual(defaultProfile.overflowPinnedBundleIDs, ["com.apple.Notes"])
        XCTAssertEqual(defaultProfile.identityOverrides["com.apple.Safari"], overrideColor)

        let secondaryProfile = prefs.profiles.first { $0.id == secondaryID }!
        XCTAssertEqual(secondaryProfile.pinnedBundleIDs, ["com.apple.Safari", nil, nil, nil])
        XCTAssertEqual(secondaryProfile.overflowPinnedBundleIDs, ["com.apple.Notes"])

        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari"), [validAction])
        XCTAssertEqual(prefs.actions(forBundleID: "com.missing.ActionApp"), [])
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.apple.dt.Xcode", "com.apple.Terminal"])

        // Re-diagnosing now reports healthy.
        let reportAfter = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertTrue(reportAfter.isHealthy)

        // Applying cleanup again (either with stale report or fresh report) is a safe no-op.
        let repeatWithOldReport = ConfigDoctor.applyCleanup(report: reportBefore, to: prefs)
        XCTAssertEqual(repeatWithOldReport.totalFixed, 0)
        let repeatWithFreshReport = ConfigDoctor.applyCleanup(report: reportAfter, to: prefs)
        XCTAssertEqual(repeatWithFreshReport.totalFixed, 0)
    }

    @MainActor
    func test_applyCleanup_scopedToSingleCategory_leavesOtherCategoriesUntouched() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let installed: Set<String> = ["com.apple.Safari"]

        prefs.setPinnedBundleID("com.missing.Pin", at: 0)
        prefs.whitelistedBundleIDs = ["com.apple.Safari", "com.missing.White"]

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertEqual(report.issueCount, 2)

        let result = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.missingWhitelistApps],
            to: prefs
        )
        XCTAssertEqual(result.removedWhitelistEntries, 1)
        XCTAssertEqual(result.clearedMissingPins, 0)

        // Whitelist cleaned; missing pin intentionally left untouched.
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.apple.Safari"])
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.missing.Pin")
    }

    // MARK: - Action Arc 2.0 broken payloads

    func test_diagnose_flagsMissingOpenFolderPath_onInstalledApp() {
        let healthyFolder = HaloAction(label: "Docs", kind: .openFolder, payload: "~/Documents")
        let missingFolder = HaloAction(label: "Gone", kind: .openFolder, payload: "~/Nowhere")
        let emptyFolder = HaloAction(label: "Empty", kind: .openFolder, payload: "   ")
        let shortcut = HaloAction(label: "Run", kind: .runShortcut, payload: "")
        let existing = (("~/Documents") as NSString).expandingTildeInPath
        var checkedPaths: [String] = []

        let report = ConfigDoctor.diagnose(
            profiles: [],
            actions: ["com.apple.Finder": [healthyFolder, missingFolder, emptyFolder, shortcut]],
            whitelist: [],
            isAppInstalled: { _ in true },
            doesPathExist: { path in
                checkedPaths.append(path)
                return path == existing
            }
        )

        XCTAssertEqual(report.findings(in: .brokenActionPayloads), [
            .brokenActionPayload(bundleID: "com.apple.Finder", actionID: missingFolder.id, actionLabel: "Gone", kind: .openFolder),
            .brokenActionPayload(bundleID: "com.apple.Finder", actionID: emptyFolder.id, actionLabel: "Empty", kind: .openFolder),
        ])
        XCTAssertEqual(report.issueCount, 2)
        XCTAssertFalse(checkedPaths.contains { $0.hasPrefix("~") })
    }

    func test_diagnose_flagsRelativeTildeUserAndNulOpenFolderPayloadsAsBroken() {
        let relativeDot = HaloAction(label: "Dot", kind: .openFolder, payload: ".")
        let relativeName = HaloAction(label: "Relative", kind: .openFolder, payload: "Documents")
        let otherUser = HaloAction(label: "RootHome", kind: .openFolder, payload: "~root")
        let otherUserSub = HaloAction(label: "RootLib", kind: .openFolder, payload: "~root/Library")
        let nulEmbedded = HaloAction(label: "Nul", kind: .openFolder, payload: "/Applications\0evil")
        let validHome = HaloAction(label: "Home", kind: .openFolder, payload: "~")
        let validApps = HaloAction(label: "Apps", kind: .openFolder, payload: "/Applications")

        var checkedPaths: [String] = []
        let report = ConfigDoctor.diagnose(
            profiles: [],
            actions: [
                "com.apple.Finder": [
                    relativeDot,
                    relativeName,
                    otherUser,
                    otherUserSub,
                    nulEmbedded,
                    validHome,
                    validApps,
                ]
            ],
            whitelist: [],
            isAppInstalled: { _ in true },
            doesPathExist: { path in
                checkedPaths.append(path)
                return true
            }
        )

        XCTAssertEqual(report.findings(in: .brokenActionPayloads), [
            .brokenActionPayload(bundleID: "com.apple.Finder", actionID: relativeDot.id, actionLabel: "Dot", kind: .openFolder),
            .brokenActionPayload(bundleID: "com.apple.Finder", actionID: relativeName.id, actionLabel: "Relative", kind: .openFolder),
            .brokenActionPayload(bundleID: "com.apple.Finder", actionID: otherUser.id, actionLabel: "RootHome", kind: .openFolder),
            .brokenActionPayload(bundleID: "com.apple.Finder", actionID: otherUserSub.id, actionLabel: "RootLib", kind: .openFolder),
            .brokenActionPayload(bundleID: "com.apple.Finder", actionID: nulEmbedded.id, actionLabel: "Nul", kind: .openFolder),
        ])
        XCTAssertEqual(checkedPaths.count, 2, "Invalid folder payloads must fail before hitting doesPathExist")
    }

    func test_diagnose_flagsInvalidOpenURL_andSkipsUninstalledApps() {
        let goodLink = HaloAction(label: "Site", kind: .openURL, payload: "https://example.com")
        let deepLink = HaloAction(label: "Vault", kind: .openURL, payload: "obsidian://open?vault=x")
        let bareHost = HaloAction(label: "Bare", kind: .openURL, payload: "example.com")
        let schemeOnly = HaloAction(label: "Scheme", kind: .openURL, payload: "https://")
        let orphanLink = HaloAction(label: "Orphan", kind: .openURL, payload: "nope")

        let report = ConfigDoctor.diagnose(
            profiles: [],
            actions: [
                "com.apple.Safari": [goodLink, deepLink, bareHost, schemeOnly],
                "com.missing.App": [orphanLink],
            ],
            whitelist: [],
            isAppInstalled: { $0 == "com.apple.Safari" },
            doesPathExist: { _ in false }
        )

        XCTAssertEqual(report.findings(in: .brokenActionPayloads), [
            .brokenActionPayload(bundleID: "com.apple.Safari", actionID: bareHost.id, actionLabel: "Bare", kind: .openURL),
            .brokenActionPayload(bundleID: "com.apple.Safari", actionID: schemeOnly.id, actionLabel: "Scheme", kind: .openURL),
        ])
        XCTAssertEqual(report.findings(in: .missingActionTargets), [.missingActionTarget(bundleID: "com.missing.App")])
        XCTAssertEqual(report.issueCount, 3)
    }

    func test_diagnose_defaultPathPredicate_keepsExistingCallersUnchanged() {
        let folder = HaloAction(label: "Somewhere", kind: .openFolder, payload: "/definitely/not/here")
        let report = ConfigDoctor.diagnose(
            profiles: [],
            actions: ["com.apple.Finder": [folder]],
            whitelist: [],
            isAppInstalled: { _ in true }
        )
        XCTAssertTrue(report.isHealthy)
    }

    @MainActor
    func test_applyCleanup_brokenActions_removesOnlyBrokenChips_andIsIdempotent() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let shortcut = HaloAction(label: "New", kind: .keyboardShortcut, payload: "cmd+n")
        let goodFolder = HaloAction(label: "Docs", kind: .openFolder, payload: "/exists")
        let badFolder = HaloAction(label: "Old", kind: .openFolder, payload: "/gone")
        let badLink = HaloAction(label: "Bad", kind: .openURL, payload: "not a link")
        let goodLink = HaloAction(label: "Site", kind: .openURL, payload: "https://example.com")
        prefs.setActions([shortcut, badFolder, goodFolder, badLink], forBundleID: "com.apple.Finder")
        prefs.setActions([goodLink], forBundleID: "com.apple.Safari")
        prefs.setPinnedBundleID("com.missing.Pin", at: 0)

        let doesPathExist: (String) -> Bool = { $0 == "/exists" }
        let report = ConfigDoctor.diagnose(
            preferences: prefs,
            isAppInstalled: { $0 != "com.missing.Pin" },
            doesPathExist: doesPathExist
        )
        XCTAssertEqual(report.findings(in: .brokenActionPayloads).count, 2)
        XCTAssertEqual(report.findings(in: .missingPinnedApps).count, 1)

        let result = ConfigDoctor.applyCleanup(report: report, categories: [.brokenActionPayloads], to: prefs)
        XCTAssertEqual(result.removedBrokenActions, 2)
        XCTAssertEqual(result.removedActionTargets, 0)
        XCTAssertEqual(result.clearedMissingPins, 0)
        XCTAssertEqual(result.totalFixed, 2)

        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [shortcut, goodFolder])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari"), [goodLink])
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.missing.Pin")

        let after = ConfigDoctor.diagnose(
            preferences: prefs,
            isAppInstalled: { $0 != "com.missing.Pin" },
            doesPathExist: doesPathExist
        )
        XCTAssertTrue(after.findings(in: .brokenActionPayloads).isEmpty)
        XCTAssertEqual(ConfigDoctor.applyCleanup(report: report, categories: [.brokenActionPayloads], to: prefs).totalFixed, 0)
    }

    func test_cleanupResult_legacyInit_defaultsBrokenActionsToZero() {
        let result = ConfigDoctorCleanupResult(
            clearedMissingPins: 1,
            deduplicatedPins: 0,
            removedOverflowPins: 0,
            removedActionTargets: 0,
            removedWhitelistEntries: 2
        )
        XCTAssertEqual(result.removedBrokenActions, 0)
        XCTAssertEqual(result.removedTriggers, 0)
        XCTAssertEqual(result.resolvedTriggerConflicts, 0)
        XCTAssertEqual(result.totalFixed, 3)
    }

    // MARK: - Uninstalled auto-switch trigger apps (Config Doctor 2.1)

    func test_diagnose_detectsMissingTriggers_dedupesPerProfile_andIgnoresInstalled() {
        let installed: Set<String> = [
            "com.apple.Safari",
            "com.apple.dt.Xcode",
            "com.apple.Terminal",
            "com.apple.Notes",
            "com.apple.Preview",
        ]
        let coding = BindingProfile(
            name: "Coding",
            pinnedBundleIDs: ["com.apple.dt.Xcode", nil, nil, nil],
            slotCount: 4,
            triggerBundleIDs: [
                "com.apple.dt.Xcode",
                "com.missing.IDE",
                "com.missing.IDE", // duplicate within same profile should only emit once
                "com.apple.Terminal",
                "com.missing.GitClient",
            ]
        )
        let writing = BindingProfile(
            name: "Writing",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            slotCount: 4,
            triggerBundleIDs: [
                "com.apple.Safari",
                "com.missing.Writer",
            ]
        )
        let clean = BindingProfile(
            name: "Clean",
            pinnedBundleIDs: [nil, nil, nil, nil],
            slotCount: 4,
            triggerBundleIDs: ["com.apple.Notes", "com.apple.Preview"]
        )

        let report = ConfigDoctor.diagnose(
            profiles: [coding, writing, clean],
            actions: [:],
            whitelist: [],
            isAppInstalled: { installed.contains($0) }
        )

        let expected: [ConfigDoctorFinding] = [
            .missingTrigger(profileID: coding.id, profileName: "Coding", bundleID: "com.missing.IDE"),
            .missingTrigger(profileID: coding.id, profileName: "Coding", bundleID: "com.missing.GitClient"),
            .missingTrigger(profileID: writing.id, profileName: "Writing", bundleID: "com.missing.Writer"),
        ]
        XCTAssertFalse(report.isHealthy)
        XCTAssertEqual(report.findings(in: .missingTriggers), expected)
        XCTAssertEqual(report.nonEmptyCategories, [.missingTriggers])
        XCTAssertEqual(report.issueCount, 3)

        // Verify Finding metadata wiring
        let first = expected[0]
        XCTAssertEqual(first.category, .missingTriggers)
        XCTAssertEqual(first.bundleID, "com.missing.IDE")
        XCTAssertEqual(first.id, "missingTrigger:\(coding.id.uuidString):com.missing.IDE")
    }

    func test_diagnose_installedTriggersOnly_returnsHealthy() {
        let installed: Set<String> = ["com.apple.dt.Xcode", "com.apple.Terminal"]
        let profile = BindingProfile(
            name: "Dev",
            pinnedBundleIDs: ["com.apple.dt.Xcode", nil, nil, nil],
            slotCount: 4,
            triggerBundleIDs: ["com.apple.dt.Xcode", "com.apple.Terminal"]
        )

        let report = ConfigDoctor.diagnose(
            profiles: [profile],
            actions: [:],
            whitelist: [],
            isAppInstalled: { installed.contains($0) }
        )

        XCTAssertTrue(report.isHealthy)
        XCTAssertTrue(report.findings(in: .missingTriggers).isEmpty)
    }

    @MainActor
    func test_applyCleanup_missingTriggers_removesOnlyUninstalled_preservesOtherData_andPersists() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let installed: Set<String> = [
            "com.apple.Safari",
            "com.apple.dt.Xcode",
            "com.apple.Terminal",
        ]

        // Default profile: valid pin + missing pin + valid & missing triggers
        let defaultID = prefs.activeProfileID
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)
        prefs.setPinnedBundleID("com.missing.Pin", at: 1)
        prefs.setTriggerApps(["com.apple.dt.Xcode", "com.missing.TriggerA"], for: defaultID)

        // Second profile via import with valid & missing triggers + valid pin
        let importedDoc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Coding",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Terminal", nil, nil, nil],
                triggerBundleIDs: ["com.missing.TriggerB", "com.apple.Terminal", "com.missing.TriggerC"]
            ),
        ])
        let imported = prefs.importProfiles(from: importedDoc)
        let codingID = imported[0].id

        // Valid action should stay untouched
        let action = HaloAction(label: "Build", kind: .keyboardShortcut, payload: "cmd+b")
        prefs.setActions([action], forBundleID: "com.apple.dt.Xcode")

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertEqual(report.findings(in: .missingTriggers).count, 3)
        XCTAssertEqual(report.findings(in: .missingPinnedApps).count, 1)

        // Cleanup ONLY .missingTriggers
        let result = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.missingTriggers],
            to: prefs
        )
        XCTAssertEqual(result.removedTriggers, 3)
        XCTAssertEqual(result.clearedMissingPins, 0)
        XCTAssertEqual(result.totalFixed, 3)

        // Installed triggers preserved; missing triggers removed
        XCTAssertEqual(prefs.triggerBundleIDs(for: defaultID), ["com.apple.dt.Xcode"])
        XCTAssertEqual(prefs.triggerBundleIDs(for: codingID), ["com.apple.Terminal"])

        // Pins & actions untouched
        XCTAssertEqual(prefs.profiles.first { $0.id == defaultID }?.pinnedBundleIDs.prefix(2), ["com.apple.Safari", "com.missing.Pin"])
        XCTAssertEqual(prefs.profiles.first { $0.id == codingID }?.pinnedBundleIDs, ["com.apple.Terminal", nil, nil, nil])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.dt.Xcode"), [action])

        // Second diagnose pass has no missing triggers
        let reportAfter = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertTrue(reportAfter.findings(in: .missingTriggers).isEmpty)
        XCTAssertEqual(reportAfter.findings(in: .missingPinnedApps).count, 1)

        // Idempotent when re-applied
        let secondCleanup = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.missingTriggers],
            to: prefs
        )
        XCTAssertEqual(secondCleanup.removedTriggers, 0)
        XCTAssertEqual(secondCleanup.totalFixed, 0)

        // Persisted cleanly to UserDefaults
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.triggerBundleIDs(for: defaultID), ["com.apple.dt.Xcode"])
        XCTAssertEqual(reloaded.triggerBundleIDs(for: codingID), ["com.apple.Terminal"])
    }

    @MainActor
    func test_applyCleanup_withoutMissingTriggersCategory_leavesTriggersUntouched() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let installed: Set<String> = ["com.apple.Safari", "com.apple.dt.Xcode"]

        let defaultID = prefs.activeProfileID
        prefs.setPinnedBundleID("com.missing.Pin", at: 0)
        prefs.setTriggerApps(["com.apple.dt.Xcode", "com.missing.Trigger"], for: defaultID)
        prefs.whitelistedBundleIDs = ["com.apple.Safari", "com.missing.White"]

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertEqual(report.findings(in: .missingTriggers).count, 1)
        XCTAssertEqual(report.findings(in: .missingPinnedApps).count, 1)
        XCTAssertEqual(report.findings(in: .missingWhitelistApps).count, 1)

        let result = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.missingPinnedApps, .missingWhitelistApps],
            to: prefs
        )
        XCTAssertEqual(result.clearedMissingPins, 1)
        XCTAssertEqual(result.removedWhitelistEntries, 1)
        XCTAssertEqual(result.removedTriggers, 0)
        XCTAssertEqual(result.totalFixed, 2)

        // Triggers remain completely untouched
        XCTAssertEqual(prefs.triggerBundleIDs(for: defaultID), ["com.apple.dt.Xcode", "com.missing.Trigger"])
        // Other selected categories were cleaned
        XCTAssertNil(prefs.pinnedBundleIDs[0])
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.apple.Safari"])
    }

    // MARK: - Conflicting auto-switch rules across profiles (Config Doctor 2.2)

    func test_diagnose_detectsConflictingAppTriggers_firstProfileWins_andSkipsUninstalled() {
        let installed: Set<String> = [
            "com.apple.dt.Xcode",
            "com.apple.Terminal",
            "com.apple.Safari",
        ]
        let primary = BindingProfile(
            name: "Coding",
            pinnedBundleIDs: [nil, nil, nil, nil],
            slotCount: 4,
            triggerBundleIDs: [
                "com.apple.dt.Xcode",
                "com.apple.dt.Xcode",   // duplicate within owner must not self-conflict
                "com.missing.SharedIDE", // uninstalled: reported only under .missingTriggers
            ]
        )
        let secondary = BindingProfile(
            name: "Review",
            pinnedBundleIDs: [nil, nil, nil, nil],
            slotCount: 4,
            triggerBundleIDs: [
                "com.apple.dt.Xcode",
                "com.apple.dt.Xcode",   // duplicate in shadowed profile emits one finding
                "com.apple.Terminal",   // first owner of Terminal
                "com.missing.SharedIDE", // uninstalled: never double-counted as conflict
            ]
        )
        let tertiary = BindingProfile(
            name: "Scratch",
            pinnedBundleIDs: [nil, nil, nil, nil],
            slotCount: 4,
            triggerBundleIDs: [
                "com.apple.dt.Xcode",
                "com.apple.Terminal",
                "com.apple.Safari",
            ]
        )

        let report = ConfigDoctor.diagnose(
            profiles: [primary, secondary, tertiary],
            actions: [:],
            whitelist: [],
            isAppInstalled: { installed.contains($0) }
        )

        let expectedConflicts: [ConfigDoctorFinding] = [
            .conflictingAppTrigger(
                profileID: secondary.id,
                profileName: "Review",
                ownerProfileName: "Coding",
                bundleID: "com.apple.dt.Xcode"
            ),
            .conflictingAppTrigger(
                profileID: tertiary.id,
                profileName: "Scratch",
                ownerProfileName: "Coding",
                bundleID: "com.apple.dt.Xcode"
            ),
            .conflictingAppTrigger(
                profileID: tertiary.id,
                profileName: "Scratch",
                ownerProfileName: "Review",
                bundleID: "com.apple.Terminal"
            ),
        ]
        XCTAssertEqual(report.findings(in: .conflictingTriggers), expectedConflicts)

        // Uninstalled shared trigger appears only as .missingTrigger, never as a conflict.
        XCTAssertEqual(report.findings(in: .missingTriggers), [
            .missingTrigger(profileID: primary.id, profileName: "Coding", bundleID: "com.missing.SharedIDE"),
            .missingTrigger(profileID: secondary.id, profileName: "Review", bundleID: "com.missing.SharedIDE"),
        ])
        XCTAssertEqual(report.issueCount, 5)

        let first = expectedConflicts[0]
        XCTAssertEqual(first.category, .conflictingTriggers)
        XCTAssertEqual(first.bundleID, "com.apple.dt.Xcode")
        XCTAssertEqual(first.id, "conflictingAppTrigger:\(secondary.id.uuidString):com.apple.dt.Xcode")
    }

    func test_diagnose_detectsConflictingDisplayTriggers_andIgnoresAny() {
        let pAny1 = BindingProfile(name: "Default", pinnedBundleIDs: [nil, nil, nil, nil], slotCount: 4, displayTrigger: .any)
        let pAny2 = BindingProfile(name: "General", pinnedBundleIDs: [nil, nil, nil, nil], slotCount: 4, displayTrigger: .any)
        let pLaptop1 = BindingProfile(name: "Travel", pinnedBundleIDs: [nil, nil, nil, nil], slotCount: 4, displayTrigger: .builtInOnly)
        let pDesk1 = BindingProfile(name: "Studio", pinnedBundleIDs: [nil, nil, nil, nil], slotCount: 4, displayTrigger: .externalDisplay)
        let pLaptop2 = BindingProfile(name: "Cafe", pinnedBundleIDs: [nil, nil, nil, nil], slotCount: 4, displayTrigger: .builtInOnly)
        let pDesk2 = BindingProfile(name: "Office", pinnedBundleIDs: [nil, nil, nil, nil], slotCount: 4, displayTrigger: .externalDisplay)
        let pLaptop3 = BindingProfile(name: "Flight", pinnedBundleIDs: [nil, nil, nil, nil], slotCount: 4, displayTrigger: .builtInOnly)

        let report = ConfigDoctor.diagnose(
            profiles: [pAny1, pAny2, pLaptop1, pDesk1, pLaptop2, pDesk2, pLaptop3],
            actions: [:],
            whitelist: [],
            isAppInstalled: { _ in true }
        )

        let expected: [ConfigDoctorFinding] = [
            .conflictingDisplayTrigger(
                profileID: pLaptop2.id,
                profileName: "Cafe",
                ownerProfileName: "Travel",
                trigger: .builtInOnly
            ),
            .conflictingDisplayTrigger(
                profileID: pDesk2.id,
                profileName: "Office",
                ownerProfileName: "Studio",
                trigger: .externalDisplay
            ),
            .conflictingDisplayTrigger(
                profileID: pLaptop3.id,
                profileName: "Flight",
                ownerProfileName: "Travel",
                trigger: .builtInOnly
            ),
        ]

        XCTAssertEqual(report.findings(in: .conflictingTriggers), expected)
        XCTAssertEqual(report.nonEmptyCategories, [.conflictingTriggers])
        XCTAssertEqual(report.issueCount, 3)

        let first = expected[0]
        XCTAssertEqual(first.category, .conflictingTriggers)
        XCTAssertEqual(first.bundleID, "")
        XCTAssertEqual(
            first.id,
            "conflictingDisplayTrigger:\(pLaptop2.id.uuidString):\(ProfileDisplayTrigger.builtInOnly.rawValue)"
        )
    }

    @MainActor
    func test_applyCleanup_conflictingTriggersOnly_preservesOwnersAndOtherFindings_andIsIdempotent() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let installed: Set<String> = [
            "com.apple.dt.Xcode",
            "com.apple.Terminal",
            "com.apple.Safari",
        ]

        let ownerID = prefs.activeProfileID
        let secondaryDoc = ProfileTransferDocument(profiles: [
            ExportedProfile(name: "Secondary", slotCount: 4, pinnedBundleIDs: [nil, nil, nil, nil]),
            ExportedProfile(name: "Tertiary", slotCount: 4, pinnedBundleIDs: [nil, nil, nil, nil]),
        ])
        let imported = prefs.importProfiles(from: secondaryDoc)
        let secondaryID = imported[0].id
        let tertiaryID = imported[1].id

        // Inject conflicting app & display triggers directly (simulating legacy/edited UserDefaults).
        prefs.mutateProfiles { profiles in
            profiles[0].triggerBundleIDs = ["com.apple.dt.Xcode", "com.missing.Trigger"]
            profiles[0].displayTrigger = .externalDisplay
            profiles[0].pinnedBundleIDs[0] = "com.missing.Pin"

            profiles[1].triggerBundleIDs = [
                "com.apple.dt.Xcode",
                "com.apple.dt.Xcode", // duplicate shadowed entry should all be removed
                "com.apple.Terminal",
            ]
            profiles[1].displayTrigger = .externalDisplay

            profiles[2].triggerBundleIDs = ["com.apple.dt.Xcode", "com.apple.Safari"]
            profiles[2].displayTrigger = .externalDisplay
            return true
        }

        let reportBefore = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertEqual(reportBefore.findings(in: .conflictingTriggers).count, 4) // 2 app + 2 display
        XCTAssertEqual(reportBefore.findings(in: .missingTriggers).count, 1)
        XCTAssertEqual(reportBefore.findings(in: .missingPinnedApps).count, 1)

        // Clean ONLY .conflictingTriggers
        let result = ConfigDoctor.applyCleanup(
            report: reportBefore,
            categories: [.conflictingTriggers],
            to: prefs
        )
        // Secondary lost 2 duplicate Xcode entries + 1 display; Tertiary lost 1 Xcode entry + 1 display = 5
        XCTAssertEqual(result.resolvedTriggerConflicts, 5)
        XCTAssertEqual(result.removedTriggers, 0)
        XCTAssertEqual(result.clearedMissingPins, 0)
        XCTAssertEqual(result.totalFixed, 5)

        // Owner profile completely untouched (including its own non-conflict issues).
        let ownerAfter = prefs.profiles.first { $0.id == ownerID }!
        XCTAssertEqual(ownerAfter.triggerBundleIDs, ["com.apple.dt.Xcode", "com.missing.Trigger"])
        XCTAssertEqual(ownerAfter.displayTrigger, .externalDisplay)
        XCTAssertEqual(ownerAfter.pinnedBundleIDs[0], "com.missing.Pin")

        // Shadowed profiles retain non-conflicting triggers and reset displayTrigger to .any.
        let secondaryAfter = prefs.profiles.first { $0.id == secondaryID }!
        XCTAssertEqual(secondaryAfter.triggerBundleIDs, ["com.apple.Terminal"])
        XCTAssertEqual(secondaryAfter.displayTrigger, .any)

        let tertiaryAfter = prefs.profiles.first { $0.id == tertiaryID }!
        XCTAssertEqual(tertiaryAfter.triggerBundleIDs, ["com.apple.Safari"])
        XCTAssertEqual(tertiaryAfter.displayTrigger, .any)

        // Re-diagnosing reports zero conflicts, while missing trigger & pin remain.
        let reportAfter = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertTrue(reportAfter.findings(in: .conflictingTriggers).isEmpty)
        XCTAssertEqual(reportAfter.findings(in: .missingTriggers).count, 1)
        XCTAssertEqual(reportAfter.findings(in: .missingPinnedApps).count, 1)

        // Idempotent when re-applied with stale or fresh report.
        XCTAssertEqual(
            ConfigDoctor.applyCleanup(report: reportBefore, categories: [.conflictingTriggers], to: prefs).totalFixed,
            0
        )
        XCTAssertEqual(
            ConfigDoctor.applyCleanup(report: reportAfter, categories: [.conflictingTriggers], to: prefs).totalFixed,
            0
        )

        // Persisted cleanly to UserDefaults.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles.first { $0.id == ownerID }?.displayTrigger, .externalDisplay)
        XCTAssertEqual(reloaded.profiles.first { $0.id == secondaryID }?.triggerBundleIDs, ["com.apple.Terminal"])
        XCTAssertEqual(reloaded.profiles.first { $0.id == secondaryID }?.displayTrigger, .any)
        XCTAssertEqual(reloaded.profiles.first { $0.id == tertiaryID }?.triggerBundleIDs, ["com.apple.Safari"])
        XCTAssertEqual(reloaded.profiles.first { $0.id == tertiaryID }?.displayTrigger, .any)
    }

    @MainActor
    func test_applyCleanup_allCategories_cleansConflictingAndMissingTriggersTogether() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let installed: Set<String> = ["com.apple.dt.Xcode", "com.apple.Safari"]

        let ownerID = prefs.activeProfileID
        let imported = prefs.importProfiles(from: ProfileTransferDocument(profiles: [
            ExportedProfile(name: "Shadowed", slotCount: 4, pinnedBundleIDs: [nil, nil, nil, nil]),
        ]))
        let shadowedID = imported[0].id

        prefs.mutateProfiles { profiles in
            profiles[0].triggerBundleIDs = ["com.apple.dt.Xcode", "com.missing.AppA"]
            profiles[0].displayTrigger = .builtInOnly

            profiles[1].triggerBundleIDs = ["com.apple.dt.Xcode", "com.missing.AppA", "com.apple.Safari", "com.missing.AppB"]
            profiles[1].displayTrigger = .builtInOnly
            return true
        }

        let reportBefore = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertEqual(reportBefore.findings(in: .missingTriggers).count, 3)
        XCTAssertEqual(reportBefore.findings(in: .conflictingTriggers).count, 2) // 1 app + 1 display
        XCTAssertEqual(reportBefore.issueCount, 5)

        let result = ConfigDoctor.applyCleanup(report: reportBefore, to: prefs)
        XCTAssertEqual(result.removedTriggers, 3)
        XCTAssertEqual(result.resolvedTriggerConflicts, 2)
        XCTAssertEqual(result.totalFixed, 5)

        XCTAssertEqual(prefs.profiles.first { $0.id == ownerID }?.triggerBundleIDs, ["com.apple.dt.Xcode"])
        XCTAssertEqual(prefs.profiles.first { $0.id == ownerID }?.displayTrigger, .builtInOnly)
        XCTAssertEqual(prefs.profiles.first { $0.id == shadowedID }?.triggerBundleIDs, ["com.apple.Safari"])
        XCTAssertEqual(prefs.profiles.first { $0.id == shadowedID }?.displayTrigger, .any)

        let reportAfter = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertTrue(reportAfter.isHealthy)

        // Idempotent on repeat full cleanup
        XCTAssertEqual(ConfigDoctor.applyCleanup(report: reportBefore, to: prefs).totalFixed, 0)
    }

    @MainActor
    func test_diagnoseAndApplyCleanup_normalizeUntrimmedAndIgnoreBlankBundleIDs() {
        let installed: Set<String> = [
            "com.apple.Safari",
            "com.apple.dt.Xcode",
            "com.apple.Finder",
        ]

        let p1 = BindingProfile(
            name: "Primary",
            pinnedBundleIDs: [
                "  com.apple.Safari  ",
                "  com.missing.Pin\n",
                "com.apple.Safari",
                "   ",
            ],
            overflowPinnedBundleIDs: [
                "  com.missing.Overflow  ",
                " com.apple.Safari ",
                "   ",
            ],
            slotCount: 4,
            triggerBundleIDs: [
                "  com.apple.dt.Xcode  ",
                "  com.missing.Trig  ",
                "   ",
            ]
        )
        let p2 = BindingProfile(
            name: "Secondary",
            pinnedBundleIDs: [nil, nil, nil, nil],
            slotCount: 4,
            triggerBundleIDs: ["com.apple.dt.Xcode", "  "]
        )
        let badFolder = HaloAction(label: "Gone", kind: .openFolder, payload: "/does/not/exist")
        let deadAction = HaloAction(label: "Dead", kind: .runShortcut, payload: "Old")
        let actions: [String: [HaloAction]] = [
            "  com.missing.Action  ": [deadAction],
            "com.missing.Action": [deadAction],
            "   ": [deadAction],
            "  com.apple.Finder  ": [badFolder],
        ]
        let whitelist = ["  com.apple.Safari  ", "  com.missing.White  ", "com.missing.White", "   "]

        let report = ConfigDoctor.diagnose(
            profiles: [p1, p2],
            actions: actions,
            whitelist: whitelist,
            isAppInstalled: { installed.contains($0) },
            doesPathExist: { _ in false }
        )

        XCTAssertEqual(report.findings(in: .missingPinnedApps), [
            .missingPinnedApp(profileID: p1.id, profileName: "Primary", slotIndex: 1, bundleID: "com.missing.Pin"),
        ])
        XCTAssertEqual(report.findings(in: .duplicatePins), [
            .duplicatePin(profileID: p1.id, profileName: "Primary", slotIndices: [0, 2], bundleID: "com.apple.Safari"),
        ])
        XCTAssertEqual(report.findings(in: .staleOverflowPins), [
            .staleOverflowPin(profileID: p1.id, profileName: "Primary", bundleID: "com.missing.Overflow"),
            .staleOverflowPin(profileID: p1.id, profileName: "Primary", bundleID: "com.apple.Safari"),
        ])
        XCTAssertEqual(report.findings(in: .missingTriggers), [
            .missingTrigger(profileID: p1.id, profileName: "Primary", bundleID: "com.missing.Trig"),
        ])
        XCTAssertEqual(report.findings(in: .conflictingTriggers), [
            .conflictingAppTrigger(profileID: p2.id, profileName: "Secondary", ownerProfileName: "Primary", bundleID: "com.apple.dt.Xcode"),
        ])
        XCTAssertEqual(report.findings(in: .missingActionTargets), [
            .missingActionTarget(bundleID: "com.missing.Action"),
        ])
        XCTAssertEqual(report.findings(in: .brokenActionPayloads), [
            .brokenActionPayload(bundleID: "com.apple.Finder", actionID: badFolder.id, actionLabel: "Gone", kind: .openFolder),
        ])
        XCTAssertEqual(report.findings(in: .missingWhitelistApps), [
            .missingWhitelistApp(bundleID: "com.missing.White"),
        ])

        // Verify applyCleanup matches legacy untrimmed entries stored inside AppPreferences.
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.mutateProfiles { profiles in
            profiles[0].slotCount = 4
            profiles[0].pinnedBundleIDs = ["  com.apple.Safari  ", "  com.missing.Pin  ", "com.apple.Safari", nil]
            profiles[0].overflowPinnedBundleIDs = ["  com.missing.Overflow  ", " com.apple.Safari "]
            profiles[0].triggerBundleIDs = ["  com.apple.dt.Xcode  ", "  com.missing.Trig  "]
            return true
        }
        let prefsReport = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        let cleanup = ConfigDoctor.applyCleanup(report: prefsReport, to: prefs)
        XCTAssertEqual(cleanup.clearedMissingPins, 1)
        XCTAssertEqual(cleanup.deduplicatedPins, 1)
        XCTAssertEqual(cleanup.removedOverflowPins, 2)
        XCTAssertEqual(cleanup.removedTriggers, 1)

        let cleanedReport = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertTrue(cleanedReport.isHealthy)
    }

    @MainActor
    func test_diagnoseAndApplyCleanup_uninstalledDuplicatePinNotDoubleCounted() {
        let installed: Set<String> = ["com.apple.Safari"]
        let profile = BindingProfile(
            name: "Main",
            pinnedBundleIDs: [
                "com.missing.Ghost",
                "com.apple.Safari",
                "com.missing.Ghost",
                "com.apple.Safari",
            ],
            overflowPinnedBundleIDs: ["com.missing.Ghost"],
            slotCount: 4
        )

        let report = ConfigDoctor.diagnose(
            profiles: [profile],
            actions: [:],
            whitelist: [],
            isAppInstalled: { installed.contains($0) }
        )

        XCTAssertEqual(report.findings(in: .missingPinnedApps), [
            .missingPinnedApp(profileID: profile.id, profileName: "Main", slotIndex: 0, bundleID: "com.missing.Ghost"),
            .missingPinnedApp(profileID: profile.id, profileName: "Main", slotIndex: 2, bundleID: "com.missing.Ghost"),
        ])
        XCTAssertEqual(report.findings(in: .duplicatePins), [
            .duplicatePin(profileID: profile.id, profileName: "Main", slotIndices: [1, 3], bundleID: "com.apple.Safari"),
        ])
        XCTAssertEqual(report.findings(in: .staleOverflowPins), [
            .staleOverflowPin(profileID: profile.id, profileName: "Main", bundleID: "com.missing.Ghost"),
        ])
        XCTAssertEqual(report.issueCount, 4)

        // End-to-end cleanup count matches diagnosed issueCount exactly.
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.mutateProfiles { profiles in
            profiles[0].slotCount = 4
            profiles[0].pinnedBundleIDs = [
                "com.missing.Ghost",
                "com.apple.Safari",
                "com.missing.Ghost",
                "com.apple.Safari",
            ]
            profiles[0].overflowPinnedBundleIDs = ["com.missing.Ghost"]
            return true
        }

        let prefsReport = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertEqual(prefsReport.findings(in: .missingPinnedApps).count, 2)
        XCTAssertEqual(prefsReport.findings(in: .duplicatePins).count, 1)
        XCTAssertEqual(prefsReport.findings(in: .staleOverflowPins).count, 1)
        XCTAssertEqual(prefsReport.issueCount, 4)

        let cleanup = ConfigDoctor.applyCleanup(
            report: prefsReport,
            categories: Set(ConfigDoctorCategory.allCases),
            to: prefs
        )
        XCTAssertEqual(cleanup.clearedMissingPins, 2)
        XCTAssertEqual(cleanup.deduplicatedPins, 1)
        XCTAssertEqual(cleanup.removedOverflowPins, 1)
        XCTAssertEqual(cleanup.totalFixed, prefsReport.issueCount)
        XCTAssertEqual(prefs.profiles[0].pinnedBundleIDs, [nil, "com.apple.Safari", nil, nil])
        XCTAssertEqual(prefs.profiles[0].overflowPinnedBundleIDs, [])

        let after = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertTrue(after.isHealthy)
    }

    // MARK: - Batch 128 / Wave-49: Batched action cleanups via setActionsBatch

    @MainActor
    func test_applyCleanup_batchesMultipleMissingActionTargetsAndBrokenPayloadsIntoSingleNotification() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)

        let installed: Set<String> = [
            "com.apple.Finder",
            "com.apple.Safari",
            "com.apple.Notes",
        ]

        let missingAction1 = HaloAction(label: "Gone1", kind: .runShortcut, payload: "Old1")
        let missingAction2 = HaloAction(label: "Gone2", kind: .openURL, payload: "https://example.com/old")
        let goodFinderFolder = HaloAction(label: "Exists", kind: .openFolder, payload: "/exists")
        let badFinderFolder = HaloAction(label: "MissingDir", kind: .openFolder, payload: "/missing")
        let badFinderLink = HaloAction(label: "BadLink", kind: .openURL, payload: "not a url")
        let goodSafariLink = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com/docs")
        let badSafariURL = HaloAction(label: "EmptyHost", kind: .openURL, payload: "https://")
        let untouchedNotesAction = HaloAction(label: "Daily", kind: .runShortcut, payload: "Daily Note")

        prefs.setActions([missingAction1], forBundleID: "com.missing.AppOne")
        prefs.setActions([missingAction2], forBundleID: "com.missing.AppTwo")
        prefs.setActions([goodFinderFolder, badFinderFolder, badFinderLink], forBundleID: "com.apple.Finder")
        prefs.setActions([goodSafariLink, badSafariURL], forBundleID: "com.apple.Safari")
        prefs.setActions([untouchedNotesAction], forBundleID: "com.apple.Notes")

        let doesPathExist: (String) -> Bool = { $0 == "/exists" }
        let report = ConfigDoctor.diagnose(
            preferences: prefs,
            isAppInstalled: { installed.contains($0) },
            doesPathExist: doesPathExist
        )
        XCTAssertEqual(report.findings(in: .missingActionTargets).count, 2)
        XCTAssertEqual(report.findings(in: .brokenActionPayloads).count, 3)

        var changeCount = 0
        let token = prefs.objectWillChange.sink { changeCount += 1 }
        defer { token.cancel() }

        let result = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.missingActionTargets, .brokenActionPayloads],
            to: prefs
        )

        // All 4 affected bundles commit in a single batched write & notification.
        XCTAssertEqual(changeCount, 1)
        XCTAssertEqual(result.removedActionTargets, 2)
        XCTAssertEqual(result.removedBrokenActions, 3)
        XCTAssertEqual(result.totalFixed, 5)

        XCTAssertEqual(prefs.actions(forBundleID: "com.missing.AppOne"), [])
        XCTAssertEqual(prefs.actions(forBundleID: "com.missing.AppTwo"), [])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [goodFinderFolder])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari"), [goodSafariLink])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Notes"), [untouchedNotesAction])

        // Persisted state matches after reload.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.missing.AppOne"), [])
        XCTAssertEqual(reloaded.actions(forBundleID: "com.missing.AppTwo"), [])
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Finder"), [goodFinderFolder])
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Safari"), [goodSafariLink])
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Notes"), [untouchedNotesAction])

        // Re-applying emits 0 notifications and fixes 0 issues.
        let repeatResult = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.missingActionTargets, .brokenActionPayloads],
            to: prefs
        )
        XCTAssertEqual(changeCount, 1)
        XCTAssertEqual(repeatResult.totalFixed, 0)
    }

    @MainActor
    func test_applyCleanup_overlappingMissingTargetAndBrokenPayloadNeitherDoubleCountsNorResurrects() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let keepAction = HaloAction(label: "Good", kind: .openURL, payload: "https://example.com")
        let brokenAction = HaloAction(label: "Broken", kind: .openURL, payload: "bad")
        prefs.setActions([keepAction, brokenAction], forBundleID: "com.missing.Overlap")

        // Synthetic report containing duplicate missingActionTarget + brokenActionPayload for the same bundle.
        let syntheticReport = ConfigDoctorReport(findings: [
            .missingActionTarget(bundleID: "com.missing.Overlap"),
            .missingActionTarget(bundleID: "  com.missing.Overlap  "),
            .brokenActionPayload(
                bundleID: "com.missing.Overlap",
                actionID: brokenAction.id,
                actionLabel: brokenAction.label,
                kind: brokenAction.kind
            ),
        ])

        var changeCount = 0
        let token = prefs.objectWillChange.sink { changeCount += 1 }
        defer { token.cancel() }

        let result = ConfigDoctor.applyCleanup(
            report: syntheticReport,
            categories: [.missingActionTargets, .brokenActionPayloads],
            to: prefs
        )
        XCTAssertEqual(changeCount, 1)
        XCTAssertEqual(result.removedActionTargets, 1)
        XCTAssertEqual(result.removedBrokenActions, 0)
        XCTAssertEqual(prefs.actions(forBundleID: "com.missing.Overlap"), [])
    }

    // MARK: - Batch 154 / Wave-62: Live invariant re-verification on stale reports

    @MainActor
    func test_applyCleanup_staleDuplicatePin_preservesOnlyRemainingPin_andDeduplicatesLiveDuplicates() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.mutateProfiles { profiles in
            profiles[0].slotCount = 4
            profiles[0].pinnedBundleIDs = ["com.apple.Safari", nil, "com.apple.Safari", nil]
            return true
        }

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertEqual(report.findings(in: .duplicatePins).count, 1)

        // User removes the first pin before clicking Clean up, leaving only slot 2.
        prefs.mutateProfiles { profiles in
            profiles[0].pinnedBundleIDs[0] = nil
            return true
        }

        let staleResult = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.duplicatePins],
            to: prefs
        )
        XCTAssertEqual(staleResult.deduplicatedPins, 0)
        XCTAssertEqual(staleResult.totalFixed, 0)
        XCTAssertEqual(prefs.profiles[0].pinnedBundleIDs, [nil, nil, "com.apple.Safari", nil])

        // When 3 duplicates become 2 (slot 0 removed, slots 1 & 2 still duplicated),
        // cleanup preserves the earliest live slot (1) and removes only the live duplicate (2).
        prefs.mutateProfiles { profiles in
            profiles[0].pinnedBundleIDs = ["com.apple.Safari", "  com.apple.Safari  ", "com.apple.Safari", nil]
            return true
        }
        let tripleReport = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        prefs.mutateProfiles { profiles in
            profiles[0].pinnedBundleIDs[0] = "com.apple.Terminal"
            return true
        }

        let partialResult = ConfigDoctor.applyCleanup(
            report: tripleReport,
            categories: [.duplicatePins],
            to: prefs
        )
        XCTAssertEqual(partialResult.deduplicatedPins, 1)
        XCTAssertEqual(partialResult.totalFixed, 1)
        XCTAssertEqual(prefs.profiles[0].pinnedBundleIDs, ["com.apple.Terminal", "com.apple.Safari", nil, nil])
    }

    @MainActor
    func test_applyCleanup_staleConflictingAppTrigger_preservesTriggerWhenEarlierOwnerGone() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let imported = prefs.importProfiles(from: ProfileTransferDocument(profiles: [
            ExportedProfile(name: "Secondary", slotCount: 4, pinnedBundleIDs: [nil, nil, nil, nil]),
            ExportedProfile(name: "Tertiary", slotCount: 4, pinnedBundleIDs: [nil, nil, nil, nil]),
        ]))
        let secondaryID = imported[0].id
        let tertiaryID = imported[1].id

        prefs.mutateProfiles { profiles in
            profiles[0].triggerBundleIDs = ["com.apple.dt.Xcode"]
            profiles[1].triggerBundleIDs = ["com.apple.dt.Xcode", "com.apple.Terminal"]
            profiles[2].triggerBundleIDs = ["com.apple.dt.Xcode", "com.apple.Safari"]
            return true
        }

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertEqual(report.findings(in: .conflictingTriggers).count, 2)

        // Case 1: Earlier owner has its trigger removed before cleanup.
        // Secondary becomes the first live owner (preserved), while Tertiary still conflicts with Secondary (stripped).
        prefs.mutateProfiles { profiles in
            profiles[0].triggerBundleIDs = []
            return true
        }

        let afterOwnerCleared = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.conflictingTriggers],
            to: prefs
        )
        XCTAssertEqual(afterOwnerCleared.resolvedTriggerConflicts, 1)
        XCTAssertEqual(prefs.profiles.first { $0.id == secondaryID }?.triggerBundleIDs, ["com.apple.dt.Xcode", "com.apple.Terminal"])
        XCTAssertEqual(prefs.profiles.first { $0.id == tertiaryID }?.triggerBundleIDs, ["com.apple.Safari"])

        // Case 2: Earlier owner profile is deleted entirely before cleanup -> remaining profile keeps trigger.
        prefs.mutateProfiles { profiles in
            profiles[0].triggerBundleIDs = ["com.apple.Notes"]
            profiles[1].triggerBundleIDs = ["com.apple.Notes"]
            return true
        }
        let deleteReport = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertEqual(deleteReport.findings(in: .conflictingTriggers).count, 1)

        prefs.mutateProfiles { profiles in
            profiles.remove(at: 0)
            return true
        }

        let afterOwnerDeleted = ConfigDoctor.applyCleanup(
            report: deleteReport,
            categories: [.conflictingTriggers],
            to: prefs
        )
        XCTAssertEqual(afterOwnerDeleted.resolvedTriggerConflicts, 0)
        XCTAssertEqual(afterOwnerDeleted.totalFixed, 0)
        XCTAssertEqual(prefs.profiles.first { $0.id == secondaryID }?.triggerBundleIDs, ["com.apple.Notes"])
    }

    @MainActor
    func test_applyCleanup_staleConflictingDisplayTrigger_preservesTriggerWhenEarlierOwnerChangedOrDeleted() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let imported = prefs.importProfiles(from: ProfileTransferDocument(profiles: [
            ExportedProfile(name: "Desk", slotCount: 4, pinnedBundleIDs: [nil, nil, nil, nil]),
            ExportedProfile(name: "Studio", slotCount: 4, pinnedBundleIDs: [nil, nil, nil, nil]),
        ]))
        let deskID = imported[0].id
        let studioID = imported[1].id

        prefs.mutateProfiles { profiles in
            profiles[0].displayTrigger = .externalDisplay
            profiles[1].displayTrigger = .externalDisplay
            profiles[2].displayTrigger = .externalDisplay
            return true
        }

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertEqual(report.findings(in: .conflictingTriggers).count, 2)

        // Case 1: Earlier owner switches display trigger to .builtInOnly before cleanup.
        // Desk becomes the sole first owner of .externalDisplay (preserved), while Studio still conflicts with Desk.
        prefs.mutateProfiles { profiles in
            profiles[0].displayTrigger = .builtInOnly
            return true
        }

        let afterSwitch = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.conflictingTriggers],
            to: prefs
        )
        XCTAssertEqual(afterSwitch.resolvedTriggerConflicts, 1)
        XCTAssertEqual(prefs.profiles.first { $0.id == deskID }?.displayTrigger, .externalDisplay)
        XCTAssertEqual(prefs.profiles.first { $0.id == studioID }?.displayTrigger, .any)

        // Case 2: Earlier owner profile is deleted before cleanup -> remaining profile keeps display trigger.
        prefs.mutateProfiles { profiles in
            profiles[0].displayTrigger = .builtInOnly
            profiles[1].displayTrigger = .builtInOnly
            return true
        }
        let deleteReport = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertEqual(deleteReport.findings(in: .conflictingTriggers).count, 1)

        prefs.mutateProfiles { profiles in
            profiles.remove(at: 0)
            return true
        }

        let afterDelete = ConfigDoctor.applyCleanup(
            report: deleteReport,
            categories: [.conflictingTriggers],
            to: prefs
        )
        XCTAssertEqual(afterDelete.resolvedTriggerConflicts, 0)
        XCTAssertEqual(afterDelete.totalFixed, 0)
        XCTAssertEqual(prefs.profiles.first { $0.id == deskID }?.displayTrigger, .builtInOnly)
    }

    @MainActor
    func test_applyCleanup_staleBrokenActionPayload_preservesRepairedURLAndRestoredFolder() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let urlID = UUID()
        let stillBadURLID = UUID()
        let folderID = UUID()
        let stillMissingFolderID = UUID()

        let brokenURL = HaloAction(id: urlID, label: "Docs", kind: .openURL, payload: "not a url")
        let stillBadURL = HaloAction(id: stillBadURLID, label: "Broken", kind: .openURL, payload: "https://")
        let missingFolder = HaloAction(id: folderID, label: "Projects", kind: .openFolder, payload: "/tmp/restored-projects")
        let stillMissingFolder = HaloAction(id: stillMissingFolderID, label: "Gone", kind: .openFolder, payload: "/tmp/still-missing")

        prefs.setActions([brokenURL, stillBadURL, missingFolder, stillMissingFolder], forBundleID: "com.apple.Finder")

        var existingPaths: Set<String> = []
        let report = ConfigDoctor.diagnose(
            preferences: prefs,
            isAppInstalled: { _ in true },
            doesPathExist: { existingPaths.contains($0) }
        )
        XCTAssertEqual(report.findings(in: .brokenActionPayloads).count, 4)

        // Before cleanup: user fixes `brokenURL` in-place (same UUID & kind) AND creates `/tmp/restored-projects` on disk.
        let repairedURL = HaloAction(id: urlID, label: "Docs", kind: .openURL, payload: "https://example.com/docs")
        prefs.setActions([repairedURL, stillBadURL, missingFolder, stillMissingFolder], forBundleID: "com.apple.Finder")
        existingPaths.insert("/tmp/restored-projects")

        let result = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.brokenActionPayloads],
            to: prefs,
            doesPathExist: { existingPaths.contains($0) }
        )
        XCTAssertEqual(result.removedBrokenActions, 2)
        XCTAssertEqual(result.totalFixed, 2)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [repairedURL, missingFolder])

        // Legacy callers omitting `doesPathExist` still preserve repaired `.openURL` actions
        // while removing syntactically valid `.openFolder` entries reported broken.
        let legacyPrefs = AppPreferences(defaults: makeIsolatedDefaults())
        let legacyURLID = UUID()
        let legacyFolderID = UUID()
        let legacyBadURL = HaloAction(id: legacyURLID, label: "Site", kind: .openURL, payload: "bad link")
        let legacyMissingFolder = HaloAction(id: legacyFolderID, label: "LegacyDir", kind: .openFolder, payload: "/tmp/legacy-gone")
        legacyPrefs.setActions([legacyBadURL, legacyMissingFolder], forBundleID: "com.apple.Safari")

        let legacyReport = ConfigDoctor.diagnose(
            preferences: legacyPrefs,
            isAppInstalled: { _ in true },
            doesPathExist: { _ in false }
        )
        let legacyFixedURL = HaloAction(id: legacyURLID, label: "Site", kind: .openURL, payload: "https://example.com")
        legacyPrefs.setActions([legacyFixedURL, legacyMissingFolder], forBundleID: "com.apple.Safari")

        let legacyResult = ConfigDoctor.applyCleanup(
            report: legacyReport,
            categories: [.brokenActionPayloads],
            to: legacyPrefs
        )
        XCTAssertEqual(legacyResult.removedBrokenActions, 1)
        XCTAssertEqual(legacyPrefs.actions(forBundleID: "com.apple.Safari"), [legacyFixedURL])
    }

    // MARK: - Batch 184 / Wave-77: Live install & overflow re-verification

    @MainActor
    func test_applyCleanup_staleOverflowPin_unpinnedBeforeCleanup_preservesInstalledOverflowPin() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.mutateProfiles { profiles in
            profiles[0].slotCount = 4
            profiles[0].pinnedBundleIDs = ["com.apple.Safari", nil, nil, nil]
            profiles[0].overflowPinnedBundleIDs = ["com.apple.Safari", "com.apple.Notes"]
            return true
        }

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertEqual(report.findings(in: .staleOverflowPins).count, 1)

        // User unpins Safari from slot 0 before clicking Clean up.
        prefs.mutateProfiles { profiles in
            profiles[0].pinnedBundleIDs[0] = nil
            return true
        }

        let result = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.staleOverflowPins],
            to: prefs,
            isAppInstalled: { _ in true }
        )
        XCTAssertEqual(result.removedOverflowPins, 0)
        XCTAssertEqual(result.totalFixed, 0)
        XCTAssertEqual(prefs.profiles[0].overflowPinnedBundleIDs, ["com.apple.Safari", "com.apple.Notes"])
    }

    @MainActor
    func test_applyCleanup_staleOverflowPin_stillInVisibleSlot_cleansDuplicateOverflowPin() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.mutateProfiles { profiles in
            profiles[0].slotCount = 4
            profiles[0].pinnedBundleIDs = ["com.apple.Safari", nil, nil, nil]
            profiles[0].overflowPinnedBundleIDs = ["com.apple.Safari", "com.apple.Notes"]
            return true
        }

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { _ in true })
        XCTAssertEqual(report.findings(in: .staleOverflowPins).count, 1)

        let result = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.staleOverflowPins],
            to: prefs,
            isAppInstalled: { _ in true }
        )
        XCTAssertEqual(result.removedOverflowPins, 1)
        XCTAssertEqual(result.totalFixed, 1)
        XCTAssertEqual(prefs.profiles[0].pinnedBundleIDs, ["com.apple.Safari", nil, nil, nil])
        XCTAssertEqual(prefs.profiles[0].overflowPinnedBundleIDs, ["com.apple.Notes"])
    }

    @MainActor
    func test_applyCleanup_staleOverflowPin_uninstalledNotInVisibleSlot_cleansOverflowPin() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.mutateProfiles { profiles in
            profiles[0].slotCount = 4
            profiles[0].pinnedBundleIDs = ["com.apple.Safari", nil, nil, nil]
            profiles[0].overflowPinnedBundleIDs = ["com.missing.Overflow", "com.apple.Notes"]
            return true
        }

        let installed: Set<String> = ["com.apple.Safari", "com.apple.Notes"]
        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertEqual(report.findings(in: .staleOverflowPins).count, 1)

        let result = ConfigDoctor.applyCleanup(
            report: report,
            categories: [.staleOverflowPins],
            to: prefs,
            isAppInstalled: { installed.contains($0) }
        )
        XCTAssertEqual(result.removedOverflowPins, 1)
        XCTAssertEqual(result.totalFixed, 1)
        XCTAssertEqual(prefs.profiles[0].overflowPinnedBundleIDs, ["com.apple.Notes"])
    }

    @MainActor
    func test_applyCleanup_reinstalledApps_preservedAcrossAllInstallDependentCategories_whileCleaningUninstalledSiblings() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        var installed: Set<String> = ["com.apple.Safari"]

        let restoredAction = HaloAction(label: "Open", kind: .runShortcut, payload: "Restored")
        let deadAction = HaloAction(label: "Dead", kind: .runShortcut, payload: "Dead")

        prefs.mutateProfiles { profiles in
            profiles[0].slotCount = 4
            profiles[0].pinnedBundleIDs = [
                "com.reinstalled.Pin",
                "com.stillmissing.Pin",
                "com.apple.Safari",
                nil,
            ]
            profiles[0].overflowPinnedBundleIDs = [
                "com.reinstalled.Overflow",
                "com.stillmissing.Overflow",
            ]
            profiles[0].triggerBundleIDs = [
                "com.reinstalled.Trigger",
                "com.stillmissing.Trigger",
                "com.apple.Safari",
            ]
            return true
        }
        prefs.setActions([restoredAction], forBundleID: "com.reinstalled.Action")
        prefs.setActions([deadAction], forBundleID: "com.stillmissing.Action")
        prefs.whitelistedBundleIDs = [
            "com.reinstalled.Whitelist",
            "com.stillmissing.Whitelist",
            "com.apple.Safari",
        ]

        let report = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertEqual(report.findings(in: .missingPinnedApps).count, 2)
        XCTAssertEqual(report.findings(in: .staleOverflowPins).count, 2)
        XCTAssertEqual(report.findings(in: .missingTriggers).count, 2)
        XCTAssertEqual(report.findings(in: .missingActionTargets).count, 2)
        XCTAssertEqual(report.findings(in: .missingWhitelistApps).count, 2)

        // First verify: if ALL reported apps are reinstalled, cleanup removes 0 items across all categories.
        let allReinstalledResult = ConfigDoctor.applyCleanup(
            report: report,
            categories: Set(ConfigDoctorCategory.allCases),
            to: prefs,
            isAppInstalled: { _ in true }
        )
        XCTAssertEqual(allReinstalledResult.clearedMissingPins, 0)
        XCTAssertEqual(allReinstalledResult.removedOverflowPins, 0)
        XCTAssertEqual(allReinstalledResult.removedTriggers, 0)
        XCTAssertEqual(allReinstalledResult.removedActionTargets, 0)
        XCTAssertEqual(allReinstalledResult.removedWhitelistEntries, 0)
        XCTAssertEqual(allReinstalledResult.totalFixed, 0)

        // Now mark only the `com.reinstalled.*` apps as installed; `com.stillmissing.*` remain uninstalled.
        installed.formUnion([
            "com.reinstalled.Pin",
            "com.reinstalled.Overflow",
            "com.reinstalled.Trigger",
            "com.reinstalled.Action",
            "com.reinstalled.Whitelist",
        ])

        let partialResult = ConfigDoctor.applyCleanup(
            report: report,
            categories: Set(ConfigDoctorCategory.allCases),
            to: prefs,
            isAppInstalled: { installed.contains($0) }
        )
        XCTAssertEqual(partialResult.clearedMissingPins, 1)
        XCTAssertEqual(partialResult.removedOverflowPins, 1)
        XCTAssertEqual(partialResult.removedTriggers, 1)
        XCTAssertEqual(partialResult.removedActionTargets, 1)
        XCTAssertEqual(partialResult.removedWhitelistEntries, 1)
        XCTAssertEqual(partialResult.totalFixed, 5)

        XCTAssertEqual(prefs.profiles[0].pinnedBundleIDs, ["com.reinstalled.Pin", nil, "com.apple.Safari", nil])
        XCTAssertEqual(prefs.profiles[0].overflowPinnedBundleIDs, ["com.reinstalled.Overflow"])
        XCTAssertEqual(prefs.profiles[0].triggerBundleIDs, ["com.reinstalled.Trigger", "com.apple.Safari"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.reinstalled.Action"), [restoredAction])
        XCTAssertEqual(prefs.actions(forBundleID: "com.stillmissing.Action"), [])
        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.reinstalled.Whitelist", "com.apple.Safari"])

        let afterReport = ConfigDoctor.diagnose(preferences: prefs, isAppInstalled: { installed.contains($0) })
        XCTAssertTrue(afterReport.isHealthy)
    }

    func test_candidateInstallCheckBundleIDs_deduplicatesPreservesOrderAndExcludesNonInstallCategories() {
        let profileID = UUID()
        let report = ConfigDoctorReport(findings: [
            .duplicatePin(profileID: profileID, profileName: "Main", slotIndices: [0, 1], bundleID: "com.excluded.Dup"),
            .conflictingAppTrigger(profileID: profileID, profileName: "Main", ownerProfileName: "Owner", bundleID: "com.excluded.Conflict"),
            .conflictingDisplayTrigger(profileID: profileID, profileName: "Main", ownerProfileName: "Owner", trigger: .externalDisplay),
            .brokenActionPayload(bundleID: "com.excluded.Broken", actionID: UUID(), actionLabel: "Bad", kind: .openFolder),
            .missingPinnedApp(profileID: profileID, profileName: "Main", slotIndex: 0, bundleID: "  com.one.Pin  "),
            .staleOverflowPin(profileID: profileID, profileName: "Main", bundleID: "com.two.Overflow"),
            .missingPinnedApp(profileID: profileID, profileName: "Main", slotIndex: 2, bundleID: "com.one.Pin"),
            .missingTrigger(profileID: profileID, profileName: "Main", bundleID: "com.three.Trigger"),
            .missingActionTarget(bundleID: "com.two.Overflow"),
            .missingActionTarget(bundleID: "com.four.Action"),
            .missingWhitelistApp(bundleID: "   "),
            .missingWhitelistApp(bundleID: "com.five.Whitelist"),
            .missingWhitelistApp(bundleID: "com.three.Trigger"),
        ])

        XCTAssertEqual(
            ConfigDoctor.candidateInstallCheckBundleIDs(
                in: report,
                categories: Set(ConfigDoctorCategory.allCases)
            ),
            [
                "com.one.Pin",
                "com.two.Overflow",
                "com.three.Trigger",
                "com.four.Action",
                "com.five.Whitelist",
            ]
        )

        // Non-install categories only -> empty result.
        XCTAssertEqual(
            ConfigDoctor.candidateInstallCheckBundleIDs(
                in: report,
                categories: [.duplicatePins, .conflictingTriggers, .brokenActionPayloads]
            ),
            []
        )

        // Subset of install-dependent categories -> only matching findings in order.
        XCTAssertEqual(
            ConfigDoctor.candidateInstallCheckBundleIDs(
                in: report,
                categories: [.staleOverflowPins, .missingWhitelistApps]
            ),
            ["com.two.Overflow", "com.five.Whitelist", "com.three.Trigger"]
        )
    }

    // MARK: - Cooperative cancellation

    func test_diagnose_whenAlreadyCancelled_returnsEmptyReportWithZeroProbes() {
        let profile = BindingProfile(
            name: "Main",
            pinnedBundleIDs: ["com.missing.PinA", "com.missing.PinB", nil, nil],
            overflowPinnedBundleIDs: ["com.missing.Overflow"],
            slotCount: 4,
            triggerBundleIDs: ["com.missing.Trigger"],
            displayTrigger: .externalDisplay
        )
        let actions: [String: [HaloAction]] = [
            "com.apple.Finder": [
                HaloAction(label: "Gone", kind: .openFolder, payload: "/does/not/exist"),
                HaloAction(label: "Bad", kind: .openURL, payload: "not-a-url"),
            ],
            "com.missing.Action": [
                HaloAction(label: "Orphan", kind: .runShortcut, payload: "Run"),
            ],
        ]
        let whitelist = ["com.missing.WhitelistA", "com.missing.WhitelistB"]

        var installProbeCount = 0
        var pathProbeCount = 0

        let report = ConfigDoctor.diagnose(
            profiles: [profile],
            actions: actions,
            whitelist: whitelist,
            isAppInstalled: { _ in
                installProbeCount += 1
                return false
            },
            doesPathExist: { _ in
                pathProbeCount += 1
                return false
            },
            isCancelled: { true }
        )

        XCTAssertTrue(report.isHealthy)
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertEqual(installProbeCount, 0)
        XCTAssertEqual(pathProbeCount, 0)
    }

    @MainActor
    func test_diagnose_preferencesOverload_whenAlreadyCancelled_returnsEmptyReportWithZeroProbes() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.setPinnedBundleID("com.missing.Pin", at: 0)
        prefs.whitelistedBundleIDs = ["com.missing.Whitelist"]
        prefs.setActions(
            [HaloAction(label: "Gone", kind: .openFolder, payload: "/does/not/exist")],
            forBundleID: "com.apple.Finder"
        )

        var installProbeCount = 0
        var pathProbeCount = 0

        let report = ConfigDoctor.diagnose(
            preferences: prefs,
            isAppInstalled: { _ in
                installProbeCount += 1
                return false
            },
            doesPathExist: { _ in
                pathProbeCount += 1
                return false
            },
            isCancelled: { true }
        )

        XCTAssertTrue(report.isHealthy)
        XCTAssertEqual(installProbeCount, 0)
        XCTAssertEqual(pathProbeCount, 0)
    }

    func test_diagnose_whenCancelledMidScan_stopsProbingPromptlyAndReturnsEmptyReport() {
        let profile = BindingProfile(
            name: "Main",
            pinnedBundleIDs: ["com.missing.Pin1", "com.missing.Pin2", "com.missing.Pin3", "com.missing.Pin4"],
            overflowPinnedBundleIDs: ["com.missing.Overflow1", "com.missing.Overflow2"],
            slotCount: 4,
            triggerBundleIDs: ["com.missing.Trigger1", "com.missing.Trigger2"]
        )
        let actions: [String: [HaloAction]] = [
            "com.apple.Finder": [
                HaloAction(label: "Folder1", kind: .openFolder, payload: "/missing/one"),
                HaloAction(label: "Folder2", kind: .openFolder, payload: "/missing/two"),
            ],
            "com.missing.Action": [
                HaloAction(label: "Orphan", kind: .runShortcut, payload: "Run"),
            ],
        ]
        let whitelist = ["com.missing.White1", "com.missing.White2"]

        var cancelled = false
        var probedBundleIDs: [String] = []
        var pathProbeCount = 0

        let report = ConfigDoctor.diagnose(
            profiles: [profile],
            actions: actions,
            whitelist: whitelist,
            isAppInstalled: { bundleID in
                probedBundleIDs.append(bundleID)
                if probedBundleIDs.count == 2 {
                    cancelled = true
                }
                return false
            },
            doesPathExist: { _ in
                pathProbeCount += 1
                return false
            },
            isCancelled: { cancelled }
        )

        XCTAssertTrue(report.isHealthy)
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertEqual(probedBundleIDs, ["com.missing.Pin1", "com.missing.Pin2"])
        XCTAssertEqual(pathProbeCount, 0)
    }

    func test_diagnose_whenCancelledDuringActionPathProbes_skipsRemainingActionsAndWhitelist() {
        let actions: [String: [HaloAction]] = [
            "com.apple.Finder": [
                HaloAction(label: "Folder1", kind: .openFolder, payload: "/missing/one"),
                HaloAction(label: "Folder2", kind: .openFolder, payload: "/missing/two"),
                HaloAction(label: "Folder3", kind: .openFolder, payload: "/missing/three"),
            ],
            "com.apple.Safari": [
                HaloAction(label: "Folder4", kind: .openFolder, payload: "/missing/four"),
            ],
        ]
        let whitelist = ["com.missing.White1", "com.missing.White2"]

        var cancelled = false
        var probedBundleIDs: [String] = []
        var probedPaths: [String] = []

        let report = ConfigDoctor.diagnose(
            profiles: [],
            actions: actions,
            whitelist: whitelist,
            isAppInstalled: { bundleID in
                probedBundleIDs.append(bundleID)
                return bundleID.hasPrefix("com.apple.")
            },
            doesPathExist: { path in
                probedPaths.append(path)
                if probedPaths.count == 1 {
                    cancelled = true
                }
                return false
            },
            isCancelled: { cancelled }
        )

        XCTAssertTrue(report.isHealthy)
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertEqual(probedBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(probedPaths, ["/missing/one"])
    }

    // MARK: - Sheet Interaction Policy

    func test_sheetInteractionPolicy_canDismissSheet_exhaustiveTruthTable() {
        var combinationsChecked = 0
        for isApplyingCleanup in [false, true] {
            for hasPendingCleanup in [false, true] {
                combinationsChecked += 1
                let expected = !isApplyingCleanup && !hasPendingCleanup
                XCTAssertEqual(
                    ConfigDoctorSheetInteractionPolicy.canDismissSheet(
                        isApplyingCleanup: isApplyingCleanup,
                        hasPendingCleanup: hasPendingCleanup
                    ),
                    expected,
                    "Mismatch for isApplyingCleanup=\(isApplyingCleanup), hasPendingCleanup=\(hasPendingCleanup)"
                )
            }
        }
        XCTAssertEqual(combinationsChecked, 4)
    }

    func test_sheetInteractionPolicy_canRescan_exhaustiveTruthTable() {
        var combinationsChecked = 0
        for canRunDoctorScan in [false, true] {
            for isScanning in [false, true] {
                for isApplyingCleanup in [false, true] {
                    for hasPendingCleanup in [false, true] {
                        combinationsChecked += 1
                        let expected = canRunDoctorScan
                            && !isScanning
                            && !isApplyingCleanup
                            && !hasPendingCleanup
                        XCTAssertEqual(
                            ConfigDoctorSheetInteractionPolicy.canRescan(
                                canRunDoctorScan: canRunDoctorScan,
                                isScanning: isScanning,
                                isApplyingCleanup: isApplyingCleanup,
                                hasPendingCleanup: hasPendingCleanup
                            ),
                            expected,
                            "Mismatch for canRunDoctorScan=\(canRunDoctorScan), isScanning=\(isScanning), isApplyingCleanup=\(isApplyingCleanup), hasPendingCleanup=\(hasPendingCleanup)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(combinationsChecked, 16)
    }
}
