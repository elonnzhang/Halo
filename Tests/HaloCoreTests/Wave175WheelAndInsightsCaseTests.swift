import XCTest
@testable import HaloCore

final class Wave175WheelAndInsightsCaseTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_500_000)

    private func record(
        _ id: String,
        name: String,
        activations: Int,
        minutesAgo: Double = 5
    ) -> UsageRecord {
        UsageRecord(
            app: AppRef(bundleID: id, name: name),
            activations: activations,
            lastUsed: now.addingTimeInterval(-minutesAgo * 60)
        )
    }

    private func color(
        hue: Double,
        chroma: Double = 0.16,
        lightness: Double = 0.68
    ) -> IdentityColor {
        IdentityColor(lightness: lightness, chroma: chroma, hue: hue)
    }

    // MARK: - WheelSlotResolver.resolve (.usageAndPins)

    func test_wheelResolver_usageAndPins_deduplicatesCaseVariantPinPreservesCasingFiltersBlocklistAndRetainsHuePriority() {
        // Pinned slot 1 uses lowercase "com.microsoft.vscode", while usage has mixed-case "com.microsoft.VSCode"
        // with the highest activations (rank 0). Slot 0 autofills with "com.apple.Safari" (rank 1).
        // Both share a colliding blue hue (210°). Because frequencyRanking matches case-insensitively,
        // pinned VSCode (rank 0) MUST keep hue 210° and Safari (rank 1) MUST shift!
        let records = [
            record("COM.APPLE.DOCK", name: "Dock", activations: 999, minutesAgo: 1),
            record("com.apple.windowmanager", name: "WindowManager", activations: 500, minutesAgo: 1),
            record("com.microsoft.VSCode", name: "Visual Studio Code", activations: 100, minutesAgo: 1),
            record("com.apple.Safari", name: "Safari", activations: 50, minutesAgo: 2),
            record("com.apple.Notes", name: "Notes", activations: 20, minutesAgo: 3),
        ]
        let collidingBlue = color(hue: 210)
        let green = color(hue: 130)

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [nil, "  com.microsoft.vscode ", "COM.MICROSOFT.VSCODE", nil],
            usageRecords: records,
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { bundleID in
                switch bundleID.lowercased() {
                case "com.microsoft.vscode", "com.apple.safari":
                    return collidingBlue
                case "com.apple.notes":
                    return green
                default:
                    return nil
                }
            }
        )

        XCTAssertEqual(snapshot.displaySlotCount, 4)
        // Slot 0: Safari (autofill, rank 1)
        XCTAssertEqual(snapshot.slots[0].app?.bundleID, "com.apple.Safari")
        XCTAssertFalse(snapshot.slots[0].isPinned)
        // Slot 1: Pinned VSCode preserving original trimmed casing ("com.microsoft.vscode")
        XCTAssertEqual(snapshot.slots[1].app?.bundleID, "com.microsoft.vscode")
        XCTAssertTrue(snapshot.slots[1].isPinned)
        // Slot 2: Duplicate pin "COM.MICROSOFT.VSCODE" was collapsed -> autofills with Notes
        XCTAssertEqual(snapshot.slots[2].app?.bundleID, "com.apple.Notes")
        XCTAssertFalse(snapshot.slots[2].isPinned)
        // Slot 3: Empty (blocklisted Dock & WindowManager were filtered out; VSCode was not duplicated)
        XCTAssertNil(snapshot.slots[3].app)

        // Hue priority: VSCode (rank 0) keeps 210°; Safari (rank 1) shifts by 360/4 * 0.4 = 36° -> 246°.
        XCTAssertEqual(snapshot.slots[1].identityColor.hue, 210, accuracy: 0.001)
        XCTAssertEqual(snapshot.slots[0].identityColor.hue, 246, accuracy: 0.001)
    }

    // MARK: - WheelSlotResolver.resolve (.runningDockApps) & maxEnvelopeSlotCount

    func test_wheelResolver_runningDockApps_deduplicatesCaseVariantsFiltersBlocklistAndPreservesHueRank() {
        let records = [
            record("com.microsoft.VSCode", name: "VS Code", activations: 120, minutesAgo: 1),
            record("com.apple.Terminal", name: "Terminal", activations: 10, minutesAgo: 10),
        ]
        let collidingHue = color(hue: 200)

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [nil, nil, "com.microsoft.vscode", nil],
            usageRecords: records,
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { bundleID in
                switch bundleID.lowercased() {
                case "com.microsoft.vscode", "com.apple.terminal":
                    return collidingHue
                default:
                    return nil
                }
            },
            slotSource: .runningDockApps,
            runningBundleIDs: [
                "COM.APPLE.DOCK",
                "com.apple.Terminal",
                "COM.APPLE.TERMINAL",
                "com.microsoft.VSCode",
                "com.apple.Safari",
                "com.apple.safari",
            ]
        )

        XCTAssertEqual(snapshot.displaySlotCount, 4)
        XCTAssertEqual(
            snapshot.slots.map { $0.app?.bundleID },
            ["com.apple.Terminal", "com.apple.Safari", "com.microsoft.vscode", nil]
        )
        XCTAssertEqual(snapshot.slots.map(\.isPinned), [false, false, true, false])

        // VSCode (slot 2, rank 0 via case-insensitive frequencyRanking) keeps 200°;
        // Terminal (slot 0, rank 1) shifts by 36° -> 236°.
        XCTAssertEqual(snapshot.slots[2].identityColor.hue, 200, accuracy: 0.001)
        XCTAssertEqual(snapshot.slots[0].identityColor.hue, 236, accuracy: 0.001)
    }

    func test_wheelResolver_spatialMemoryMode_deduplicatesCaseVariantPinsPreservingFirstCasing() {
        let records = [
            record("com.microsoft.VSCode", name: "VS Code", activations: 100, minutesAgo: 1),
            record("com.apple.Safari", name: "Safari", activations: 80, minutesAgo: 2),
        ]

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["  com.microsoft.vscode ", "COM.MICROSOFT.VSCODE", "com.apple.Safari", nil],
            usageRecords: records,
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in nil },
            spatialMemoryMode: true
        )

        XCTAssertEqual(snapshot.displaySlotCount, 4)
        XCTAssertEqual(
            snapshot.slots.map { $0.app?.bundleID },
            ["com.microsoft.vscode", nil, "com.apple.Safari", nil]
        )
        XCTAssertEqual(snapshot.slots.map(\.isPinned), [true, false, true, false])
    }

    func test_maxEnvelopeSlotCount_deduplicatesCaseVariantPinsRunningAppsAndBlocklist() {
        let dockProfile = BindingProfile(
            name: "Dock",
            pinnedBundleIDs: [
                "com.microsoft.vscode",
                "COM.MICROSOFT.VSCODE",
                "com.apple.Safari",
                nil,
            ],
            slotCount: 4,
            slotSource: .runningDockApps
        )
        let running = [
            "COM.APPLE.DOCK",
            "com.apple.SPOTLIGHT",
            "com.microsoft.VSCode", // already pinned
            "com.apple.safari",     // already pinned
            "com.example.App1",
            "COM.EXAMPLE.APP1",     // duplicate running
            "com.example.App2",
            "com.example.App3",
            "com.example.App4",
        ]
        // 2 unique pins + 4 unique non-blocklisted extra running apps = 6 slots (not 9).
        XCTAssertEqual(
            WheelSlotResolver.maxEnvelopeSlotCount(across: [dockProfile], runningBundleIDs: running),
            6
        )

        // Unpinned dock profile with duplicate case-variant running IDs + blocklist.
        let unpinnedDock = BindingProfile(
            name: "UnpinnedDock",
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            slotCount: 4,
            slotSource: .runningDockApps
        )
        XCTAssertEqual(
            WheelSlotResolver.maxEnvelopeSlotCount(
                across: [unpinnedDock],
                runningBundleIDs: ["COM.APPLE.DOCK", "com.app.One", "COM.APP.ONE", "com.app.Two"]
            ),
            2
        )
    }

    func test_missingColorBundleIDs_skipsCaseVariantOverrideAndDeduplicatesCaseVariantSlots() {
        let overrideColor = color(hue: 120)
        let snapshot = WheelSlotSnapshot(
            configuredSlotCount: 4,
            slots: [
                WheelResolvedSlot(
                    index: 0,
                    app: AppRef(bundleID: "com.microsoft.vscode", name: "VS Code"),
                    isPinned: true,
                    identityColor: IdentityConflictResolver.neutral,
                    hasCandidateColor: false
                ),
                WheelResolvedSlot(
                    index: 1,
                    app: AppRef(bundleID: "com.apple.Safari", name: "Safari"),
                    isPinned: false,
                    identityColor: IdentityConflictResolver.neutral,
                    hasCandidateColor: false
                ),
                WheelResolvedSlot(
                    index: 2,
                    app: AppRef(bundleID: "COM.APPLE.SAFARI", name: "Safari"),
                    isPinned: false,
                    identityColor: IdentityConflictResolver.neutral,
                    hasCandidateColor: false
                ),
                WheelResolvedSlot(
                    index: 3,
                    app: nil,
                    isPinned: false,
                    identityColor: IdentityConflictResolver.neutral,
                    hasCandidateColor: false
                ),
            ]
        )

        let missing = WheelSlotColorWarmupPolicy.missingColorBundleIDs(
            in: snapshot,
            identityOverrides: ["com.microsoft.VSCode": overrideColor],
            isCached: { _ in false }
        )
        XCTAssertEqual(missing, ["com.apple.Safari"])
    }

    // MARK: - UsageInsights.analyze

    func test_usageInsights_usageAndPins_linksCaseVariantPinStatsAndPreventsAutoOrRunnerUpDuplicates() {
        let vscodeLastUsed = now.addingTimeInterval(-120)
        let records = [
            record("COM.APPLE.DOCK", name: "Dock", activations: 999, minutesAgo: 1),
            UsageRecord(
                app: AppRef(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code"),
                activations: 40,
                lastUsed: vscodeLastUsed
            ),
            record("com.apple.Safari", name: "Safari", activations: 30, minutesAgo: 3),
            record("com.apple.Terminal", name: "Terminal", activations: 20, minutesAgo: 4),
            record("com.apple.Notes", name: "Notes", activations: 10, minutesAgo: 5),
            record("com.apple.Mail", name: "Mail", activations: 5, minutesAgo: 6),
        ]

        let report = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: ["  com.microsoft.vscode ", "COM.MICROSOFT.VSCODE", nil, nil],
            records: records,
            now: now
        )

        // Slot 0: Pinned with original trimmed casing, linked to mixed-case VSCode's 7d stats & display name.
        XCTAssertEqual(report.slots.count, 4)
        XCTAssertEqual(report.slots[0].source, .pinned)
        XCTAssertEqual(report.slots[0].bundleID, "com.microsoft.vscode")
        XCTAssertEqual(report.slots[0].appName, "Visual Studio Code")
        XCTAssertEqual(report.slots[0].activations7d, 40)
        XCTAssertEqual(report.slots[0].lastUsed, vscodeLastUsed)
        XCTAssertEqual(report.slots[0].normalizedScore, 1.0, accuracy: 0.0001)
        XCTAssertEqual(report.slots[0].activationShare, 40.0 / 105.0, accuracy: 0.0001)

        // Auto slots fill slots 1..3 with Safari, Terminal, Notes — never duplicating VSCode or Dock.
        XCTAssertEqual(
            report.slots[1..<4].map(\.bundleID),
            ["com.apple.Safari", "com.apple.Terminal", "com.apple.Notes"]
        )
        XCTAssertTrue(report.slots[1..<4].allSatisfy { $0.source == .mfu })

        // Runner-ups contain only Mail — never VSCode or Dock.
        XCTAssertEqual(report.runnerUps.map(\.bundleID), ["com.apple.Mail"])
        XCTAssertEqual(report.totalActivations7d, 105)
        XCTAssertEqual(report.trackedAppCount, 5)
    }

    func test_usageInsights_runningDockApps_linksCaseVariantStatsAndDeduplicatesOpenAppsAndRunnerUps() {
        let vscodeLastUsed = now.addingTimeInterval(-60)
        let safariLastUsed = now.addingTimeInterval(-180)
        let records = [
            record("com.apple.SPOTLIGHT", name: "Spotlight", activations: 500, minutesAgo: 1),
            UsageRecord(
                app: AppRef(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code"),
                activations: 60,
                lastUsed: vscodeLastUsed
            ),
            UsageRecord(
                app: AppRef(bundleID: "com.apple.Safari", name: "Safari"),
                activations: 30,
                lastUsed: safariLastUsed
            ),
            record("com.apple.Notes", name: "Notes", activations: 10, minutesAgo: 10),
        ]

        let report = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.microsoft.vscode", nil, nil, nil],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: [
                "COM.APPLE.SPOTLIGHT",
                "com.microsoft.VSCode", // already pinned
                "com.apple.safari",     // case-variant of record "com.apple.Safari"
                "COM.APPLE.SAFARI",     // duplicate running
            ]
        )

        XCTAssertEqual(report.slots.count, 4)
        XCTAssertEqual(report.slots[0].source, .pinned)
        XCTAssertEqual(report.slots[0].bundleID, "com.microsoft.vscode")
        XCTAssertEqual(report.slots[0].appName, "Visual Studio Code")
        XCTAssertEqual(report.slots[0].activations7d, 60)
        XCTAssertEqual(report.slots[0].lastUsed, vscodeLastUsed)

        XCTAssertEqual(report.slots[1].source, .openApp)
        XCTAssertEqual(report.slots[1].bundleID, "com.apple.safari")
        XCTAssertEqual(report.slots[1].appName, "Safari")
        XCTAssertEqual(report.slots[1].activations7d, 30)
        XCTAssertEqual(report.slots[1].lastUsed, safariLastUsed)

        XCTAssertEqual(report.slots[2].source, .empty)
        XCTAssertEqual(report.slots[3].source, .empty)

        // Only Notes remains in runnerUps (VSCode & Safari are displayed; Spotlight is blocklisted).
        XCTAssertEqual(report.runnerUps.map(\.bundleID), ["com.apple.Notes"])
    }

    func test_usageInsights_spatialMemoryMode_linksCaseVariantPinAndExcludesFromRunnerUps() {
        let vscodeLastUsed = now.addingTimeInterval(-300)
        let records = [
            UsageRecord(
                app: AppRef(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code"),
                activations: 50,
                lastUsed: vscodeLastUsed
            ),
            record("com.apple.Safari", name: "Safari", activations: 25, minutesAgo: 2),
        ]

        let report = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [nil, "com.microsoft.vscode", "COM.MICROSOFT.VSCODE", nil],
            records: records,
            now: now,
            spatialMemoryMode: true
        )

        XCTAssertEqual(report.slots.count, 4)
        XCTAssertEqual(report.slots[0].source, .empty)
        XCTAssertEqual(report.slots[1].source, .pinned)
        XCTAssertEqual(report.slots[1].bundleID, "com.microsoft.vscode")
        XCTAssertEqual(report.slots[1].appName, "Visual Studio Code")
        XCTAssertEqual(report.slots[1].activations7d, 50)
        XCTAssertEqual(report.slots[1].lastUsed, vscodeLastUsed)
        XCTAssertEqual(report.slots[2].source, .empty)
        XCTAssertEqual(report.slots[3].source, .empty)

        XCTAssertEqual(report.runnerUps.map(\.bundleID), ["com.apple.Safari"])
    }
}
