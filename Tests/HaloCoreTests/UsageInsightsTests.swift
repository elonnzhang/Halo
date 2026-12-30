import Darwin
import XCTest
@testable import HaloCore

final class UsageInsightsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000)

    private func makeSampleRecords() -> [UsageRecord] {
        // 10 apps: activations descend (100..55), recency ascends (app 9 is newest).
        (0..<10).map { idx in
            UsageRecord(
                app: AppRef(bundleID: "com.example.app\(idx)", name: "App\(idx)"),
                activations: 100 - idx * 5,
                lastUsed: now.addingTimeInterval(TimeInterval(-3600 * (10 - idx)))
            )
        }
    }

    // MARK: - UsageInsights vs HaloEngine parity

    func test_analyze_matchesHaloEngine_forAllFrequencyProfiles() {
        let records = makeSampleRecords()

        for profile in FrequencyProfile.allCases {
            for slotCount in [4, 6, 8, 12] {
                let engine = HaloEngine(profile: profile, pinned: [])
                let expected = engine.top(n: slotCount, from: records).map(\.bundleID)

                let report = UsageInsights.analyze(
                    slotCount: slotCount,
                    frequencyProfile: profile,
                    pinnedBundleIDs: Array(repeating: nil, count: slotCount),
                    records: records,
                    now: now
                )

                XCTAssertEqual(
                    report.slots.compactMap(\.bundleID),
                    expected,
                    "Mismatch for profile=\(profile) slotCount=\(slotCount)"
                )
                XCTAssertEqual(report.slots.count, max(1, min(expected.count + 1, slotCount)))
                XCTAssertEqual(report.slotCount, slotCount)
                XCTAssertEqual(report.trackedAppCount, records.count)
                XCTAssertEqual(report.totalActivations7d, records.reduce(0) { $0 + $1.activations })
            }
        }
    }

    func test_analyze_balancedQuotasAndSources_8SlotsNoPins() {
        let records = makeSampleRecords()
        let report = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            records: records,
            now: now
        )

        // remaining = 8 -> ceil(8 * 0.6) = 5 MFU, 3 MRU
        XCTAssertEqual(report.mfuQuota, 5)
        XCTAssertEqual(report.mruQuota, 3)

        // First 5 are MFU (app0..app4), next 3 are MRU (app9, app8, app7)
        XCTAssertEqual(report.slots.prefix(5).map(\.source), Array(repeating: .mfu, count: 5))
        XCTAssertEqual(report.slots.prefix(5).compactMap(\.bundleID), (0..<5).map { "com.example.app\($0)" })
        XCTAssertEqual(report.slots.suffix(3).map(\.source), Array(repeating: .mru, count: 3))
        XCTAssertEqual(report.slots.suffix(3).compactMap(\.bundleID), ["com.example.app9", "com.example.app8", "com.example.app7"])

        // Normalized score: top app (100) == 1.0, app1 (95) == 0.95
        XCTAssertEqual(report.slots[0].normalizedScore, 1.0, accuracy: 0.0001)
        XCTAssertEqual(report.slots[1].normalizedScore, 0.95, accuracy: 0.0001)

        // Runner-ups should be the 2 unslotted apps (app5, app6) in MFU order.
        XCTAssertEqual(report.runnerUps.map(\.bundleID), ["com.example.app5", "com.example.app6"])
    }

    func test_analyze_mfuOnlyAndMruOnlySourcesAndRunnerUps() {
        let records = makeSampleRecords()

        let mfuReport = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [],
            records: records,
            now: now
        )
        XCTAssertEqual(mfuReport.slots.map(\.source), [.mfu, .mfu, .mfu, .mfu])
        XCTAssertEqual(mfuReport.slots.compactMap(\.bundleID), ["com.example.app0", "com.example.app1", "com.example.app2", "com.example.app3"])
        XCTAssertEqual(mfuReport.runnerUps.first?.bundleID, "com.example.app4")
        XCTAssertEqual(mfuReport.runnerUps.count, 6)

        let mruReport = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mruOnly,
            pinnedBundleIDs: [],
            records: records,
            now: now
        )
        XCTAssertEqual(mruReport.slots.map(\.source), [.mru, .mru, .mru, .mru])
        XCTAssertEqual(mruReport.slots.compactMap(\.bundleID), ["com.example.app9", "com.example.app8", "com.example.app7", "com.example.app6"])
        // Runner-ups for MRU profile are ordered most-recent first (app5 next in line).
        XCTAssertEqual(mruReport.runnerUps.first?.bundleID, "com.example.app5")
        XCTAssertEqual(mruReport.runnerUps.count, 6)
    }

    func test_analyze_pinnedSlotsMatchAppDelegateWheelPlacement() {
        let records = makeSampleRecords()

        // Mirrors AppDelegate.refreshSlotsBody():
        // 8 slots, Balanced, pinning high-frequency app0 at slot 0.
        // Full 8-slot top-N = 5 MFU (app0..app4) + 3 MRU (app9, app8, app7).
        // Filtering out pinned app0 leaves 4 MFU (app1..app4) + 3 MRU (app9, app8, app7).
        let report8 = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app0", nil, nil, nil, nil, nil, nil, nil],
            records: records,
            now: now
        )
        let engine8 = HaloEngine(profile: .balanced, pinned: [])
        let freqApps8 = engine8.top(n: 8, from: records).filter { $0.bundleID != "com.example.app0" }
        XCTAssertEqual(report8.slots.count, 8)
        XCTAssertEqual(report8.slots[0].bundleID, "com.example.app0")
        XCTAssertEqual(report8.slots[0].source, .pinned)
        XCTAssertEqual(report8.slots.dropFirst().compactMap(\.bundleID), freqApps8.map(\.bundleID))
        XCTAssertEqual(report8.slots.dropFirst().prefix(4).map(\.source), Array(repeating: .mfu, count: 4))
        XCTAssertEqual(report8.slots.suffix(3).map(\.source), Array(repeating: .mru, count: 3))
        XCTAssertEqual(report8.mfuQuota, 5)
        XCTAssertEqual(report8.mruQuota, 3)

        // Positional pin at slot 3 stays at slot 3; untracked pin at slot 1 gets 0 activations.
        let positionalReport = UsageInsights.analyze(
            slotCount: 6,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [nil, "com.example.untracked", nil, "com.example.app8", nil, nil],
            records: records,
            now: now
        )
        let engine6 = HaloEngine(profile: .balanced, pinned: [])
        let freqApps6 = engine6.top(n: 6, from: records).filter {
            $0.bundleID != "com.example.untracked" && $0.bundleID != "com.example.app8"
        }
        XCTAssertEqual(positionalReport.slots[1].bundleID, "com.example.untracked")
        XCTAssertEqual(positionalReport.slots[1].source, .pinned)
        XCTAssertEqual(positionalReport.slots[1].activations7d, 0)
        XCTAssertNil(positionalReport.slots[1].lastUsed)
        XCTAssertEqual(positionalReport.slots[3].bundleID, "com.example.app8")
        XCTAssertEqual(positionalReport.slots[3].source, .pinned)
        XCTAssertEqual(positionalReport.slots[3].activations7d, 60)
        // Unpinned slots (0, 2, 4, 5) receive freqApps6 in order (up to 4 slots).
        let unpinnedSlots = [0, 2, 4, 5].compactMap { positionalReport.slots[$0].bundleID }
        XCTAssertEqual(unpinnedSlots, Array(freqApps6.prefix(4)).map(\.bundleID))
        XCTAssertFalse(positionalReport.runnerUps.contains { $0.bundleID == "com.example.app8" })
    }

    func test_analyze_unpinnedSparseRecordsMatchDynamicWheelSize() {
        let records = [
            UsageRecord(app: AppRef(bundleID: "com.apple.Safari", name: "Safari"), activations: 12, lastUsed: now.addingTimeInterval(-60)),
            UsageRecord(app: AppRef(bundleID: "com.apple.Finder", name: "Finder"), activations: 8, lastUsed: now.addingTimeInterval(-120)),
        ]
        let report = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            records: records,
            now: now
        )
        // Matches AppDelegate: no pins -> displayN = max(1, min(2 + 1, 8)) = 3 (2 apps + 1 empty "+").
        XCTAssertEqual(report.slots.count, 3)
        XCTAssertEqual(report.slots[0].bundleID, "com.apple.Safari")
        XCTAssertEqual(report.slots[1].bundleID, "com.apple.Finder")
        XCTAssertEqual(report.slots[2].source, .empty)
        XCTAssertNil(report.slots[2].bundleID)

        // Zero records with no pins -> single "+" slot.
        let emptyReport = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: [],
            now: now
        )
        XCTAssertEqual(emptyReport.slots.count, 1)
        XCTAssertEqual(emptyReport.slots[0].source, .empty)
    }

    func test_analyze_emptySlotsAndWindowFilteringAndCanonicalisation() {
        let staleDate = now.addingTimeInterval(-(UsageStore.windowSeconds + 60))
        let records: [UsageRecord] = [
            // Duplicate bundleID under two localized names -> should collapse to 1 app with 15 activations.
            UsageRecord(app: AppRef(bundleID: "com.apple.iCal", name: "Calendar"), activations: 5, lastUsed: now.addingTimeInterval(-3600)),
            UsageRecord(app: AppRef(bundleID: "com.apple.iCal", name: "日历"), activations: 10, lastUsed: now.addingTimeInterval(-600)),
            // Stale record outside 7-day window -> excluded.
            UsageRecord(app: AppRef(bundleID: "com.example.old", name: "OldApp"), activations: 99, lastUsed: staleDate),
        ]

        let report = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [nil, "com.apple.Safari", nil, nil],
            records: records,
            now: now
        )

        XCTAssertEqual(report.trackedAppCount, 1)
        XCTAssertEqual(report.totalActivations7d, 15)
        XCTAssertEqual(report.slots[0].bundleID, "com.apple.iCal")
        XCTAssertEqual(report.slots[0].appName, "日历")
        XCTAssertEqual(report.slots[0].activations7d, 15)
        XCTAssertEqual(report.slots[0].source, .mfu)
        XCTAssertEqual(report.slots[1].bundleID, "com.apple.Safari")
        XCTAssertEqual(report.slots[1].source, .pinned)
        XCTAssertEqual(report.slots[2].source, .empty)
        XCTAssertNil(report.slots[2].bundleID)
        XCTAssertEqual(report.slots[3].source, .empty)
        XCTAssertTrue(report.runnerUps.isEmpty)
    }

    func test_analyze_spatialMemoryMode_keepsOnlyPinsAndPreservesRunnerUps() {
        let records = makeSampleRecords()
        let report = UsageInsights.analyze(
            slotCount: 6,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app2", nil, "com.example.untracked", nil, nil, nil],
            records: records,
            now: now,
            spatialMemoryMode: true,
            displayName: { $0 == "com.example.untracked" ? "Untracked" : nil }
        )

        XCTAssertEqual(report.slotCount, 6)
        XCTAssertEqual(report.mfuQuota, 0)
        XCTAssertEqual(report.mruQuota, 0)
        XCTAssertEqual(report.slots.count, 6)
        XCTAssertEqual(report.slots[0].bundleID, "com.example.app2")
        XCTAssertEqual(report.slots[0].source, .pinned)
        XCTAssertEqual(report.slots[2].bundleID, "com.example.untracked")
        XCTAssertEqual(report.slots[2].appName, "Untracked")
        XCTAssertEqual(report.slots[2].source, .pinned)
        for emptyIdx in [1, 3, 4, 5] {
            XCTAssertEqual(report.slots[emptyIdx].source, .empty)
            XCTAssertNil(report.slots[emptyIdx].bundleID)
        }
        // All 9 unpinned 7-day tracked apps remain in runnerUps.
        XCTAssertEqual(report.runnerUps.count, 9)
        XCTAssertFalse(report.runnerUps.contains { $0.bundleID == "com.example.app2" })
        XCTAssertEqual(report.runnerUps.first?.bundleID, "com.example.app0")
    }

    func test_analyze_runningDockApps_dedupsFiltersCapsAndExcludesFromRunnerUps() {
        let records = makeSampleRecords()
        let running = [
            "com.apple.dock",          // blocklisted
            "com.example.app3",        // tracked
            "com.example.app3",        // duplicate
            "com.example.freshDock",   // untracked
        ]
        // Unpinned runningDockApps: dynamic slots for open Dock apps only.
        let unpinnedReport = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: running,
            spatialMemoryMode: true,   // ignored in .runningDockApps
            displayName: { $0 == "com.example.freshDock" ? "FreshDock" : nil }
        )

        XCTAssertEqual(unpinnedReport.mfuQuota, 0)
        XCTAssertEqual(unpinnedReport.mruQuota, 0)
        XCTAssertEqual(unpinnedReport.slotCount, 2)
        XCTAssertEqual(unpinnedReport.slots.map(\.bundleID), ["com.example.app3", "com.example.freshDock"])
        XCTAssertEqual(unpinnedReport.slots.map(\.source), [.openApp, .openApp])
        XCTAssertEqual(unpinnedReport.slots[0].activations7d, 85)
        XCTAssertEqual(unpinnedReport.slots[1].appName, "FreshDock")
        XCTAssertEqual(unpinnedReport.slots[1].activations7d, 0)
        XCTAssertEqual(unpinnedReport.runnerUps.count, 9)
        XCTAssertFalse(unpinnedReport.runnerUps.contains { $0.bundleID == "com.example.app3" })

        // Pinned runningDockApps mirrors WheelSlotResolver: pins lock their indices,
        // unpinned slots fill from open apps (deduped against pins), overflow appends.
        let pinnedReport = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app0", nil, "com.example.app3", nil],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.example.app3", "com.example.freshDock", "com.example.app1", "com.example.app2"],
            displayName: { $0 == "com.example.freshDock" ? "FreshDock" : nil }
        )
        XCTAssertEqual(pinnedReport.slotCount, 5) // 4 configured + 1 overflow open app
        XCTAssertEqual(
            pinnedReport.slots.map(\.bundleID),
            ["com.example.app0", "com.example.freshDock", "com.example.app3", "com.example.app1", "com.example.app2"]
        )
        XCTAssertEqual(pinnedReport.slots.map(\.source), [.pinned, .openApp, .pinned, .openApp, .openApp])
        XCTAssertEqual(pinnedReport.runnerUps.count, 6) // 10 tracked - 4 displayed tracked

        // Empty running list with no pins yields a single empty placeholder slot.
        let emptyOpen = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.apple.dock"]
        )
        XCTAssertEqual(emptyOpen.slotCount, 1)
        XCTAssertEqual(emptyOpen.slots.map(\.source), [.empty])
        XCTAssertEqual(emptyOpen.runnerUps.count, 10)
    }

    func test_analyze_duplicateBundleIDsWithEqualTimestamps_isPermutationInvariant() {
        let sameTime = now.addingTimeInterval(-300)
        let dupA = UsageRecord(app: AppRef(bundleID: "com.apple.iCal", name: "Calendar"), activations: 4, lastUsed: sameTime)
        let dupB = UsageRecord(app: AppRef(bundleID: "com.apple.iCal", name: "日历"), activations: 6, lastUsed: sameTime)
        let runnerDupA = UsageRecord(app: AppRef(bundleID: "com.example.runner", name: "Runner A"), activations: 1, lastUsed: sameTime)
        let runnerDupB = UsageRecord(app: AppRef(bundleID: "com.example.runner", name: "Runner Z"), activations: 2, lastUsed: sameTime)
        let tiedPeerA = UsageRecord(app: AppRef(bundleID: "com.example.alpha", name: "Alpha"), activations: 10, lastUsed: sameTime)
        let tiedPeerB = UsageRecord(app: AppRef(bundleID: "com.example.omega", name: "Omega"), activations: 10, lastUsed: sameTime)
        let extraA = UsageRecord(app: AppRef(bundleID: "com.example.mid1", name: "Mid1"), activations: 5, lastUsed: sameTime)
        let extraB = UsageRecord(app: AppRef(bundleID: "com.example.mid2", name: "Mid2"), activations: 5, lastUsed: sameTime)

        let order1 = [dupA, dupB, tiedPeerB, extraB, runnerDupA, runnerDupB, tiedPeerA, extraA]
        let order2 = [runnerDupB, extraA, dupB, tiedPeerA, dupA, extraB, runnerDupA, tiedPeerB]

        for profile in FrequencyProfile.allCases {
            let report1 = UsageInsights.analyze(
                slotCount: 4,
                frequencyProfile: profile,
                pinnedBundleIDs: [],
                records: order1,
                now: now
            )
            let report2 = UsageInsights.analyze(
                slotCount: 4,
                frequencyProfile: profile,
                pinnedBundleIDs: [],
                records: order2,
                now: now
            )

            XCTAssertEqual(report1, report2, "Report must be permutation-invariant for profile=\(profile)")
            XCTAssertEqual(report1.trackedAppCount, 6)
            XCTAssertEqual(report1.totalActivations7d, 43)

            let calSlot = report1.slots.first { $0.bundleID == "com.apple.iCal" }
            XCTAssertEqual(calSlot?.appName, max(dupA.app.name, dupB.app.name))
            XCTAssertEqual(calSlot?.activations7d, 10)

            let runner = report1.runnerUps.first { $0.bundleID == "com.example.runner" }
            XCTAssertEqual(runner?.appName, "Runner Z")
            XCTAssertEqual(runner?.activations7d, 3)

            // Verify HaloEngine parity with canonicalised duplicate records.
            let engineTop = HaloEngine(profile: profile).top(n: 4, from: order1)
            XCTAssertEqual(report1.slots.compactMap(\.bundleID), engineTop.map(\.bundleID))
            XCTAssertEqual(report1.slots.compactMap(\.appName), engineTop.map(\.name))
        }

        // Also verify spatialMemoryMode and runningDockApps are permutation-invariant.
        let spatial1 = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.apple.iCal", nil, nil, nil],
            records: order1,
            now: now,
            spatialMemoryMode: true
        )
        let spatial2 = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.apple.iCal", nil, nil, nil],
            records: order2,
            now: now,
            spatialMemoryMode: true
        )
        XCTAssertEqual(spatial1, spatial2)
        XCTAssertEqual(spatial1.slots[0].appName, max(dupA.app.name, dupB.app.name))

        let open1 = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: order1,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.apple.iCal"]
        )
        let open2 = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: order2,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.apple.iCal"]
        )
        XCTAssertEqual(open1, open2)
        XCTAssertEqual(open1.slots[0].appName, max(dupA.app.name, dupB.app.name))
    }

    func test_analyze_consultsDisplayNameWhenRecordCarriesBundleIDPlaceholder() {
        let records: [UsageRecord] = [
            // Pinned app whose record stores its bundleID as a placeholder name.
            UsageRecord(
                app: AppRef(bundleID: "com.example.pinnedPlaceholder", name: "com.example.pinnedPlaceholder"),
                activations: 50,
                lastUsed: now.addingTimeInterval(-60)
            ),
            // Auto-filled app whose record stores its bundleID as a placeholder name.
            UsageRecord(
                app: AppRef(bundleID: "com.example.autoPlaceholder", name: "com.example.autoPlaceholder"),
                activations: 40,
                lastUsed: now.addingTimeInterval(-120)
            ),
            // Auto-filled app whose record has a whitespace-only name.
            UsageRecord(
                app: AppRef(bundleID: "com.example.autoBlank", name: "   \n\t "),
                activations: 35,
                lastUsed: now.addingTimeInterval(-180)
            ),
            // Auto-filled app with a real display name that must be preserved over displayName(_:).
            UsageRecord(
                app: AppRef(bundleID: "com.example.realName", name: "Stored Real Name"),
                activations: 30,
                lastUsed: now.addingTimeInterval(-240)
            ),
            // Runner-up with bundleID placeholder that resolves via displayName(_:).
            UsageRecord(
                app: AppRef(bundleID: "com.example.runnerPlaceholder", name: "com.example.runnerPlaceholder"),
                activations: 20,
                lastUsed: now.addingTimeInterval(-300)
            ),
            // Runner-up with whitespace name where displayName(_:) returns whitespace -> falls back to bundleID.
            UsageRecord(
                app: AppRef(bundleID: "com.example.runnerNoFallback", name: "   "),
                activations: 10,
                lastUsed: now.addingTimeInterval(-360)
            ),
            // Runner-up with bundleID placeholder where displayName(_:) returns nil -> falls back to bundleID.
            UsageRecord(
                app: AppRef(bundleID: "com.example.runnerNilFallback", name: "com.example.runnerNilFallback"),
                activations: 5,
                lastUsed: now.addingTimeInterval(-420)
            ),
        ]

        let lookup: (String) -> String? = { id in
            switch id {
            case "com.example.pinnedPlaceholder": return "  Pinned Display  "
            case "com.example.autoPlaceholder": return "Auto Display"
            case "com.example.autoBlank": return "\tBlank Resolved\n"
            case "com.example.realName": return "Should Not Override"
            case "com.example.runnerPlaceholder": return "  Runner Display "
            case "com.example.runnerNoFallback": return "   "
            case "com.example.untrackedWhitespace": return "   "
            case "com.example.untrackedResolved": return "  Untracked Resolved  "
            default: return nil
            }
        }

        // 1. Standard .usageAndPins mode: pinned slot + auto-filled slots + runnerUps + untracked pins.
        let standard = UsageInsights.analyze(
            slotCount: 6,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [
                "com.example.pinnedPlaceholder",
                "com.example.untrackedNil",
                "com.example.untrackedWhitespace",
                nil,
                nil,
                nil,
            ],
            records: records,
            now: now,
            displayName: lookup
        )
        XCTAssertEqual(standard.slots[0].appName, "Pinned Display")
        XCTAssertNil(standard.slots[1].appName, "Untracked pinned slot with nil displayName must remain nil")
        XCTAssertNil(standard.slots[2].appName, "Untracked pinned slot with whitespace displayName must remain nil")
        XCTAssertEqual(standard.slots[3].bundleID, "com.example.autoPlaceholder")
        XCTAssertEqual(standard.slots[3].appName, "Auto Display")
        XCTAssertEqual(standard.slots[4].bundleID, "com.example.autoBlank")
        XCTAssertEqual(standard.slots[4].appName, "Blank Resolved")
        XCTAssertEqual(standard.slots[5].bundleID, "com.example.realName")
        XCTAssertEqual(standard.slots[5].appName, "Stored Real Name")

        let standardRunners = Dictionary(uniqueKeysWithValues: standard.runnerUps.map { ($0.bundleID, $0.appName) })
        XCTAssertEqual(standardRunners["com.example.runnerPlaceholder"], "Runner Display")
        XCTAssertEqual(standardRunners["com.example.runnerNoFallback"], "com.example.runnerNoFallback")
        XCTAssertEqual(standardRunners["com.example.runnerNilFallback"], "com.example.runnerNilFallback")

        // 2. Spatial Memory Mode: pinned slots + runnerUps.
        let spatial = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [
                "com.example.pinnedPlaceholder",
                "com.example.untrackedResolved",
                "com.example.untrackedWhitespace",
                "com.example.untrackedNil",
            ],
            records: records,
            now: now,
            spatialMemoryMode: true,
            displayName: lookup
        )
        XCTAssertEqual(spatial.slots[0].appName, "Pinned Display")
        XCTAssertEqual(spatial.slots[1].appName, "Untracked Resolved")
        XCTAssertNil(spatial.slots[2].appName)
        XCTAssertNil(spatial.slots[3].appName)

        let spatialRunners = Dictionary(uniqueKeysWithValues: spatial.runnerUps.map { ($0.bundleID, $0.appName) })
        XCTAssertEqual(spatialRunners["com.example.autoPlaceholder"], "Auto Display")
        XCTAssertEqual(spatialRunners["com.example.autoBlank"], "Blank Resolved")
        XCTAssertEqual(spatialRunners["com.example.realName"], "Stored Real Name")
        XCTAssertEqual(spatialRunners["com.example.runnerPlaceholder"], "Runner Display")
        XCTAssertEqual(spatialRunners["com.example.runnerNoFallback"], "com.example.runnerNoFallback")
        XCTAssertEqual(spatialRunners["com.example.runnerNilFallback"], "com.example.runnerNilFallback")

        // 3. .runningDockApps mode: pinned slot + open slots + runnerUps.
        let runningDock = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: ["com.example.pinnedPlaceholder", nil, nil, nil],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: [
                "com.example.autoPlaceholder",
                "com.example.autoBlank",
                "com.example.untrackedWhitespace",
                "com.example.realName",
            ],
            displayName: lookup
        )
        let dockSlots = Dictionary(uniqueKeysWithValues: runningDock.slots.compactMap { slot in
            slot.bundleID.map { ($0, slot.appName) }
        })
        XCTAssertEqual(dockSlots["com.example.pinnedPlaceholder"] ?? nil, "Pinned Display")
        XCTAssertEqual(dockSlots["com.example.autoPlaceholder"] ?? nil, "Auto Display")
        XCTAssertEqual(dockSlots["com.example.autoBlank"] ?? nil, "Blank Resolved")
        XCTAssertEqual(dockSlots["com.example.untrackedWhitespace"] ?? nil, "com.example.untrackedWhitespace")
        XCTAssertEqual(dockSlots["com.example.realName"] ?? nil, "Stored Real Name")

        let dockRunners = Dictionary(uniqueKeysWithValues: runningDock.runnerUps.map { ($0.bundleID, $0.appName) })
        XCTAssertEqual(dockRunners["com.example.runnerPlaceholder"], "Runner Display")
        XCTAssertEqual(dockRunners["com.example.runnerNoFallback"], "com.example.runnerNoFallback")
        XCTAssertEqual(dockRunners["com.example.runnerNilFallback"], "com.example.runnerNilFallback")
    }

    func test_analyze_pinnedSlotsNeverLeakRawOrPaddedBundleIDPlaceholder() {
        let records: [UsageRecord] = [
            // Pinned app: raw bundleID placeholder in record, displayName returns nil.
            UsageRecord(
                app: AppRef(bundleID: "com.example.pinnedRawNil", name: "com.example.pinnedRawNil"),
                activations: 90,
                lastUsed: now.addingTimeInterval(-60)
            ),
            // Pinned app: whitespace-padded bundleID placeholder in record, displayName returns whitespace.
            UsageRecord(
                app: AppRef(bundleID: " com.example.pinnedPaddedBlank\n", name: "  com.example.pinnedPaddedBlank\t "),
                activations: 80,
                lastUsed: now.addingTimeInterval(-120)
            ),
            // Pinned app: raw bundleID in record, displayName echoes padded bundleID.
            UsageRecord(
                app: AppRef(bundleID: "com.example.pinnedEcho", name: "com.example.pinnedEcho"),
                activations: 70,
                lastUsed: now.addingTimeInterval(-180)
            ),
            // Pinned app: padded bundleID in record, displayName returns trimmed real name.
            UsageRecord(
                app: AppRef(bundleID: "com.example.pinnedResolved", name: " com.example.pinnedResolved "),
                activations: 60,
                lastUsed: now.addingTimeInterval(-240)
            ),
            // Auto-filled app: padded bundleID in record, displayName echoes raw bundleID -> falls back to normalized bundleID.
            UsageRecord(
                app: AppRef(bundleID: " com.example.autoEcho ", name: "  com.example.autoEcho\n"),
                activations: 50,
                lastUsed: now.addingTimeInterval(-300)
            ),
            // Auto-filled app: real name with surrounding whitespace -> trimmed.
            UsageRecord(
                app: AppRef(bundleID: "com.example.autoReal", name: "  Auto Real Name  "),
                activations: 40,
                lastUsed: now.addingTimeInterval(-360)
            ),
            // Runner-up: padded bundleID in record, displayName echoes padded bundleID -> falls back to normalized bundleID.
            UsageRecord(
                app: AppRef(bundleID: "com.example.runnerEcho", name: "\tcom.example.runnerEcho "),
                activations: 30,
                lastUsed: now.addingTimeInterval(-420)
            ),
        ]

        let lookup: (String) -> String? = { id in
            switch id {
            case "com.example.pinnedRawNil": return nil
            case "com.example.pinnedPaddedBlank": return " \t\n "
            case "com.example.pinnedEcho": return "  com.example.pinnedEcho  "
            case "com.example.pinnedResolved": return "  Resolved Pin  "
            case "com.example.autoEcho": return "com.example.autoEcho"
            case "com.example.runnerEcho": return "\ncom.example.runnerEcho "
            case "com.example.openEcho": return "  com.example.openEcho "
            default: return nil
            }
        }

        // 1. Standard .usageAndPins: pinned slots never leak bundleID placeholders; auto-filled & runnerUps still fall back.
        let standard = UsageInsights.analyze(
            slotCount: 6,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [
                "com.example.pinnedRawNil",
                "com.example.pinnedPaddedBlank",
                "com.example.pinnedEcho",
                "com.example.pinnedResolved",
                nil,
                nil,
            ],
            records: records,
            now: now,
            displayName: lookup
        )
        XCTAssertNil(standard.slots[0].appName)
        XCTAssertNil(standard.slots[1].appName)
        XCTAssertNil(standard.slots[2].appName)
        XCTAssertEqual(standard.slots[3].appName, "Resolved Pin")
        XCTAssertEqual(standard.slots[4].bundleID, "com.example.autoEcho")
        XCTAssertEqual(standard.slots[4].appName, "com.example.autoEcho")
        XCTAssertEqual(standard.slots[5].bundleID, "com.example.autoReal")
        XCTAssertEqual(standard.slots[5].appName, "Auto Real Name")
        XCTAssertEqual(standard.runnerUps.map(\.bundleID), ["com.example.runnerEcho"])
        XCTAssertEqual(standard.runnerUps.first?.appName, "com.example.runnerEcho")

        // 2. Spatial Memory Mode: pinned slots never leak bundleID placeholders; runnerUps still fall back.
        let spatial = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [
                "com.example.pinnedRawNil",
                "com.example.pinnedPaddedBlank",
                "com.example.pinnedEcho",
                "com.example.pinnedResolved",
            ],
            records: records,
            now: now,
            spatialMemoryMode: true,
            displayName: lookup
        )
        XCTAssertNil(spatial.slots[0].appName)
        XCTAssertNil(spatial.slots[1].appName)
        XCTAssertNil(spatial.slots[2].appName)
        XCTAssertEqual(spatial.slots[3].appName, "Resolved Pin")
        let spatialRunners = Dictionary(uniqueKeysWithValues: spatial.runnerUps.map { ($0.bundleID, $0.appName) })
        XCTAssertEqual(spatialRunners["com.example.autoEcho"], "com.example.autoEcho")
        XCTAssertEqual(spatialRunners["com.example.autoReal"], "Auto Real Name")
        XCTAssertEqual(spatialRunners["com.example.runnerEcho"], "com.example.runnerEcho")

        // 3. .runningDockApps: slots and runnerUps continue to fall back to normalized bundleID.
        let runningDock = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: ["com.example.pinnedEcho", nil, nil, nil],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.example.autoEcho", "com.example.openEcho", "com.example.autoReal"],
            displayName: lookup
        )
        let dockSlots = Dictionary(uniqueKeysWithValues: runningDock.slots.compactMap { slot in
            slot.bundleID.map { ($0, slot.appName) }
        })
        XCTAssertEqual(dockSlots["com.example.pinnedEcho"] ?? nil, "com.example.pinnedEcho")
        XCTAssertEqual(dockSlots["com.example.autoEcho"] ?? nil, "com.example.autoEcho")
        XCTAssertEqual(dockSlots["com.example.openEcho"] ?? nil, "com.example.openEcho")
        XCTAssertEqual(dockSlots["com.example.autoReal"] ?? nil, "Auto Real Name")
        let dockRunners = Dictionary(uniqueKeysWithValues: runningDock.runnerUps.map { ($0.bundleID, $0.appName) })
        XCTAssertEqual(dockRunners["com.example.pinnedRawNil"], "com.example.pinnedRawNil")
        XCTAssertEqual(dockRunners["com.example.pinnedPaddedBlank"], "com.example.pinnedPaddedBlank")
        XCTAssertEqual(dockRunners["com.example.pinnedResolved"], "Resolved Pin")
        XCTAssertEqual(dockRunners["com.example.runnerEcho"], "com.example.runnerEcho")
    }

    // MARK: - DiagnosticLogParser

    func test_parser_normalAndMultiWordMessages() {
        let text = """
        2026-06-15T08:30:00.123Z [INFO ] [lifecycle] Halo started cleanly (v1.3.0)
        2026-06-15T08:30:01.456Z [DEBUG] [hotkey] Bound [⌘⌥Space] -> summon wheel
        2026-06-15T08:30:02Z [ERROR] [switcher] Failed to activate com.example.App: code 42
        """

        let entries = DiagnosticLogParser.parse(text)

        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].level, .info)
        XCTAssertEqual(entries[0].category, "lifecycle")
        XCTAssertEqual(entries[0].message, "Halo started cleanly (v1.3.0)")
        XCTAssertNotNil(entries[0].timestamp)

        XCTAssertEqual(entries[1].level, .debug)
        XCTAssertEqual(entries[1].category, "hotkey")
        XCTAssertEqual(entries[1].message, "Bound [⌘⌥Space] -> summon wheel")

        XCTAssertEqual(entries[2].level, .error)
        XCTAssertEqual(entries[2].category, "switcher")
        XCTAssertEqual(entries[2].message, "Failed to activate com.example.App: code 42")
        XCTAssertNotNil(entries[2].timestamp)
    }

    func test_parser_handlesMalformedAndContinuationLines() {
        let text = """
        ===== Halo diagnostic banner =====
        2026-06-15T08:30:00.100Z [ERROR] [switcher] Activation failed:
          reason: application not responding
          bundle: com.example.Broken
        2026-06-15T08:30:05.200Z [INFO ] [summon] Wheel dismissed
        """

        let entries = DiagnosticLogParser.parse(text)

        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].level, .unknown)
        XCTAssertNil(entries[0].timestamp)
        XCTAssertEqual(entries[0].message, "===== Halo diagnostic banner =====")

        XCTAssertEqual(entries[1].level, .error)
        XCTAssertEqual(entries[1].category, "switcher")
        XCTAssertEqual(
            entries[1].message,
            "Activation failed:\n  reason: application not responding\n  bundle: com.example.Broken"
        )
        XCTAssertTrue(entries[1].rawLine.contains("bundle: com.example.Broken"))

        XCTAssertEqual(entries[2].level, .info)
        XCTAssertEqual(entries[2].category, "summon")
        XCTAssertEqual(entries[2].message, "Wheel dismissed")
    }

    func test_parser_filtersByCategoryLevelAndSearchText() {
        let text = """
        2026-06-15T08:30:00.001Z [DEBUG] [perf] refreshSlots took 1.2ms
        2026-06-15T08:30:00.002Z [INFO ] [hotkey] Registered double-tap Command
        2026-06-15T08:30:00.003Z [ERROR] [hotkey] Carbon registration failed (-50)
        2026-06-15T08:30:00.004Z [INFO ] [settings] Profile switched to Work
        2026-06-15T08:30:00.005Z [ERROR] [switcher] Switcher timeout for Safari
        """
        let entries = DiagnosticLogParser.parse(text)

        // Category filter
        let hotkeyOnly = DiagnosticLogParser.filter(entries, category: "hotkey")
        XCTAssertEqual(hotkeyOnly.count, 2)

        // Minimum level INFO+
        let infoPlus = DiagnosticLogParser.filter(entries, minimumLevel: .info)
        XCTAssertEqual(infoPlus.count, 4)

        // Minimum level ERROR
        let errorsOnly = DiagnosticLogParser.filter(entries, minimumLevel: .error)
        XCTAssertEqual(errorsOnly.count, 2)

        // Combined category + level + case-insensitive search
        let combined = DiagnosticLogParser.filter(
            entries,
            category: "hotkey",
            minimumLevel: .error,
            searchText: "carbon"
        )
        XCTAssertEqual(combined.count, 1)
        XCTAssertEqual(combined.first?.message, "Carbon registration failed (-50)")
    }

    func test_parser_tailLimitAndReadTailFromFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-parser-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let logURL = dir.appendingPathComponent("halo.log")
        let lines = (0..<25).map { idx in
            String(format: "2026-06-15T08:30:%02d.000Z [INFO ] [usage] event %d", idx, idx)
        }.joined(separator: "\n") + "\n"
        try lines.write(to: logURL, atomically: true, encoding: .utf8)

        let tail = DiagnosticLogParser.readTail(from: logURL, limit: 5, flush: false)
        XCTAssertEqual(tail.count, 5)
        XCTAssertEqual(tail.map(\.message), ["event 20", "event 21", "event 22", "event 23", "event 24"])

        XCTAssertTrue(DiagnosticLogParser.parse(lines, tailLimit: 0).isEmpty)
        XCTAssertTrue(DiagnosticLogParser.readTail(from: dir.appendingPathComponent("missing.log"), limit: 10, flush: false).isEmpty)
    }

    func test_parser_readTail_handlesLargeFileOverReadWindow() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-parser-large-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let logURL = dir.appendingPathComponent("halo.log")
        // Write > 600 KB so `readTail` exercises its seek-from-end path.
        let padding = String(repeating: "x", count: 180)
        let total = 3200
        let content = (0..<total).map { idx in
            "2026-06-15T08:30:00.000Z [INFO ] [perf] entry-\(idx) \(padding)"
        }.joined(separator: "\n") + "\n"
        try content.write(to: logURL, atomically: true, encoding: .utf8)

        let tail = DiagnosticLogParser.readTail(from: logURL, limit: 10, flush: false)
        XCTAssertEqual(tail.count, 10)
        XCTAssertTrue(tail.first?.message.hasPrefix("entry-3190 ") == true)
        XCTAssertTrue(tail.last?.message.hasPrefix("entry-3199 ") == true)

        // Long multi-line records whose total bytes exceed the initial 256 KB
        // chunk must expand backward until all requested entries are collected.
        let multiLogURL = dir.appendingPathComponent("multiline.log")
        let bigLine = String(repeating: "m", count: 1500)
        let multiContent = (0..<260).map { idx in
            "2026-06-15T08:30:00.000Z [INFO ] [switcher] multi-\(idx)\n  detail-1 \(bigLine)\n  detail-2 \(bigLine)"
        }.joined(separator: "\n") + "\n"
        try multiContent.write(to: multiLogURL, atomically: true, encoding: .utf8)

        let multiTail = DiagnosticLogParser.readTail(from: multiLogURL, limit: 200, flush: false)
        XCTAssertEqual(multiTail.count, 200)
        XCTAssertTrue(multiTail.first?.message.hasPrefix("multi-60\n") == true)
        XCTAssertTrue(multiTail.last?.message.hasPrefix("multi-259\n") == true)
    }

    func test_parser_readTail_utf8SafeAcrossMultiLineAndSingleLongLineBoundaries() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-parser-utf8-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Multi-line UTF-8 log with Chinese + emoji straddling the 256 KB tail boundary.
        let multiLineURL = dir.appendingPathComponent("utf8-multiline.log")
        let utf8Payload = String(repeating: "中文🚀", count: 25) // 25 * 10 = 250 UTF-8 bytes
        var rawLines = (0..<1200).map { idx in
            "2026-06-15T08:30:00.000Z [INFO ] [usage] entry-\(idx) \(utf8Payload)"
        }.joined(separator: "\n") + "\n"
        var rawData = Data(rawLines.utf8)
        let window256K = 256 * 1024
        XCTAssertGreaterThan(rawData.count, window256K)

        // Adjust leading ASCII padding so `rawData.count - window256K` lands squarely
        // on a UTF-8 continuation byte (0b10xxxxxx) inside a multi-byte glyph.
        var pad = 0
        while pad < 256 {
            let candidateOffset = rawData.count - window256K
            if (rawData[candidateOffset] & 0xC0) == 0x80 {
                break
            }
            rawLines = "a" + rawLines
            rawData = Data(rawLines.utf8)
            pad += 1
        }
        let multiCutOffset = rawData.count - window256K
        XCTAssertEqual(rawData[multiCutOffset] & 0xC0, 0x80, "Test setup must cut mid-UTF-8 sequence")
        try rawData.write(to: multiLineURL, options: .atomic)

        let multiTail = DiagnosticLogParser.readTail(from: multiLineURL, limit: 10, flush: false)
        XCTAssertEqual(multiTail.count, 10)
        XCTAssertTrue(multiTail.first?.message.hasPrefix("entry-1190 中文🚀") == true)
        XCTAssertTrue(multiTail.last?.message.hasPrefix("entry-1199 中文🚀") == true)
        for entry in multiTail {
            XCTAssertFalse(entry.message.contains("\u{FFFD}"), "Unexpected UTF-8 replacement char in message")
            XCTAssertFalse(entry.rawLine.contains("\u{FFFD}"), "Unexpected UTF-8 replacement char in rawLine")
        }

        // 2. Single very long multi-byte UTF-8 line (no newlines, > 5 MB maxWindowBytes)
        // straddling the 5 MB boundary mid-character -> skips orphan continuation bytes cleanly.
        let singleLineURL = dir.appendingPathComponent("utf8-singleline.log")
        let maxWindow = 5 * 1024 * 1024
        let rocketBytes: [UInt8] = [0xF0, 0x9F, 0x9A, 0x80] // "🚀" (4-byte UTF-8)
        let repeatCount = (maxWindow / 4) + 1 // 5,242,884 bytes
        var singleData = Data()
        singleData.reserveCapacity(repeatCount * 4 + 1)
        let block = Data((0..<1024).flatMap { _ in rocketBytes }) // 4096 bytes = 1024 rockets
        for _ in 0..<(repeatCount / 1024) {
            singleData.append(block)
        }
        for _ in 0..<(repeatCount % 1024) {
            singleData.append(contentsOf: rocketBytes)
        }
        singleData.append(0x7A) // trailing ASCII 'z' -> total = 5,242,885 bytes, offset = 5 (0x9F continuation byte)

        let singleCutOffset = singleData.count - maxWindow
        XCTAssertEqual(singleCutOffset, 5)
        XCTAssertEqual(singleData[singleCutOffset] & 0xC0, 0x80, "Test setup must land on orphan continuation byte")
        try singleData.write(to: singleLineURL, options: .atomic)

        let singleTail = DiagnosticLogParser.readTail(from: singleLineURL, limit: 1, flush: false)
        XCTAssertEqual(singleTail.count, 1)
        let line = try XCTUnwrap(singleTail.first?.message)
        XCTAssertFalse(line.contains("\u{FFFD}"), "Orphan continuation bytes must not produce U+FFFD")
        XCTAssertTrue(line.hasPrefix("🚀"))
        XCTAssertTrue(line.hasSuffix("🚀z"))
    }

    func test_parser_readTail_failsClosedOnSymlinksDanglingSymlinksAndFIFOs() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-parser-safety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let targetURL = dir.appendingPathComponent("target.log")
        let content = """
        2026-06-15T08:30:00.000Z [INFO ] [usage] line-0
        2026-06-15T08:30:01.000Z [INFO ] [usage] line-1
        2026-06-15T08:30:02.000Z [INFO ] [usage] line-2
        """
        try (content + "\n").write(to: targetURL, atomically: true, encoding: .utf8)

        let symlinkURL = dir.appendingPathComponent("symlink.log")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: targetURL)

        let danglingURL = dir.appendingPathComponent("dangling.log")
        try FileManager.default.createSymbolicLink(
            at: danglingURL,
            withDestinationURL: dir.appendingPathComponent("nonexistent.log")
        )

        let fifoURL = dir.appendingPathComponent("pipe.log")
        XCTAssertEqual(Darwin.mkfifo(fifoURL.path, 0o600), 0)

        let subdirURL = dir.appendingPathComponent("subdir", isDirectory: true)
        try FileManager.default.createDirectory(at: subdirURL, withIntermediateDirectories: true)

        XCTAssertTrue(DiagnosticLogParser.readTail(from: symlinkURL, limit: 10, flush: false).isEmpty)
        XCTAssertTrue(DiagnosticLogParser.readTail(from: danglingURL, limit: 10, flush: false).isEmpty)
        XCTAssertTrue(DiagnosticLogParser.readTail(from: fifoURL, limit: 10, flush: false).isEmpty)
        XCTAssertTrue(DiagnosticLogParser.readTail(from: subdirURL, limit: 10, flush: false).isEmpty)

        // Regular file preserves exact tail behavior.
        let regularTail = DiagnosticLogParser.readTail(from: targetURL, limit: 2, flush: false)
        XCTAssertEqual(regularTail.map(\.message), ["line-1", "line-2"])
    }

    func test_parser_categoriesAndDuplicatePinsDeduped() {
        let entries = DiagnosticLogParser.parse("""
        2026-06-15T08:30:00.000Z [INFO ] [customcat] hello
        2026-06-15T08:30:01.000Z [INFO ] [hotkey] world
        """)
        let categories = DiagnosticLogParser.categories(in: entries)
        XCTAssertTrue(categories.contains("hotkey"))
        XCTAssertEqual(categories.last, "customcat")

        let records = makeSampleRecords()
        let report = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: ["com.example.app9", "com.example.app9", nil, nil],
            records: records,
            now: now
        )
        let pinnedCount = report.slots.filter { $0.bundleID == "com.example.app9" }.count
        XCTAssertEqual(pinnedCount, 1)
        XCTAssertEqual(report.slots[0].source, .pinned)
        XCTAssertEqual(report.slots[1].source, .mfu)
    }

    func test_analyze_saturatesTotalActivationsOverflow_andIgnoresNonFiniteLastUsed() {
        let finiteRecent = now.addingTimeInterval(-60)
        let finiteOlder = now.addingTimeInterval(-3600)
        let posInf = Date(timeIntervalSinceReferenceDate: .infinity)
        let negInf = Date(timeIntervalSinceReferenceDate: -.infinity)
        let nanDate = Date(timeIntervalSinceReferenceDate: .nan)

        let overflowRecords: [UsageRecord] = [
            UsageRecord(app: AppRef(bundleID: "com.example.a", name: "A"), activations: Int.max - 5, lastUsed: finiteRecent),
            UsageRecord(app: AppRef(bundleID: "com.example.b", name: "B"), activations: 100, lastUsed: finiteOlder),
            UsageRecord(app: AppRef(bundleID: "com.example.c", name: "C"), activations: 50, lastUsed: posInf),
            UsageRecord(app: AppRef(bundleID: "com.example.neg", name: "NegInf"), activations: 50, lastUsed: negInf),
            UsageRecord(app: AppRef(bundleID: "com.example.d", name: "D"), activations: 50, lastUsed: finiteOlder),
            UsageRecord(app: AppRef(bundleID: "com.example.nan", name: "NaN"), activations: 50, lastUsed: nanDate),
        ]

        let report = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [],
            records: overflowRecords,
            now: now
        )
        XCTAssertEqual(report.totalActivations7d, Int.max)
        XCTAssertEqual(report.trackedAppCount, 3) // NaN, +inf, -inf lastUsed records are ignored
        XCTAssertEqual(
            report.slots.compactMap(\.bundleID),
            ["com.example.a", "com.example.b", "com.example.d"]
        )
        XCTAssertTrue(report.slots.allSatisfy {
            $0.normalizedScore.isFinite && (0...1).contains($0.normalizedScore)
                && $0.activationShare.isFinite && (0...1).contains($0.activationShare)
        })

        let mruReport = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mruOnly,
            pinnedBundleIDs: [],
            records: overflowRecords,
            now: now
        )
        XCTAssertEqual(mruReport.trackedAppCount, 3)
        XCTAssertEqual(
            mruReport.slots.compactMap(\.bundleID),
            ["com.example.a", "com.example.b", "com.example.d"]
        )
    }

    func test_analyze_guardsNonFiniteNow_acrossAllModes() {
        let liveRecent = Date().addingTimeInterval(-60)
        let records: [UsageRecord] = [
            UsageRecord(app: AppRef(bundleID: "com.example.live", name: "Live"), activations: 12, lastUsed: liveRecent),
            UsageRecord(app: AppRef(bundleID: "com.example.posinf", name: "PosInf"), activations: 99, lastUsed: Date(timeIntervalSinceReferenceDate: .infinity)),
            UsageRecord(app: AppRef(bundleID: "com.example.nan", name: "NaN"), activations: 99, lastUsed: Date(timeIntervalSinceReferenceDate: .nan)),
        ]

        for badNow in [
            Date(timeIntervalSinceReferenceDate: .nan),
            Date(timeIntervalSinceReferenceDate: .infinity),
            Date(timeIntervalSinceReferenceDate: -.infinity),
        ] {
            let before = Date()
            let standard = UsageInsights.analyze(
                slotCount: 4,
                frequencyProfile: .balanced,
                pinnedBundleIDs: [],
                records: records,
                now: badNow
            )
            let spatial = UsageInsights.analyze(
                slotCount: 4,
                frequencyProfile: .balanced,
                pinnedBundleIDs: ["com.example.live", nil, nil, nil],
                records: records,
                now: badNow,
                spatialMemoryMode: true
            )
            let running = UsageInsights.analyze(
                slotCount: 4,
                frequencyProfile: .balanced,
                pinnedBundleIDs: [],
                records: records,
                now: badNow,
                slotSource: .runningDockApps,
                runningBundleIDs: ["com.example.live"]
            )
            let after = Date()

            for report in [standard, spatial, running] {
                XCTAssertTrue(report.generatedAt.timeIntervalSinceReferenceDate.isFinite)
                XCTAssertGreaterThanOrEqual(report.generatedAt, before.addingTimeInterval(-1))
                XCTAssertLessThanOrEqual(report.generatedAt, after.addingTimeInterval(1))
                XCTAssertEqual(report.trackedAppCount, 1)
                XCTAssertEqual(report.totalActivations7d, 12)
                XCTAssertEqual(report.slots.compactMap(\.bundleID), ["com.example.live"])
            }
        }
    }

    func test_analyze_defaultBlocklistExcludesSystemBundlesAcrossAllModes() {
        let records: [UsageRecord] = [
            UsageRecord(app: AppRef(bundleID: "com.apple.Spotlight", name: "Spotlight"), activations: 500, lastUsed: now.addingTimeInterval(-10)),
            UsageRecord(app: AppRef(bundleID: "com.apple.dock", name: "Dock"), activations: 300, lastUsed: now.addingTimeInterval(-20)),
            UsageRecord(app: AppRef(bundleID: "  com.apple.loginwindow  ", name: "loginwindow"), activations: 200, lastUsed: now.addingTimeInterval(-30)),
            UsageRecord(app: AppRef(bundleID: "   ", name: "Blank"), activations: 999, lastUsed: now.addingTimeInterval(-5)),
            UsageRecord(app: AppRef(bundleID: "com.example.alpha", name: "Alpha"), activations: 40, lastUsed: now.addingTimeInterval(-60)),
            UsageRecord(app: AppRef(bundleID: "com.example.beta", name: "Beta"), activations: 20, lastUsed: now.addingTimeInterval(-120)),
            UsageRecord(app: AppRef(bundleID: "com.example.gamma", name: "Gamma"), activations: 10, lastUsed: now.addingTimeInterval(-180)),
            UsageRecord(app: AppRef(bundleID: "com.example.delta", name: "Delta"), activations: 5, lastUsed: now.addingTimeInterval(-240)),
            UsageRecord(app: AppRef(bundleID: "com.example.epsilon", name: "Epsilon"), activations: 2, lastUsed: now.addingTimeInterval(-300)),
        ]
        let blockedIDs: Set<String> = ["com.apple.Spotlight", "com.apple.dock", "com.apple.loginwindow"]

        // 1. Standard .usageAndPins mode (4 slots -> 4 slotted + 1 runner-up)
        let standard = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [],
            records: records,
            now: now
        )
        XCTAssertEqual(standard.trackedAppCount, 5)
        XCTAssertEqual(standard.totalActivations7d, 77)
        XCTAssertEqual(
            standard.slots.compactMap(\.bundleID),
            ["com.example.alpha", "com.example.beta", "com.example.gamma", "com.example.delta"]
        )
        XCTAssertEqual(standard.runnerUps.map(\.bundleID), ["com.example.epsilon"])
        // maxActivations must come from Alpha (40), NOT Spotlight (500).
        XCTAssertEqual(standard.slots[0].normalizedScore, 1.0, accuracy: 0.0001)
        XCTAssertEqual(standard.slots[1].normalizedScore, 0.5, accuracy: 0.0001)
        XCTAssertTrue(Set(standard.slots.compactMap(\.bundleID)).isDisjoint(with: blockedIDs))
        XCTAssertTrue(Set(standard.runnerUps.map(\.bundleID)).isDisjoint(with: blockedIDs))

        // 2. .runningDockApps mode
        let running = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.apple.Spotlight", "com.apple.dock", "com.apple.loginwindow", "com.example.alpha"]
        )
        XCTAssertEqual(running.trackedAppCount, 5)
        XCTAssertEqual(running.totalActivations7d, 77)
        XCTAssertEqual(running.slots.compactMap(\.bundleID), ["com.example.alpha"])
        XCTAssertEqual(running.slots[0].normalizedScore, 1.0, accuracy: 0.0001)
        XCTAssertEqual(running.runnerUps.map(\.bundleID), ["com.example.beta", "com.example.gamma", "com.example.delta", "com.example.epsilon"])
        XCTAssertTrue(Set(running.runnerUps.map(\.bundleID)).isDisjoint(with: blockedIDs))

        // 3. spatialMemoryMode
        let spatial = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: ["com.example.alpha", nil, nil, nil],
            records: records,
            now: now,
            spatialMemoryMode: true
        )
        XCTAssertEqual(spatial.trackedAppCount, 5)
        XCTAssertEqual(spatial.totalActivations7d, 77)
        XCTAssertEqual(spatial.slots.compactMap(\.bundleID), ["com.example.alpha"])
        XCTAssertEqual(spatial.slots[0].normalizedScore, 1.0, accuracy: 0.0001)
        XCTAssertEqual(spatial.runnerUps.map(\.bundleID), ["com.example.beta", "com.example.gamma", "com.example.delta", "com.example.epsilon"])
        XCTAssertTrue(Set(spatial.runnerUps.map(\.bundleID)).isDisjoint(with: blockedIDs))
    }

    func test_analyze_explicitEmptyBlocklistAllowsSystemBundlesConsistently() {
        let records: [UsageRecord] = [
            UsageRecord(app: AppRef(bundleID: "com.apple.Spotlight", name: "Spotlight"), activations: 100, lastUsed: now.addingTimeInterval(-10)),
            UsageRecord(app: AppRef(bundleID: "com.apple.dock", name: "Dock"), activations: 50, lastUsed: now.addingTimeInterval(-20)),
            UsageRecord(app: AppRef(bundleID: "com.apple.loginwindow", name: "loginwindow"), activations: 25, lastUsed: now.addingTimeInterval(-30)),
            UsageRecord(app: AppRef(bundleID: "com.example.alpha", name: "Alpha"), activations: 10, lastUsed: now.addingTimeInterval(-60)),
        ]

        let standard = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [],
            records: records,
            now: now,
            blocklist: []
        )
        XCTAssertEqual(standard.trackedAppCount, 4)
        XCTAssertEqual(standard.totalActivations7d, 185)
        XCTAssertEqual(
            standard.slots.compactMap(\.bundleID),
            ["com.apple.Spotlight", "com.apple.dock", "com.apple.loginwindow", "com.example.alpha"]
        )
        XCTAssertEqual(standard.slots[0].normalizedScore, 1.0, accuracy: 0.0001)
        XCTAssertEqual(standard.slots[3].normalizedScore, 0.1, accuracy: 0.0001)

        let running = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.apple.dock", "com.apple.Spotlight"],
            blocklist: []
        )
        XCTAssertEqual(running.trackedAppCount, 4)
        XCTAssertEqual(running.totalActivations7d, 185)
        XCTAssertEqual(running.slots.compactMap(\.bundleID), ["com.apple.dock", "com.apple.Spotlight"])
        XCTAssertEqual(running.runnerUps.map(\.bundleID), ["com.apple.loginwindow", "com.example.alpha"])
    }

    func test_allSlotsPinned_reflectsSlotSourcesAcrossModes() {
        let records = makeSampleRecords()

        // Fully pinned .usageAndPins wheel: allSlotsPinned is true while quotas stay unchanged.
        let fullyPinned = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [
                "com.example.app0",
                "com.example.app1",
                "com.example.app2",
                "com.example.app3",
            ],
            records: records,
            now: now
        )
        XCTAssertTrue(fullyPinned.allSlotsPinned)
        XCTAssertEqual(fullyPinned.mfuQuota + fullyPinned.mruQuota, 4)

        // Partially pinned .usageAndPins wheel -> false.
        let partiallyPinned = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app0", nil, "com.example.app2", nil],
            records: records,
            now: now
        )
        XCTAssertFalse(partiallyPinned.allSlotsPinned)

        // Unpinned .usageAndPins wheel (with records and without records) -> false.
        let unpinned = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: records,
            now: now
        )
        XCTAssertFalse(unpinned.allSlotsPinned)

        let unpinnedEmpty = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: [],
            now: now
        )
        XCTAssertFalse(unpinnedEmpty.allSlotsPinned)

        // Spatial Memory with empty slots -> false.
        let spatialWithEmpty = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app0", nil, nil, nil],
            records: records,
            now: now,
            spatialMemoryMode: true
        )
        XCTAssertFalse(spatialWithEmpty.allSlotsPinned)

        // .runningDockApps with open apps -> false.
        let runningDock = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app0", nil, nil, nil],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.example.app1", "com.example.app2"]
        )
        XCTAssertFalse(runningDock.allSlotsPinned)

        // Empty slots array -> false.
        let emptySlotsReport = UsageInsightsReport(
            slotCount: 0,
            frequencyProfile: .balanced,
            generatedAt: now,
            slots: [],
            runnerUps: [],
            totalActivations7d: 0,
            trackedAppCount: 0,
            mfuQuota: 0,
            mruQuota: 0
        )
        XCTAssertFalse(emptySlotsReport.allSlotsPinned)
    }

    func test_effectiveAutoQuotas_accountsForPinnedSlotsAcrossProfilesAndSparseUsage() {
        let records = makeSampleRecords()

        // 1. Unpinned (full & sparse): preserves full-wheel (mfuQuota, mruQuota).
        let unpinnedFull = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: records,
            now: now
        )
        XCTAssertEqual(unpinnedFull.effectiveAutoQuotas.mfu, 5)
        XCTAssertEqual(unpinnedFull.effectiveAutoQuotas.mru, 3)

        let unpinnedSparse = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: Array(records.prefix(2)),
            now: now
        )
        XCTAssertEqual(unpinnedSparse.effectiveAutoQuotas.mfu, 5)
        XCTAssertEqual(unpinnedSparse.effectiveAutoQuotas.mru, 3)

        let unpinnedEmpty = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: [],
            now: now
        )
        XCTAssertEqual(unpinnedEmpty.effectiveAutoQuotas.mfu, 5)
        XCTAssertEqual(unpinnedEmpty.effectiveAutoQuotas.mru, 3)

        // 2. Partially pinned Balanced: sum always equals `slotCount - pinnedCount`.
        // 2a. 1 pinned top MFU (app0) -> 4 MFU + 3 MRU = 7 auto slots (stored quotas stay 5/3).
        let pinnedOneTopMFU = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app0", nil, nil, nil, nil, nil, nil, nil],
            records: records,
            now: now
        )
        XCTAssertEqual(pinnedOneTopMFU.mfuQuota, 5)
        XCTAssertEqual(pinnedOneTopMFU.mruQuota, 3)
        XCTAssertEqual(pinnedOneTopMFU.effectiveAutoQuotas.mfu, 4)
        XCTAssertEqual(pinnedOneTopMFU.effectiveAutoQuotas.mru, 3)
        XCTAssertEqual(pinnedOneTopMFU.effectiveAutoQuotas.mfu + pinnedOneTopMFU.effectiveAutoQuotas.mru, 7)

        // 2b. 6 pinned (all 5 MFU apps + app5) with full history -> 2 remaining slots are MRU -> (0, 2).
        let pinnedSixMFU = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [
                "com.example.app0",
                "com.example.app1",
                "com.example.app2",
                "com.example.app3",
                "com.example.app4",
                "com.example.app5",
                nil,
                nil,
            ],
            records: records,
            now: now
        )
        XCTAssertEqual(pinnedSixMFU.effectiveAutoQuotas.mfu, 0)
        XCTAssertEqual(pinnedSixMFU.effectiveAutoQuotas.mru, 2)
        XCTAssertEqual(pinnedSixMFU.effectiveAutoQuotas.mfu + pinnedSixMFU.effectiveAutoQuotas.mru, 2)

        // 2c. 6 pinned leaving 1 MFU (app4) + 1 MRU (app7) -> (1, 1).
        let pinnedSixMixed = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [
                "com.example.app0",
                "com.example.app1",
                "com.example.app2",
                "com.example.app3",
                "com.example.app9",
                "com.example.app8",
                nil,
                nil,
            ],
            records: records,
            now: now
        )
        XCTAssertEqual(pinnedSixMixed.effectiveAutoQuotas.mfu, 1)
        XCTAssertEqual(pinnedSixMixed.effectiveAutoQuotas.mru, 1)
        XCTAssertEqual(pinnedSixMixed.effectiveAutoQuotas.mfu + pinnedSixMixed.effectiveAutoQuotas.mru, 2)

        // 2d. 6 pinned with 0 usage -> allocates empty capacity MFU-first up to mfuQuota -> (2, 0).
        let pinnedSixNoUsage = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [
                "com.example.p0",
                "com.example.p1",
                "com.example.p2",
                "com.example.p3",
                "com.example.p4",
                "com.example.p5",
                nil,
                nil,
            ],
            records: [],
            now: now
        )
        XCTAssertEqual(pinnedSixNoUsage.effectiveAutoQuotas.mfu, 2)
        XCTAssertEqual(pinnedSixNoUsage.effectiveAutoQuotas.mru, 0)
        XCTAssertEqual(pinnedSixNoUsage.effectiveAutoQuotas.mfu + pinnedSixNoUsage.effectiveAutoQuotas.mru, 2)

        // 2e. 1 pinned with 0 usage -> 7 empty auto slots allocated MFU-first up to mfuQuota (5) -> (5, 2).
        let pinnedOneNoUsage = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.p0", nil, nil, nil, nil, nil, nil, nil],
            records: [],
            now: now
        )
        XCTAssertEqual(pinnedOneNoUsage.effectiveAutoQuotas.mfu, 5)
        XCTAssertEqual(pinnedOneNoUsage.effectiveAutoQuotas.mru, 2)
        XCTAssertEqual(pinnedOneNoUsage.effectiveAutoQuotas.mfu + pinnedOneNoUsage.effectiveAutoQuotas.mru, 7)

        // 3. Partially pinned MFU-only / MRU-only: 4 slots with 3 pinned -> (1, 0) / (0, 1).
        let mfuPartiallyPinned = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: ["com.example.app0", "com.example.app1", "com.example.app2", nil],
            records: records,
            now: now
        )
        XCTAssertEqual(mfuPartiallyPinned.effectiveAutoQuotas.mfu, 1)
        XCTAssertEqual(mfuPartiallyPinned.effectiveAutoQuotas.mru, 0)

        let mruPartiallyPinned = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mruOnly,
            pinnedBundleIDs: ["com.example.app0", "com.example.app1", "com.example.app2", nil],
            records: records,
            now: now
        )
        XCTAssertEqual(mruPartiallyPinned.effectiveAutoQuotas.mfu, 0)
        XCTAssertEqual(mruPartiallyPinned.effectiveAutoQuotas.mru, 1)

        // 4. All pinned -> (0, 0) across every profile.
        for profile in FrequencyProfile.allCases {
            let allPinned = UsageInsights.analyze(
                slotCount: 4,
                frequencyProfile: profile,
                pinnedBundleIDs: [
                    "com.example.app0",
                    "com.example.app1",
                    "com.example.app2",
                    "com.example.app3",
                ],
                records: records,
                now: now
            )
            XCTAssertEqual(allPinned.effectiveAutoQuotas.mfu, 0, "profile=\(profile)")
            XCTAssertEqual(allPinned.effectiveAutoQuotas.mru, 0, "profile=\(profile)")
        }

        // 5. Open Dock Apps -> (0, 0) even with partial pins and active usage.
        let openDock = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app0", nil, nil, nil],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.example.app1", "com.example.app2"]
        )
        XCTAssertEqual(openDock.effectiveAutoQuotas.mfu, 0)
        XCTAssertEqual(openDock.effectiveAutoQuotas.mru, 0)

        // 6. Spatial Memory Mode -> (0, 0) even with partial pins and active usage.
        let spatial = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app0", nil, nil, nil],
            records: records,
            now: now,
            spatialMemoryMode: true
        )
        XCTAssertEqual(spatial.effectiveAutoQuotas.mfu, 0)
        XCTAssertEqual(spatial.effectiveAutoQuotas.mru, 0)
    }

    func test_parser_readTailAndRegularLogFileExists_rejectSymlinkedParentAndLeaf() throws {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-parser-parent-safety-\(UUID().uuidString)", isDirectory: true)
        let realLogDir = baseDir.appendingPathComponent("real-logs", isDirectory: true)
        try FileManager.default.createDirectory(at: realLogDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let realLogURL = realLogDir.appendingPathComponent("halo.log")
        let content = """
        2026-06-15T08:30:00.000Z [INFO ] [usage] real-line-0
        2026-06-15T08:30:01.000Z [INFO ] [usage] real-line-1
        """
        try (content + "\n").write(to: realLogURL, atomically: true, encoding: .utf8)

        let symlinkDir = baseDir.appendingPathComponent("symlink-logs", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: realLogDir)
        let viaSymlinkDirURL = symlinkDir.appendingPathComponent("halo.log")

        let leafSymlinkURL = realLogDir.appendingPathComponent("leaf-link.log")
        try FileManager.default.createSymbolicLink(at: leafSymlinkURL, withDestinationURL: realLogURL)

        let danglingLeafURL = realLogDir.appendingPathComponent("dangling.log")
        try FileManager.default.createSymbolicLink(
            at: danglingLeafURL,
            withDestinationURL: realLogDir.appendingPathComponent("missing.log")
        )

        let fifoURL = realLogDir.appendingPathComponent("pipe.log")
        XCTAssertEqual(Darwin.mkfifo(fifoURL.path, 0o600), 0)

        let subdirURL = realLogDir.appendingPathComponent("subdir", isDirectory: true)
        try FileManager.default.createDirectory(at: subdirURL, withIntermediateDirectories: true)

        let missingURL = realLogDir.appendingPathComponent("missing.log")

        // Symlinked parent directory -> rejected by both readTail and regularLogFileExists.
        XCTAssertTrue(DiagnosticLogParser.readTail(from: viaSymlinkDirURL, limit: 10, flush: false).isEmpty)
        XCTAssertFalse(DiagnosticLogParser.regularLogFileExists(at: viaSymlinkDirURL))

        // Symlink leaf, dangling symlink, FIFO, directory, and missing file -> rejected.
        for badURL in [leafSymlinkURL, danglingLeafURL, fifoURL, subdirURL, missingURL] {
            XCTAssertTrue(
                DiagnosticLogParser.readTail(from: badURL, limit: 10, flush: false).isEmpty,
                "Expected readTail to reject \(badURL.lastPathComponent)"
            )
            XCTAssertFalse(
                DiagnosticLogParser.regularLogFileExists(at: badURL),
                "Expected regularLogFileExists to return false for \(badURL.lastPathComponent)"
            )
        }

        // Real parent directory + regular file -> both succeed.
        XCTAssertTrue(DiagnosticLogParser.regularLogFileExists(at: realLogURL))
        let parsed = DiagnosticLogParser.readTail(from: realLogURL, limit: 10, flush: false)
        XCTAssertEqual(parsed.map(\.message), ["real-line-0", "real-line-1"])
    }

    // MARK: - Batch 154 / Wave-62: Future clock-skew upper bound parity with UsageStore

    func test_analyze_enforcesMaxFutureSkewUpperBound_matchingUsageStore() {
        let withinSkew60 = now.addingTimeInterval(60)
        let atSkewLimit = now.addingTimeInterval(UsageStore.maxFutureSkewSeconds) // +300s
        let justOverSkew = now.addingTimeInterval(UsageStore.maxFutureSkewSeconds + 1) // +301s
        let farFuture = now.addingTimeInterval(365 * 86_400) // +1yr

        let records: [UsageRecord] = [
            UsageRecord(app: AppRef(bundleID: "com.example.recent", name: "Recent"), activations: 10, lastUsed: now.addingTimeInterval(-60)),
            UsageRecord(app: AppRef(bundleID: "com.example.skew60", name: "Skew60"), activations: 20, lastUsed: withinSkew60),
            UsageRecord(app: AppRef(bundleID: "com.example.skew300", name: "Skew300"), activations: 30, lastUsed: atSkewLimit),
            UsageRecord(app: AppRef(bundleID: "com.example.skew301", name: "Skew301"), activations: 500, lastUsed: justOverSkew),
            UsageRecord(app: AppRef(bundleID: "com.example.future1yr", name: "Future1Yr"), activations: 999, lastUsed: farFuture),
            // Duplicate bundleID where one record is valid and another is future-skewed -> only valid counts.
            UsageRecord(app: AppRef(bundleID: "com.example.mixed", name: "MixedValid"), activations: 5, lastUsed: now.addingTimeInterval(-120)),
            UsageRecord(app: AppRef(bundleID: "com.example.mixed", name: "MixedFuture"), activations: 400, lastUsed: farFuture),
        ]

        let excluded: Set<String> = ["com.example.skew301", "com.example.future1yr"]

        // 1. Standard MRU mode: +300s and +60s retained in order; +301s and +1yr excluded.
        let mru = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mruOnly,
            pinnedBundleIDs: [],
            records: records,
            now: now
        )
        XCTAssertEqual(mru.trackedAppCount, 4)
        XCTAssertEqual(mru.totalActivations7d, 65) // 10 + 20 + 30 + 5
        XCTAssertEqual(
            mru.slots.compactMap(\.bundleID),
            ["com.example.skew300", "com.example.skew60", "com.example.recent", "com.example.mixed"]
        )
        XCTAssertEqual(mru.slots[0].normalizedScore, 1.0, accuracy: 0.0001) // maxActivations == 30, not 999
        XCTAssertEqual(mru.slots[3].activations7d, 5)
        XCTAssertEqual(mru.slots[3].appName, "MixedValid")
        XCTAssertTrue(mru.runnerUps.isEmpty)
        XCTAssertTrue(Set(mru.slots.compactMap(\.bundleID)).isDisjoint(with: excluded))

        // 2. Standard MFU mode with runner-ups (3 slots filled via pin -> verify runner-ups exclude future-skewed).
        let mfu = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: ["com.example.skew301", nil, nil, nil],
            records: records,
            now: now
        )
        XCTAssertEqual(mfu.trackedAppCount, 4)
        XCTAssertEqual(mfu.totalActivations7d, 65)
        // Pinned future-skewed app gets 0 activations & nil lastUsed since its future record was filtered out.
        XCTAssertEqual(mfu.slots[0].bundleID, "com.example.skew301")
        XCTAssertEqual(mfu.slots[0].source, .pinned)
        XCTAssertEqual(mfu.slots[0].activations7d, 0)
        XCTAssertNil(mfu.slots[0].lastUsed)
        XCTAssertEqual(
            mfu.slots.dropFirst().compactMap(\.bundleID),
            ["com.example.skew300", "com.example.skew60", "com.example.recent"]
        )
        XCTAssertEqual(mfu.runnerUps.map(\.bundleID), ["com.example.mixed"])
        XCTAssertTrue(Set(mfu.runnerUps.map(\.bundleID)).isDisjoint(with: excluded))

        // 3. Spatial Memory & Running Dock Apps modes share the exact same upper-bound filter.
        let spatial = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.skew300", nil, nil, nil],
            records: records,
            now: now,
            spatialMemoryMode: true
        )
        XCTAssertEqual(spatial.trackedAppCount, 4)
        XCTAssertEqual(spatial.totalActivations7d, 65)
        XCTAssertEqual(spatial.runnerUps.map(\.bundleID), ["com.example.skew60", "com.example.recent", "com.example.mixed"])

        let running = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.example.skew301", "com.example.skew300"]
        )
        XCTAssertEqual(running.trackedAppCount, 4)
        XCTAssertEqual(running.totalActivations7d, 65)
        XCTAssertEqual(running.slots[0].activations7d, 0)
        XCTAssertNil(running.slots[0].lastUsed)
        XCTAssertEqual(running.slots[1].activations7d, 30)
        XCTAssertEqual(running.runnerUps.map(\.bundleID), ["com.example.skew60", "com.example.recent", "com.example.mixed"])
    }

    // MARK: - Batch 196 / Wave-83: DiagnosticLogParser.readTail multi-line boundary handling

    func test_parser_readTail_expandsWindowPastOrphanedMultiLineContinuations() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-parser-multiline-cut-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let logURL = dir.appendingPathComponent("multiline-cut.log")
        let window256K = 256 * 1024

        let earlierPadding = String(repeating: "e", count: 4_000)
        let earlierBlock = (0..<20).map { idx in
            "2026-06-15T08:30:00.000Z [INFO ] [usage] earlier-\(idx) \(earlierPadding)"
        }.joined(separator: "\n") + "\n"

        let contPadding = String(repeating: "c", count: 5_000)
        let multiTargetHeader = "2026-06-15T08:30:10.000Z [ERROR] [switcher] multi-target\n"
        let multiTargetContinuations = (1...6).map { idx in
            "  cont-\(idx) \(contPadding)\n"
        }
        let multiTargetBlock = multiTargetHeader + multiTargetContinuations.joined()

        let tailPadding = String(repeating: "t", count: 78_000)
        let tailBlock = (1...3).map { idx in
            "2026-06-15T08:30:2\(idx).000Z [INFO ] [summon] tail-\(idx) \(tailPadding)"
        }.joined(separator: "\n") + "\n"

        let fullContent = earlierBlock + multiTargetBlock + tailBlock
        let fullData = Data(fullContent.utf8)
        try fullData.write(to: logURL, options: .atomic)

        // Verify test geometry: the initial 256 KB cutoff must land inside
        // `cont-1`, leaving 5 orphaned continuation lines (`cont-2`..`cont-6`)
        // plus 3 structured tail entries (8 raw entries > limit 5).
        let cutOffset = fullData.count - window256K
        let cont1Start = earlierBlock.utf8.count + multiTargetHeader.utf8.count
        let cont1End = cont1Start + multiTargetContinuations[0].utf8.count
        XCTAssertGreaterThan(fullData.count, window256K)
        XCTAssertGreaterThan(cutOffset, cont1Start, "256 KB cutoff must land inside multi-target's first continuation line")
        XCTAssertLessThan(cutOffset, cont1End, "256 KB cutoff must leave 5 orphaned continuation lines after the first newline")

        let tail = DiagnosticLogParser.readTail(from: logURL, limit: 5, flush: false)
        XCTAssertEqual(tail.count, 5)
        XCTAssertTrue(tail.allSatisfy { $0.timestamp != nil && $0.level != .unknown })
        XCTAssertTrue(tail[0].message.hasPrefix("earlier-19 "))
        XCTAssertEqual(tail[1].level, .error)
        XCTAssertEqual(tail[1].category, "switcher")
        XCTAssertTrue(tail[1].message.hasPrefix("multi-target\n  cont-1 "))
        for idx in 1...6 {
            XCTAssertTrue(tail[1].message.contains("\n  cont-\(idx) "), "Missing continuation line \(idx)")
        }
        XCTAssertTrue(tail[2].message.hasPrefix("tail-1 "))
        XCTAssertTrue(tail[3].message.hasPrefix("tail-2 "))
        XCTAssertTrue(tail[4].message.hasPrefix("tail-3 "))
    }

    func test_parser_readTail_stripsLeadingOrphanedContinuationsAtMaxWindowCap() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-parser-maxwindow-cut-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let logURL = dir.appendingPathComponent("maxwindow-cut.log")
        let maxWindow = 5 * 1024 * 1024

        let beforeCutBlock = "2026-06-15T08:00:00.000Z [INFO ] [lifecycle] before-cut "
            + String(repeating: "p", count: 200_000) + "\n"

        let cutContPadding = String(repeating: "k", count: 8_000)
        let cutHeader = "2026-06-15T08:10:00.000Z [ERROR] [switcher] cut-entry\n"
        let cutContinuations = (1...6).map { idx in
            "  cut-cont-\(idx) \(cutContPadding)\n"
        }
        let cutEntryBlock = cutHeader + cutContinuations.joined()

        let finalPadding = String(repeating: "f", count: 522_000)
        let finalBlock = (0..<10).map { idx in
            String(format: "2026-06-15T08:20:%02d.000Z [INFO ] [perf] final-%d %@", idx, idx, finalPadding)
        }.joined(separator: "\n") + "\n"

        let fullContent = beforeCutBlock + cutEntryBlock + finalBlock
        let fullData = Data(fullContent.utf8)
        try fullData.write(to: logURL, options: .atomic)

        // Verify test geometry: file exceeds 5 MB (`maxWindowBytes`), and the
        // 5 MB cutoff lands inside `cut-entry`'s continuation lines with at
        // least 2 orphaned continuation lines remaining before `final-0`.
        let cutOffset = fullData.count - maxWindow
        let cutContStart = beforeCutBlock.utf8.count + cutHeader.utf8.count
        let cutLastTwoContStart = beforeCutBlock.utf8.count + cutEntryBlock.utf8.count
            - cutContinuations[4].utf8.count - cutContinuations[5].utf8.count
        XCTAssertGreaterThan(fullData.count, maxWindow)
        XCTAssertGreaterThan(cutOffset, cutContStart, "5 MB cutoff must land after cut-entry's header")
        XCTAssertLessThan(cutOffset, cutLastTwoContStart, "5 MB cutoff must leave orphaned continuation lines before final-0")

        let tail = DiagnosticLogParser.readTail(from: logURL, limit: 500, flush: false)
        XCTAssertEqual(tail.count, 10)
        XCTAssertNotNil(tail.first?.timestamp)
        XCTAssertTrue(tail.allSatisfy { $0.timestamp != nil && $0.level != .unknown })
        for idx in 0..<10 {
            XCTAssertTrue(tail[idx].message.hasPrefix("final-\(idx) "))
        }
    }

    // MARK: - Batch 199 / Wave-85: DiagnosticLogParser.readTail exact newline boundary

    func test_parser_readTail_preservesLeadingEntryAtExactNewlineBoundaryForLimitAndMaxWindow() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-parser-exact-nl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let logURL = dir.appendingPathComponent("exact-nl.log")
        let prefix = "2026-06-15T08:00:00.000Z [INFO ] [lifecycle] prefix-before-cut\n"
        let firstInWindow = "2026-06-15T08:01:00.000Z [INFO ] [usage] leading-window-entry\n"
        let secondInWindow = "2026-06-15T08:02:00.000Z [WARN ] [switcher] second-window-entry\n"
        let windowPayload = firstInWindow + secondInWindow
        let fullData = Data((prefix + windowPayload).utf8)
        let exactWindow = UInt64(windowPayload.utf8.count)

        let cutOffset = fullData.count - Int(exactWindow)
        XCTAssertGreaterThan(cutOffset, 0)
        XCTAssertEqual(fullData[cutOffset - 1], 0x0A, "Test setup must place offset immediately after 0x0A")
        try fullData.write(to: logURL, options: .atomic)

        // 1. Exact newline boundary with `limit` reached in the initial window.
        let atLimit = DiagnosticLogParser.readTail(
            from: logURL,
            limit: 2,
            flush: false,
            initialWindowBytes: exactWindow,
            maxWindowBytes: exactWindow * 4
        )
        XCTAssertEqual(atLimit.map(\.message), ["leading-window-entry", "second-window-entry"])
        XCTAssertTrue(atLimit.allSatisfy { $0.timestamp != nil })

        // 2. Exact newline boundary at `maxWindowBytes` (no further expansion allowed).
        let atMaxWindow = DiagnosticLogParser.readTail(
            from: logURL,
            limit: 10,
            flush: false,
            initialWindowBytes: exactWindow,
            maxWindowBytes: exactWindow
        )
        XCTAssertEqual(atMaxWindow.map(\.message), ["leading-window-entry", "second-window-entry"])
        XCTAssertTrue(atMaxWindow.allSatisfy { $0.timestamp != nil })

        // Invalid window arguments fail closed.
        XCTAssertTrue(DiagnosticLogParser.readTail(from: logURL, limit: 2, flush: false, initialWindowBytes: 0, maxWindowBytes: exactWindow).isEmpty)
        XCTAssertTrue(DiagnosticLogParser.readTail(from: logURL, limit: 2, flush: false, initialWindowBytes: exactWindow + 1, maxWindowBytes: exactWindow).isEmpty)
        XCTAssertTrue(DiagnosticLogParser.readTail(from: logURL, limit: 0, flush: false, initialWindowBytes: exactWindow, maxWindowBytes: exactWindow).isEmpty)
    }

    func test_parser_readTail_exactNewlineBoundarySingleFinalEntryWithoutTrailingNewline() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-parser-no-trailing-nl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let logURL = dir.appendingPathComponent("single-final-no-nl.log")
        let prefix = "2026-06-15T08:00:00.000Z [INFO ] [lifecycle] earlier-entry\n"
        let finalEntryNoNewline = "2026-06-15T08:05:00.000Z [ERROR] [switcher] final-without-newline"
        let fullData = Data((prefix + finalEntryNoNewline).utf8)
        let exactWindow = UInt64(finalEntryNoNewline.utf8.count)

        let cutOffset = fullData.count - Int(exactWindow)
        XCTAssertGreaterThan(cutOffset, 0)
        XCTAssertEqual(fullData[cutOffset - 1], 0x0A, "offset - 1 must be 0x0A")
        XCTAssertFalse(Data(finalEntryNoNewline.utf8).contains(0x0A), "Final entry must have no trailing newline")
        try fullData.write(to: logURL, options: .atomic)

        // Single final structured entry with no trailing `\n` must be preserved
        // intact when `limit == 1` and when capped at `maxWindowBytes`.
        let singleAtLimit = DiagnosticLogParser.readTail(
            from: logURL,
            limit: 1,
            flush: false,
            initialWindowBytes: exactWindow,
            maxWindowBytes: exactWindow * 4
        )
        XCTAssertEqual(singleAtLimit.count, 1)
        XCTAssertEqual(singleAtLimit.first?.level, .error)
        XCTAssertEqual(singleAtLimit.first?.category, "switcher")
        XCTAssertEqual(singleAtLimit.first?.message, "final-without-newline")
        XCTAssertNotNil(singleAtLimit.first?.timestamp)

        let singleAtMaxCap = DiagnosticLogParser.readTail(
            from: logURL,
            limit: 5,
            flush: false,
            initialWindowBytes: exactWindow,
            maxWindowBytes: exactWindow
        )
        XCTAssertEqual(singleAtMaxCap.count, 1)
        XCTAssertEqual(singleAtMaxCap.first?.message, "final-without-newline")
        XCTAssertNotNil(singleAtMaxCap.first?.timestamp)
    }

    func test_parser_readTail_midLineBoundaryStillStripsPartialAndOrphanedContinuations() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-parser-midline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let logURL = dir.appendingPathComponent("midline.log")
        let earlier = "2026-06-15T08:00:00.000Z [INFO ] [usage] earlier-entry\n"
        let multiHeader = "2026-06-15T08:01:00.000Z [ERROR] [switcher] multi-parent\n"
        let cont1 = "  cont-line-one-payload\n"
        let cont2 = "  cont-line-two-payload\n"
        let clean1 = "2026-06-15T08:02:00.000Z [INFO ] [perf] clean-one\n"
        let clean2 = "2026-06-15T08:03:00.000Z [INFO ] [perf] clean-two\n"
        let fullData = Data((earlier + multiHeader + cont1 + cont2 + clean1 + clean2).utf8)
        try fullData.write(to: logURL, options: .atomic)

        // Place cutoff strictly mid-line inside `cont1` so `file[offset - 1] != 0x0A`,
        // leaving a partial `cont1`, an orphaned `cont2`, and two clean structured entries.
        let tailFromMidCont1 = Data((String(cont1.dropFirst(6)) + cont2 + clean1 + clean2).utf8)
        let midWindow = UInt64(tailFromMidCont1.count)
        let cutOffset = fullData.count - Int(midWindow)
        XCTAssertGreaterThan(cutOffset, 0)
        XCTAssertNotEqual(fullData[cutOffset - 1], 0x0A, "Test setup must land mid-line")

        let tail = DiagnosticLogParser.readTail(
            from: logURL,
            limit: 10,
            flush: false,
            initialWindowBytes: midWindow,
            maxWindowBytes: midWindow
        )
        XCTAssertEqual(tail.map(\.message), ["clean-one", "clean-two"])
        XCTAssertTrue(tail.allSatisfy { $0.timestamp != nil && $0.level != .unknown })
    }

    func test_parser_regularLogFileExistsAndReadTail_handlesEmptyMissingAndSymlinkedParent() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-parser-eintr-regression-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let emptyURL = dir.appendingPathComponent("empty.log")
        try Data().write(to: emptyURL, options: .atomic)
        XCTAssertTrue(DiagnosticLogParser.regularLogFileExists(at: emptyURL))
        XCTAssertTrue(DiagnosticLogParser.readTail(from: emptyURL, limit: 10, flush: false).isEmpty)

        let missingURL = dir.appendingPathComponent("missing.log")
        XCTAssertFalse(DiagnosticLogParser.regularLogFileExists(at: missingURL))
        XCTAssertTrue(DiagnosticLogParser.readTail(from: missingURL, limit: 10, flush: false).isEmpty)

        let realSubdir = dir.appendingPathComponent("real-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: realSubdir, withIntermediateDirectories: true)
        let realLogURL = realSubdir.appendingPathComponent("halo.log")
        try "2026-06-15T08:30:00.000Z [INFO ] [usage] real-entry\n".write(
            to: realLogURL,
            atomically: true,
            encoding: .utf8
        )
        let symlinkParent = dir.appendingPathComponent("symlink-dir", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkParent, withDestinationURL: realSubdir)
        let viaSymlinkParent = symlinkParent.appendingPathComponent("halo.log")

        XCTAssertTrue(DiagnosticLogParser.regularLogFileExists(at: realLogURL))
        XCTAssertEqual(
            DiagnosticLogParser.readTail(from: realLogURL, limit: 5, flush: false).map(\.message),
            ["real-entry"]
        )
        XCTAssertFalse(DiagnosticLogParser.regularLogFileExists(at: viaSymlinkParent))
        XCTAssertTrue(DiagnosticLogParser.readTail(from: viaSymlinkParent, limit: 5, flush: false).isEmpty)
    }

    // MARK: - Batch 396 / Wave-183: Bare carriage-return normalization in DiagnosticLogParser.parse

    func test_parser_parse_normalizesBareCarriageReturnsConsistentWithParseLine() {
        // 1. Bare `\r`-delimited [INFO ] + [ERROR] entries split into 2 independent records.
        let bareCRLog = "2026-06-15T08:30:00.100Z [INFO ] [lifecycle] started\r2026-06-15T08:30:01.200Z [ERROR] [switcher] activation failed"
        let bareEntries = DiagnosticLogParser.parse(bareCRLog)
        XCTAssertEqual(bareEntries.count, 2)
        XCTAssertEqual(bareEntries[0].level, .info)
        XCTAssertEqual(bareEntries[0].category, "lifecycle")
        XCTAssertEqual(bareEntries[0].message, "started")
        XCTAssertEqual(bareEntries[1].level, .error)
        XCTAssertEqual(bareEntries[1].category, "switcher")
        XCTAssertEqual(bareEntries[1].message, "activation failed")
        XCTAssertEqual(DiagnosticLogParser.summarize(bareEntries).errorCount, 1)

        let errorOnly = DiagnosticLogParser.filter(bareEntries, minimumLevel: .error)
        XCTAssertEqual(errorOnly.count, 1)
        XCTAssertEqual(errorOnly.first?.message, "activation failed")

        // 2. Empty-message structured header with trailing bare `\r` matches parseLine.
        let emptyHeaderLine = "2026-06-15T08:30:00.000Z [INFO ] [usage]\r"
        let parsedSingle = DiagnosticLogParser.parse(emptyHeaderLine)
        let parsedViaParseLine = DiagnosticLogParser.parseLine(emptyHeaderLine)
        XCTAssertEqual(parsedSingle.count, 1)
        XCTAssertEqual(parsedSingle.first?.level, .info)
        XCTAssertEqual(parsedSingle.first?.category, "usage")
        XCTAssertEqual(parsedSingle.first?.message, "")
        XCTAssertEqual(parsedSingle.first?.rawLine, "2026-06-15T08:30:00.000Z [INFO ] [usage]")
        XCTAssertEqual(parsedSingle.first, parsedViaParseLine)

        // 3. Mixed `\r\r\n` and `\r`-only / whitespace blank lines are ignored without
        //    producing `.unknown` junk or polluting preceding `message`/`rawLine`.
        let mixedBlankLog = "\r\r   \r2026-06-15T08:30:00.000Z [INFO ] [usage] first\r\r\n\r   \r\n2026-06-15T08:30:02.000Z [WARN ] [hotkey] second\r\r\n"
        let mixedEntries = DiagnosticLogParser.parse(mixedBlankLog)
        XCTAssertEqual(mixedEntries.count, 2)
        XCTAssertEqual(mixedEntries[0].level, .info)
        XCTAssertEqual(mixedEntries[0].category, "usage")
        XCTAssertEqual(mixedEntries[0].message, "first")
        XCTAssertEqual(mixedEntries[0].rawLine, "2026-06-15T08:30:00.000Z [INFO ] [usage] first")
        XCTAssertEqual(mixedEntries[1].level, .warning)
        XCTAssertEqual(mixedEntries[1].category, "hotkey")
        XCTAssertEqual(mixedEntries[1].message, "second")
        XCTAssertEqual(mixedEntries[1].rawLine, "2026-06-15T08:30:02.000Z [WARN ] [hotkey] second")

        // 4. Continuation lines delimited by bare `\r` still fold cleanly onto the preceding entry.
        let crContinuationLog = "2026-06-15T08:30:10.000Z [ERROR] [switcher] Activation failed:\r  reason: timeout\r  bundle: com.example.App\r2026-06-15T08:30:11.000Z [INFO ] [summon] dismissed\r"
        let contEntries = DiagnosticLogParser.parse(crContinuationLog)
        XCTAssertEqual(contEntries.count, 2)
        XCTAssertEqual(contEntries[0].level, .error)
        XCTAssertEqual(contEntries[0].category, "switcher")
        XCTAssertEqual(
            contEntries[0].message,
            "Activation failed:\n  reason: timeout\n  bundle: com.example.App"
        )
        XCTAssertEqual(
            contEntries[0].rawLine,
            "2026-06-15T08:30:10.000Z [ERROR] [switcher] Activation failed:\n  reason: timeout\n  bundle: com.example.App"
        )
        XCTAssertEqual(contEntries[1].level, .info)
        XCTAssertEqual(contEntries[1].category, "summon")
        XCTAssertEqual(contEntries[1].message, "dismissed")
    }
}
