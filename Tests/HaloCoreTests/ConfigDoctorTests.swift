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
        prefs.setPinnedBundleID("com.apple.Safari", at: 3)
        prefs.setPinnedBundleID("com.apple.Terminal", at: 4)
        prefs.setPinnedBundleID("com.apple.Notes", at: 5)
        // Shrink to 5 so Notes spills into valid overflow, then also inject stale overflow via import.
        prefs.slotCount = 5
        prefs.setIdentityOverride(overrideColor, for: "com.apple.Safari")

        // Second profile with stale overflow + missing pin.
        let importedDoc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Secondary",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Safari", "com.missing.Second", nil, nil],
                overflowPins: ["com.missing.Overflow", "com.apple.Safari", "com.apple.Notes"]
            ),
        ])
        let imported = prefs.importProfiles(from: importedDoc)
        let secondaryID = imported[0].id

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
}
