import XCTest
@testable import HaloCore

/// Regression tests for `WheelSlotResolver` and Practice Arena live-wheel sync
/// (`HALO-PRACTICE-SYNC`): verifies no-pins, partial-pins, full-pins, manual
/// identity colour overrides, frequency-ranked near-hue conflict resolution,
/// empty-slot handling, and zero side effects on `UsageStore`.
final class WheelSlotSnapshotTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000)

    private func record(_ id: String, name: String, activations: Int, minutesAgo: Double = 5) -> UsageRecord {
        UsageRecord(
            app: AppRef(bundleID: id, name: name),
            activations: activations,
            lastUsed: now.addingTimeInterval(-minutesAgo * 60)
        )
    }

    private func color(hue: Double, chroma: Double = 0.16, lightness: Double = 0.68) -> IdentityColor {
        IdentityColor(lightness: lightness, chroma: chroma, hue: hue)
    }

    // MARK: - 1. No pins (dynamic display slot count)

    func test_noPins_zeroRecords_singleEmptySlotAndGuidedRemainsPlayable() {
        let snapshot = WheelSlotResolver.resolve(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            usageRecords: [],
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in nil }
        )

        XCTAssertEqual(snapshot.configuredSlotCount, 8)
        XCTAssertEqual(snapshot.displaySlotCount, 1)
        XCTAssertNil(snapshot.slots[0].app)
        XCTAssertEqual(snapshot.slots[0].identityColor, IdentityConflictResolver.neutral)

        let targets = snapshot.practiceTargets()
        let guided = PracticeSession(mode: .guided, slots: targets, seed: 1)
        XCTAssertFalse(guided.isUnavailable)
        XCTAssertEqual(guided.targets.count, 4)

        let speed = PracticeSession(mode: .speedDrill, slots: targets, seed: 1)
        XCTAssertEqual(speed.unavailableReason, .insufficientApps(required: 2, available: 0))

        let colorMem = PracticeSession(mode: .colorMemory, slots: targets, seed: 1)
        XCTAssertEqual(colorMem.unavailableReason, .insufficientColoredApps(required: 2, available: 0))
    }

    func test_noPins_usageFillsDynamicSlotsAndFeedsSpeedDrillWithoutEmptyTargets() {
        let records = [
            record("com.apple.Safari", name: "Safari", activations: 20, minutesAgo: 2),
            record("com.apple.Terminal", name: "Terminal", activations: 12, minutesAgo: 5),
            // System process must be filtered out identically to AppDelegate.
            record("com.apple.dock", name: "Dock", activations: 99, minutesAgo: 1),
        ]
        let paletteByID: [String: IdentityColor] = [
            "com.apple.Safari": color(hue: 220),
            "com.apple.Terminal": color(hue: 140),
        ]

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 8,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            usageRecords: records,
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { paletteByID[$0] }
        )

        // Dynamic displayN = min(2 + 1, 8) = 3 (Safari, Terminal, empty "+").
        XCTAssertEqual(snapshot.displaySlotCount, 3)
        XCTAssertEqual(snapshot.slots[0].app?.bundleID, "com.apple.Safari")
        XCTAssertEqual(snapshot.slots[1].app?.bundleID, "com.apple.Terminal")
        XCTAssertNil(snapshot.slots[2].app)
        XCTAssertFalse(snapshot.slots[0].isPinned)

        // Speed Drill & Color Memory quiz ONLY the 2 real apps — never slot 2 (empty).
        let targets = snapshot.practiceTargets()
        for seed in UInt64(0)..<20 {
            let speed = PracticeSession(mode: .speedDrill, slots: targets, seed: seed)
            XCTAssertFalse(speed.isUnavailable)
            XCTAssertTrue(speed.targets.allSatisfy { $0.bundleID != nil && $0.slotIndex != 2 })

            let cm = PracticeSession(mode: .colorMemory, slots: targets, seed: seed)
            XCTAssertFalse(cm.isUnavailable)
            XCTAssertTrue(cm.targets.allSatisfy { $0.bundleID != nil && $0.slotIndex != 2 })
        }
    }

    // MARK: - 2. Partial pins (full configured slotCount, usage fills unpinned indices)

    func test_partialPins_preservesPinPositionsFillsUnpinnedByUsageAndLeavesRestEmpty() {
        let records = [
            record("com.example.mail", name: "Mail", activations: 30, minutesAgo: 1),
            record("com.example.notes", name: "Notes", activations: 20, minutesAgo: 2),
            // Already pinned at slot 2 -> must not be duplicated into slot 0 or 1.
            record("com.example.figma", name: "Figma", activations: 50, minutesAgo: 1),
        ]

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 6,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [nil, nil, "com.example.figma", nil, nil, nil],
            usageRecords: records,
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: "Figma") },
            extractColor: { _ in color(hue: 200) }
        )

        XCTAssertEqual(snapshot.displaySlotCount, 6)
        XCTAssertEqual(snapshot.slots[0].app?.bundleID, "com.example.mail")
        XCTAssertFalse(snapshot.slots[0].isPinned)
        XCTAssertEqual(snapshot.slots[1].app?.bundleID, "com.example.notes")
        XCTAssertFalse(snapshot.slots[1].isPinned)
        XCTAssertEqual(snapshot.slots[2].app?.bundleID, "com.example.figma")
        XCTAssertTrue(snapshot.slots[2].isPinned)
        XCTAssertNil(snapshot.slots[3].app)
        XCTAssertNil(snapshot.slots[4].app)
        XCTAssertNil(snapshot.slots[5].app)

        // Speed Drill draws strictly from the 3 occupied slots (0, 1, 2).
        let targets = snapshot.practiceTargets()
        let drill = PracticeSession(mode: .speedDrill, slots: targets, seed: 7)
        XCTAssertFalse(drill.isUnavailable)
        XCTAssertTrue(drill.targets.allSatisfy { [0, 1, 2].contains($0.slotIndex) })
    }

    // MARK: - 3. Full pins

    func test_fullPins_keepsAllExplicitPinsInExactOrder() {
        let pins = ["com.a", "com.b", "com.c", "com.d"]
        let records = [record("com.other", name: "Other", activations: 999, minutesAgo: 1)]

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: pins,
            usageRecords: records,
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0.uppercased()) },
            extractColor: { _ in color(hue: 100) }
        )

        XCTAssertEqual(snapshot.displaySlotCount, 4)
        XCTAssertEqual(snapshot.slots.map { $0.app?.bundleID }, pins)
        XCTAssertTrue(snapshot.slots.allSatisfy(\.isPinned))
    }

    // MARK: - 4. Manual colour override & near-hue conflict resolution by frequency rank

    func test_manualOverrideWinsOverExtractedColor_andConflictResolutionFollowsFrequencyRank() {
        // Slot 0: pinned rarely-used app ("com.pinned.low", not in top-N) with blue hue 210°.
        // Slot 1: usage-filled high-frequency app ("com.freq.high", rank 0) with near-identical blue hue 212°.
        // Slot 2: pinned app ("com.pinned.override") whose extracted color is red (10°),
        //         but user manually overrode it to yellow-green (100°), clear of Slot 0's pushed 174° (74° >= 54°).
        let records = [
            record("com.freq.high", name: "HighFreq", activations: 100, minutesAgo: 1),
        ]
        let extracted: [String: IdentityColor] = [
            "com.pinned.low": color(hue: 210),
            "com.freq.high": color(hue: 212),
            "com.pinned.override": color(hue: 10),
        ]
        let manualOverride = color(hue: 100, chroma: 0.18, lightness: 0.66)

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: ["com.pinned.low", nil, "com.pinned.override", nil],
            usageRecords: records,
            identityOverride: { $0 == "com.pinned.override" ? manualOverride : nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { extracted[$0] }
        )

        // Slot 1 (high frequency, rank 0) MUST keep its original hue (212°),
        // while slot 0 (pinned but unranked, 210° CCW of 212°) gets pushed away
        // by 360/4 * 0.4 = 36° → 174°!
        XCTAssertEqual(snapshot.slots[1].identityColor.hue, 212, accuracy: 0.001)
        XCTAssertEqual(snapshot.slots[0].identityColor.hue, 174, accuracy: 0.001)

        // Slot 2 MUST use the manual override (100°), not the extracted red (10°).
        XCTAssertEqual(snapshot.slots[2].identityColor.hue, 100, accuracy: 0.001)
        XCTAssertEqual(snapshot.slots[2].identityColor.chroma, 0.18, accuracy: 0.001)

        // Practice targets carry the exact resolved hues.
        let targets = snapshot.practiceTargets()
        XCTAssertEqual(targets[0].color?.hue ?? -1, 174, accuracy: 0.001)
        XCTAssertEqual(targets[1].color?.hue ?? -1, 212, accuracy: 0.001)
        XCTAssertEqual(targets[2].color?.hue ?? -1, 100, accuracy: 0.001)
        XCTAssertNil(targets[3].color)
    }

    // MARK: - 5. Read-only guarantee (no UsageStore writes) & Preferences integration

    @MainActor
    func test_snapshotWithIsolatedPrefsAndUsageStore_neverMutatesUsageRecords() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.slotCount = 6
        let store = UsageStore(defaults: defaults)
        store.recordActivation(of: AppRef(bundleID: "com.apple.Safari", name: "Safari"))
        store.recordActivation(of: AppRef(bundleID: "com.apple.Finder", name: "Finder"))
        let recordsBefore = store.allRecords()

        let snapshot = WheelSlotResolver.resolve(
            slotCount: prefs.slotCount,
            frequencyProfile: prefs.frequencyProfile,
            pinnedBundleIDs: prefs.pinnedBundleIDs,
            usageRecords: store.allRecords(),
            identityOverride: { prefs.identityOverride(for: $0) },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in color(hue: 200) }
        )

        var session = PracticeSession(mode: .speedDrill, slots: snapshot.practiceTargets(), seed: 9)
        while let target = session.currentTarget {
            session.submit(slotIndex: target.slotIndex, elapsedMs: 250)
        }

        XCTAssertTrue(session.isCompleted)
        XCTAssertEqual(store.allRecords(), recordsBefore, "Practice must never write to UsageStore")
    }

    // MARK: - 6. Multi-profile session envelope sizing

    func test_maxEnvelopeSlotCount_spansSingleAndDynamicDockProfiles() {
        let singleRing = BindingProfile(
            name: "Default",
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            slotCount: 8,
            slotSource: .usageAndPins
        )
        let dockProfile = BindingProfile(
            name: "Dock Apps",
            pinnedBundleIDs: Array(repeating: nil, count: 8),
            slotCount: 8,
            slotSource: .runningDockApps
        )
        let running18 = (0..<18).map { "com.example.app\($0)" }

        let envelope = WheelSlotResolver.maxEnvelopeSlotCount(
            across: [singleRing, dockProfile],
            runningBundleIDs: running18
        )
        XCTAssertEqual(envelope, 18)

        // When only single-ring profiles exist, envelope stays at the single-ring count.
        let singleOnly = WheelSlotResolver.maxEnvelopeSlotCount(
            across: [singleRing],
            runningBundleIDs: running18
        )
        XCTAssertEqual(singleOnly, 8)
    }

    // MARK: - Spatial Memory Mode

    private var heavyUsage: [UsageRecord] {
        [
            record("com.apple.Safari", name: "Safari", activations: 50, minutesAgo: 1),
            record("com.apple.Terminal", name: "Terminal", activations: 40, minutesAgo: 2),
            record("com.apple.Notes", name: "Notes", activations: 30, minutesAgo: 3),
            record("com.apple.Mail", name: "Mail", activations: 20, minutesAgo: 4),
        ]
    }

    func test_spatialMemoryMode_showsOnlyExplicitPins_unpinnedStayEmpty() {
        var pins: [String?] = Array(repeating: nil, count: 8)
        pins[2] = "com.figma.Desktop"
        pins[5] = "com.apple.Terminal"

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: pins,
            usageRecords: heavyUsage,
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in nil },
            spatialMemoryMode: true
        )

        XCTAssertEqual(snapshot.configuredSlotCount, 8)
        XCTAssertEqual(snapshot.displaySlotCount, 8)
        XCTAssertEqual(snapshot.appCount, 2)
        XCTAssertEqual(snapshot.slots[2].app?.bundleID, "com.figma.Desktop")
        XCTAssertEqual(snapshot.slots[5].app?.bundleID, "com.apple.Terminal")
        XCTAssertTrue(snapshot.slots[2].isPinned)
        XCTAssertTrue(snapshot.slots[5].isPinned)
        for i in [0, 1, 3, 4, 6, 7] {
            XCTAssertNil(snapshot.slots[i].app, "slot \(i) must stay empty")
            XCTAssertFalse(snapshot.slots[i].isPinned)
        }

        // Same pins without the mode: usage fills every free direction.
        let normal = WheelSlotResolver.resolve(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: pins,
            usageRecords: heavyUsage,
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in nil }
        )
        XCTAssertEqual(normal.appCount, 5)
    }

    func test_spatialMemoryMode_noPins_keepsFullFixedEmptyWheel() {
        for slotCount in [4, 8, 12] {
            let snapshot = WheelSlotResolver.resolve(
                slotCount: slotCount,
                frequencyProfile: .mfuOnly,
                pinnedBundleIDs: Array(repeating: nil, count: slotCount),
                usageRecords: heavyUsage,
                identityOverride: { _ in nil },
                appRef: { AppRef(bundleID: $0, name: $0) },
                extractColor: { _ in nil },
                spatialMemoryMode: true
            )
            XCTAssertEqual(snapshot.displaySlotCount, slotCount)
            XCTAssertEqual(snapshot.displaySlotCount, snapshot.configuredSlotCount)
            XCTAssertEqual(snapshot.appCount, 0)
            XCTAssertTrue(snapshot.slots.allSatisfy { $0.app == nil })
        }
    }

    func test_spatialMemoryMode_placementIgnoresUsageChanges() {
        let pins: [String?] = ["com.apple.Mail", nil, nil, "com.apple.Notes"]
        func resolve(_ records: [UsageRecord]) -> [String?] {
            WheelSlotResolver.resolve(
                slotCount: 4,
                frequencyProfile: .balanced,
                pinnedBundleIDs: pins,
                usageRecords: records,
                identityOverride: { _ in nil },
                appRef: { AppRef(bundleID: $0, name: $0) },
                extractColor: { _ in nil },
                spatialMemoryMode: true
            ).slots.map { $0.app?.bundleID }
        }
        XCTAssertEqual(resolve([]), pins)
        XCTAssertEqual(resolve(heavyUsage), pins)
        XCTAssertEqual(resolve(heavyUsage.reversed()), pins)
    }

    func test_spatialMemoryMode_hueConflictResolutionIgnoresUsageChanges() {
        let now = Date()
        let pins: [String?] = ["com.example.Alpha", "com.example.Beta", nil, nil]
        let identicalBlue = IdentityColor(lightness: 0.65, chroma: 0.20, hue: 240)

        let alphaHeavy = [
            UsageRecord(app: AppRef(bundleID: "com.example.Alpha", name: "Alpha"), activations: 20, lastUsed: now),
            UsageRecord(app: AppRef(bundleID: "com.example.Beta", name: "Beta"), activations: 1, lastUsed: now.addingTimeInterval(-3600)),
        ]
        let betaHeavy = [
            UsageRecord(app: AppRef(bundleID: "com.example.Alpha", name: "Alpha"), activations: 1, lastUsed: now.addingTimeInterval(-3600)),
            UsageRecord(app: AppRef(bundleID: "com.example.Beta", name: "Beta"), activations: 20, lastUsed: now),
        ]

        func resolveHues(_ records: [UsageRecord]) -> [Double] {
            WheelSlotResolver.resolve(
                slotCount: 4,
                frequencyProfile: .mfuOnly,
                pinnedBundleIDs: pins,
                usageRecords: records,
                identityOverride: { _ in nil },
                appRef: { AppRef(bundleID: $0, name: $0) },
                extractColor: { _ in identicalBlue },
                spatialMemoryMode: true
            ).slots.prefix(2).map(\.identityColor.hue)
        }

        XCTAssertEqual(resolveHues(alphaHeavy), resolveHues(betaHeavy))
    }

    func test_spatialMemoryMode_ignoredForRunningDockApps() {
        let snapshot = WheelSlotResolver.resolve(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            usageRecords: [],
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in nil },
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.apple.Safari", "com.apple.Terminal"],
            spatialMemoryMode: true
        )
        XCTAssertEqual(snapshot.slots.map { $0.app?.bundleID }, ["com.apple.Safari", "com.apple.Terminal"])
    }

    // MARK: - Wave-14 clamping, blank bundle IDs, and duplicate pins

    func test_maxEnvelopeSlotCount_clampsSlotCountAndIgnoresBlankBundleIDs() {
        var tinyUsage = BindingProfile(name: "Tiny", pinnedBundleIDs: [], slotCount: 4, slotSource: .usageAndPins)
        tinyUsage.slotCount = 1
        XCTAssertEqual(
            WheelSlotResolver.maxEnvelopeSlotCount(across: [tinyUsage], runningBundleIDs: []),
            4
        )

        var hugeUsage = BindingProfile(name: "Huge", pinnedBundleIDs: [], slotCount: 12, slotSource: .usageAndPins)
        hugeUsage.slotCount = 99
        XCTAssertEqual(
            WheelSlotResolver.maxEnvelopeSlotCount(across: [hugeUsage], runningBundleIDs: []),
            12
        )

        // Blank pins and blank running bundle IDs must be ignored so envelope matches resolve().
        var blankDock = BindingProfile(
            name: "BlankDock",
            pinnedBundleIDs: ["", "   ", "\n\t", nil],
            slotCount: 6,
            slotSource: .runningDockApps
        )
        blankDock.slotCount = 2
        let blankRunning = ["", "   ", "\t\n", "com.apple.Safari"]
        XCTAssertEqual(
            WheelSlotResolver.maxEnvelopeSlotCount(across: [blankDock], runningBundleIDs: blankRunning),
            1
        )

        // One real pin with mutated slotCount=2 clamps userMaxN to 4, matching resolve().
        var pinnedDock = BindingProfile(
            name: "PinnedDock",
            pinnedBundleIDs: ["com.apple.Safari", "com.apple.Safari", "  ", nil],
            slotCount: 4,
            slotSource: .runningDockApps
        )
        pinnedDock.slotCount = 2
        XCTAssertEqual(
            WheelSlotResolver.maxEnvelopeSlotCount(across: [pinnedDock], runningBundleIDs: ["", "com.apple.Notes"]),
            4
        )
    }

    func test_resolve_ignoresBlankBundleIDsAndDeduplicatesDuplicatePins() {
        let records = [
            record("com.example.mail", name: "Mail", activations: 30, minutesAgo: 1),
            record("com.example.notes", name: "Notes", activations: 20, minutesAgo: 2),
        ]

        // .usageAndPins: blank pins and duplicate pin slots become unpinned and receive usage apps.
        let usageSnapshot = WheelSlotResolver.resolve(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: ["", "com.example.figma", "   ", "com.example.figma"],
            usageRecords: records,
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in nil }
        )
        XCTAssertEqual(usageSnapshot.displaySlotCount, 4)
        XCTAssertEqual(usageSnapshot.slots[0].app?.bundleID, "com.example.mail")
        XCTAssertFalse(usageSnapshot.slots[0].isPinned)
        XCTAssertEqual(usageSnapshot.slots[1].app?.bundleID, "com.example.figma")
        XCTAssertTrue(usageSnapshot.slots[1].isPinned)
        XCTAssertEqual(usageSnapshot.slots[2].app?.bundleID, "com.example.notes")
        XCTAssertFalse(usageSnapshot.slots[2].isPinned)
        XCTAssertNil(usageSnapshot.slots[3].app)
        XCTAssertEqual(
            usageSnapshot.slots.filter { $0.app?.bundleID == "com.example.figma" }.count,
            1
        )

        // All-blank pins act as no-pins (dynamic apps + 1).
        let onlyBlankPins = WheelSlotResolver.resolve(
            slotCount: 6,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: ["", "   ", "\n", nil, nil, nil],
            usageRecords: [records[0]],
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in nil }
        )
        XCTAssertEqual(onlyBlankPins.displaySlotCount, 2)
        XCTAssertEqual(onlyBlankPins.slots[0].app?.bundleID, "com.example.mail")
        XCTAssertNil(onlyBlankPins.slots[1].app)

        // Spatial Memory Mode: blank and duplicate pins stay empty.
        let spatialSnapshot = WheelSlotResolver.resolve(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: ["  ", "com.example.figma", "com.example.figma", ""],
            usageRecords: records,
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in nil },
            spatialMemoryMode: true
        )
        XCTAssertEqual(spatialSnapshot.slots.map { $0.app?.bundleID }, [nil, "com.example.figma", nil, nil])
        XCTAssertEqual(spatialSnapshot.slots.map(\.isPinned), [false, true, false, false])

        // .runningDockApps: blank pins, duplicate pins, and blank running IDs are filtered/deduped.
        let dockSnapshot = WheelSlotResolver.resolve(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.figma", "com.example.figma", "  ", nil],
            usageRecords: [],
            identityOverride: { _ in nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { _ in nil },
            slotSource: .runningDockApps,
            runningBundleIDs: ["", "  ", "com.apple.Safari", "com.example.figma", "com.apple.Notes", "com.apple.Mail", "com.apple.Terminal"]
        )
        XCTAssertEqual(
            dockSnapshot.slots.map { $0.app?.bundleID },
            ["com.example.figma", "com.apple.Safari", "com.apple.Notes", "com.apple.Mail", "com.apple.Terminal"]
        )
        XCTAssertEqual(dockSnapshot.slots.map(\.isPinned), [true, false, false, false, false])
    }

    // MARK: - Batch 133 / Wave-52: Normalize usageRecords & filter activations <= 0

    func test_resolve_normalizesUsageRecords_filtersBlocklistAndNonPositiveActivations_andPreventsPaddedDuplicates() {
        let notesColor = color(hue: 120)
        let mailColor = color(hue: 220)
        let records = [
            // Padded blocklist entry must be excluded.
            record("  com.apple.dock \n", name: "Dock", activations: 99, minutesAgo: 1),
            // Padded duplicate of pinned app must NOT be duplicated into an auto-filled slot.
            record(" com.apple.Safari ", name: "Safari", activations: 80, minutesAgo: 1),
            // Blank bundle IDs must be excluded.
            record("", name: "Empty", activations: 70, minutesAgo: 1),
            record("   \t\n ", name: "Whitespace", activations: 60, minutesAgo: 1),
            // Zero and negative activation counts must be excluded.
            record("com.example.zero", name: "Zero", activations: 0, minutesAgo: 1),
            record("com.example.negative", name: "Negative", activations: -5, minutesAgo: 1),
            // Padded + canonical records for the same app merge (15 + 10 = 25 > Mail's 20) and keep trimmed bundleID.
            record("  com.apple.Notes \n", name: "Notes", activations: 15, minutesAgo: 2),
            record("com.apple.Notes", name: "Notes", activations: 10, minutesAgo: 3),
            record("com.apple.Mail", name: "Mail", activations: 20, minutesAgo: 4),
        ]

        let snapshot = WheelSlotResolver.resolve(
            slotCount: 4,
            frequencyProfile: .mfuOnly,
            pinnedBundleIDs: [nil, nil, "com.apple.Safari", nil],
            usageRecords: records,
            identityOverride: { $0 == "com.apple.Notes" ? notesColor : nil },
            appRef: { AppRef(bundleID: $0, name: $0) },
            extractColor: { $0 == "com.apple.Mail" ? mailColor : nil }
        )

        XCTAssertEqual(snapshot.displaySlotCount, 4)
        // Slot 0: Notes (merged 15+10=25 activations, trimmed ID, override matched).
        XCTAssertEqual(snapshot.slots[0].app?.bundleID, "com.apple.Notes")
        XCTAssertFalse(snapshot.slots[0].isPinned)
        XCTAssertEqual(snapshot.slots[0].identityColor.hue, 120, accuracy: 0.001)
        // Slot 1: Mail (20 activations).
        XCTAssertEqual(snapshot.slots[1].app?.bundleID, "com.apple.Mail")
        XCTAssertFalse(snapshot.slots[1].isPinned)
        // Slot 2: Pinned Safari (appears once only).
        XCTAssertEqual(snapshot.slots[2].app?.bundleID, "com.apple.Safari")
        XCTAssertTrue(snapshot.slots[2].isPinned)
        // Slot 3: Empty (dock, blank, zero, negative, and duplicate Safari were all excluded).
        XCTAssertNil(snapshot.slots[3].app)
        XCTAssertEqual(
            snapshot.slots.filter { $0.app?.bundleID == "com.apple.Safari" }.count,
            1
        )
    }

    // MARK: - Batch 166 / Wave-68: Full-history hue-conflict ranking beyond userMaxN

    func test_runningDockApps_multiRingHueConflict_preservesUsagePriorityBeyondUserMaxN() {
        // 16 running apps with slotCount = 8 (multi-ring 16 slots):
        // Rank #1 has 160 activations / 1m ago down to rank #16 with 10 activations / 16m ago.
        // Place lower-ranked app #15 BEFORE app #10 in `runningBundleIDs` so slot-index
        // tie-breaking would have let #15 steal #10's hue if ranking were truncated at userMaxN.
        let rankedIDs = (1...16).map { "com.example.app\($0)" }
        let records: [UsageRecord] = rankedIDs.enumerated().map { idx, id in
            record(id, name: "App\(idx + 1)", activations: (16 - idx) * 10, minutesAgo: Double(idx + 1))
        }

        let app10 = "com.example.app10"
        let app15 = "com.example.app15"
        var runningOrder = rankedIDs.filter { $0 != app10 && $0 != app15 }
        runningOrder.insert(app15, at: 0) // slot 0 (earlier slot index, lower usage rank #15)
        runningOrder.append(app10)        // slot 15 (later slot index, higher usage rank #10)

        let collidingBlue = color(hue: 210)
        let expectedShift = 360.0 / 16.0 * 0.4 // 9.0°

        for profile in FrequencyProfile.allCases {
            let snapshot = WheelSlotResolver.resolve(
                slotCount: 8,
                frequencyProfile: profile,
                pinnedBundleIDs: Array(repeating: nil, count: 8),
                usageRecords: records,
                identityOverride: { _ in nil },
                appRef: { AppRef(bundleID: $0, name: $0) },
                extractColor: { ($0 == app10 || $0 == app15) ? collidingBlue : nil },
                slotSource: .runningDockApps,
                runningBundleIDs: runningOrder
            )

            XCTAssertEqual(snapshot.displaySlotCount, 16, "profile=\(profile)")
            let slot15 = snapshot.slots[0]
            let slot10 = snapshot.slots[15]
            XCTAssertEqual(slot15.app?.bundleID, app15, "profile=\(profile)")
            XCTAssertEqual(slot10.app?.bundleID, app10, "profile=\(profile)")
            XCTAssertEqual(
                slot10.identityColor.hue,
                210,
                accuracy: 0.001,
                "Higher-ranked #10 must keep original hue for profile=\(profile)"
            )
            XCTAssertEqual(
                slot15.identityColor.hue,
                210 + expectedShift,
                accuracy: 0.001,
                "Lower-ranked #15 must shift hue for profile=\(profile)"
            )
        }
    }

    func test_usageAndPins_pinnedAppsRankedBeyondUserMaxN_preserveUsagePriorityOnHueConflict() {
        // 12 tracked apps with slotCount = 8:
        // Pin #12 at slot 0 and #10 at slot 1 (both ranked beyond userMaxN = 8, with #12 at the
        // earlier slot index). Unpinned slots 2...7 autofill with the top-6 usage apps.
        let rankedIDs = (1...12).map { "com.example.app\($0)" }
        let records: [UsageRecord] = rankedIDs.enumerated().map { idx, id in
            record(id, name: "App\(idx + 1)", activations: (12 - idx) * 10, minutesAgo: Double(idx + 1))
        }

        let app10 = "com.example.app10"
        let app12 = "com.example.app12"
        var pins: [String?] = Array(repeating: nil, count: 8)
        pins[0] = app12 // slot 0 (earlier slot index, lower usage rank #12)
        pins[1] = app10 // slot 1 (later slot index, higher usage rank #10)

        let collidingBlue = color(hue: 210)
        let expectedShift = 360.0 / 8.0 * 0.4 // 18.0°

        for profile in FrequencyProfile.allCases {
            let snapshot = WheelSlotResolver.resolve(
                slotCount: 8,
                frequencyProfile: profile,
                pinnedBundleIDs: pins,
                usageRecords: records,
                identityOverride: { _ in nil },
                appRef: { AppRef(bundleID: $0, name: $0) },
                extractColor: { ($0 == app10 || $0 == app12) ? collidingBlue : nil },
                slotSource: .usageAndPins
            )

            XCTAssertEqual(snapshot.displaySlotCount, 8, "profile=\(profile)")
            XCTAssertEqual(snapshot.slots[0].app?.bundleID, app12, "profile=\(profile)")
            XCTAssertEqual(snapshot.slots[1].app?.bundleID, app10, "profile=\(profile)")
            XCTAssertTrue(snapshot.slots[0].isPinned)
            XCTAssertTrue(snapshot.slots[1].isPinned)
            // Autofill slots 2...7 still receive top-6 unpinned apps from HaloEngine.
            XCTAssertEqual(
                snapshot.slots[2..<8].compactMap { $0.app?.bundleID },
                Array(rankedIDs.prefix(6)),
                "profile=\(profile) autofill order must be preserved"
            )
            XCTAssertEqual(
                snapshot.slots[1].identityColor.hue,
                210,
                accuracy: 0.001,
                "Higher-ranked pinned #10 must keep original hue for profile=\(profile)"
            )
            XCTAssertEqual(
                snapshot.slots[0].identityColor.hue,
                210 + expectedShift,
                accuracy: 0.001,
                "Lower-ranked pinned #12 must shift hue for profile=\(profile)"
            )
        }
    }
}
