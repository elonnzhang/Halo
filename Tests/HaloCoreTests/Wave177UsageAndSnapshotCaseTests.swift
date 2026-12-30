import XCTest
@testable import HaloCore

final class Wave177UsageAndSnapshotCaseTests: XCTestCase {
    private final class AtomicWriteCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        func increment() {
            lock.lock()
            count += 1
            lock.unlock()
        }

        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }
    }

    // MARK: - 1. HaloEngine.canonicalise & HaloEngine.top

    func test_haloEngine_canonicaliseAndTop_mergesCaseVariantsAndDeduplicatesPins() {
        let t1 = Date(timeIntervalSince1970: 1_700_000)
        let t2 = t1.addingTimeInterval(120)
        let t3 = t1.addingTimeInterval(240)

        // 1. Strictly newer timestamp picks the canonical bundleID and preserves real display name
        //    even when the newer case-variant record only carries a raw bundleID placeholder.
        let olderMixed = UsageRecord(
            app: AppRef(bundleID: "com.apple.Safari", name: "Safari"),
            activations: 4,
            lastUsed: t1
        )
        let newerLower = UsageRecord(
            app: AppRef(bundleID: " com.apple.safari ", name: "COM.APPLE.SAFARI"),
            activations: 6,
            lastUsed: t2
        )
        for perm in [[olderMixed, newerLower], [newerLower, olderMixed]] {
            let canonical = HaloEngine.canonicalise(perm)
            XCTAssertEqual(canonical.count, 1)
            XCTAssertEqual(canonical[0].app, AppRef(bundleID: "com.apple.safari", name: "Safari"))
            XCTAssertEqual(canonical[0].activations, 10)
            XCTAssertEqual(canonical[0].lastUsed, t2)
        }

        // 2. Equal timestamps (and both non-finite timestamps) break canonical bundleID ties
        //    via lexicographically smaller trimmed bundleID (`"COM.APPLE.NOTES" < "com.apple.Notes" < "com.apple.notes"`).
        let eqLower = UsageRecord(
            app: AppRef(bundleID: "com.apple.notes", name: "Notes"),
            activations: 3,
            lastUsed: t2
        )
        let eqMixed = UsageRecord(
            app: AppRef(bundleID: "com.apple.Notes", name: "Notes"),
            activations: 5,
            lastUsed: t2
        )
        let eqUpper = UsageRecord(
            app: AppRef(bundleID: "COM.APPLE.NOTES", name: "Notes"),
            activations: 2,
            lastUsed: t2
        )
        let eqPermutations: [[UsageRecord]] = [
            [eqLower, eqMixed, eqUpper],
            [eqUpper, eqLower, eqMixed],
            [eqMixed, eqUpper, eqLower],
        ]
        for perm in eqPermutations {
            let canonical = HaloEngine.canonicalise(perm)
            XCTAssertEqual(canonical.count, 1)
            XCTAssertEqual(canonical[0].app, AppRef(bundleID: "COM.APPLE.NOTES", name: "Notes"))
            XCTAssertEqual(canonical[0].activations, 10)
            XCTAssertEqual(canonical[0].lastUsed, t2)
        }

        // Non-finite dates tie-break deterministically by `<` as well.
        let nanA = UsageRecord(
            app: AppRef(bundleID: "com.example.tool", name: "Tool"),
            activations: 2,
            lastUsed: Date(timeIntervalSinceReferenceDate: .nan)
        )
        let infB = UsageRecord(
            app: AppRef(bundleID: "com.example.Tool", name: "Tool"),
            activations: 3,
            lastUsed: Date(timeIntervalSinceReferenceDate: .infinity)
        )
        let mergedNonFiniteAB = HaloEngine.canonicalise([nanA, infB])
        let mergedNonFiniteBA = HaloEngine.canonicalise([infB, nanA])
        XCTAssertEqual(mergedNonFiniteAB.count, 1)
        XCTAssertEqual(mergedNonFiniteBA.count, 1)
        XCTAssertEqual(mergedNonFiniteAB[0].app, AppRef(bundleID: "com.example.Tool", name: "Tool"))
        XCTAssertEqual(mergedNonFiniteBA[0].app, AppRef(bundleID: "com.example.Tool", name: "Tool"))
        XCTAssertEqual(mergedNonFiniteAB[0].activations, 5)
        XCTAssertEqual(mergedNonFiniteBA[0].activations, 5)

        // 3. `top(n:from:)` deduplicates case-variant pins AND never duplicates a pinned app
        //    whose usage records differ only in case, preserving trimmed original pin casing.
        let engine = HaloEngine(
            profile: .balanced,
            pinned: [
                AppRef(bundleID: " com.apple.Safari ", name: "Safari"),
                AppRef(bundleID: "com.apple.safari", name: "Safari Duplicate"),
                AppRef(bundleID: "COM.APPLE.SAFARI", name: "Safari Upper Duplicate"),
            ]
        )
        let records = [
            UsageRecord(app: AppRef(bundleID: "com.apple.safari", name: "Safari"), activations: 100, lastUsed: t3),
            UsageRecord(app: AppRef(bundleID: "COM.APPLE.SAFARI", name: "Safari"), activations: 50, lastUsed: t2),
            UsageRecord(app: AppRef(bundleID: "com.apple.mail", name: "Mail"), activations: 20, lastUsed: t2),
            UsageRecord(app: AppRef(bundleID: "com.apple.Mail", name: "Mail"), activations: 15, lastUsed: t3),
            UsageRecord(app: AppRef(bundleID: "com.apple.Notes", name: "Notes"), activations: 10, lastUsed: t1),
        ]
        for profile in FrequencyProfile.allCases {
            let profEngine = HaloEngine(profile: profile, pinned: engine.pinned)
            let forward = profEngine.top(n: 4, from: records)
            let reversed = profEngine.top(n: 4, from: Array(records.reversed()))
            XCTAssertEqual(forward, reversed, "profile=\(profile)")
            XCTAssertEqual(
                forward.map(\.bundleID),
                ["com.apple.Safari", "com.apple.Mail", "com.apple.Notes"],
                "profile=\(profile)"
            )
            XCTAssertEqual(forward[0], AppRef(bundleID: "com.apple.Safari", name: "Safari"))
        }
    }

    // MARK: - 2. UsageStore case-insensitive record, merge, and compact

    func test_usageStore_recordMergeAndCompact_consolidatesCaseVariants() throws {
        struct RawEntry: Codable {
            let app: AppRef
            let stamps: [Date]
        }
        struct RawBlob: Codable {
            let entries: [RawEntry]
            let names: [String: String]
        }

        let t1 = Date(timeIntervalSince1970: 2_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t1.addingTimeInterval(120)
        let now = t3.addingTimeInterval(30)

        // Part A: Cross-case `recordActivation(of:)` preserves prior display name,
        //         strips stale case-variant keys from `blob.names`, and stays single-bucket on disk.
        do {
            var current = t1
            let defaults = makeIsolatedDefaults()
            let store = UsageStore(defaults: defaults, clock: { current })

            store.recordActivation(of: AppRef(bundleID: "com.apple.Safari", name: "Safari"))
            current = t2
            // Blank display name under different case preserves "Safari" and updates canonical key.
            store.recordActivation(of: AppRef(bundleID: " com.apple.safari ", name: "   "))
            current = t3
            // Raw placeholder under uppercase must not clobber "Safari" or leave stale names keys.
            store.recordActivation(of: AppRef(bundleID: "COM.APPLE.SAFARI", name: "com.apple.safari"))
            store.flush()

            for records in [store.allRecords(), UsageStore(defaults: defaults, clock: { current }).allRecords()] {
                XCTAssertEqual(records.count, 1)
                XCTAssertEqual(records[0].app, AppRef(bundleID: "COM.APPLE.SAFARI", name: "Safari"))
                XCTAssertEqual(records[0].activations, 3)
                XCTAssertEqual(records[0].lastUsed, t3)
            }

            let payload = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
            let decoded = try JSONDecoder().decode(RawBlob.self, from: payload)
            XCTAssertEqual(decoded.entries.count, 1)
            XCTAssertEqual(decoded.entries[0].app, AppRef(bundleID: "COM.APPLE.SAFARI", name: "Safari"))
            XCTAssertEqual(decoded.entries[0].stamps, [t1, t2, t3])
            XCTAssertEqual(decoded.names, ["COM.APPLE.SAFARI": "Safari"])
        }

        // Part B: Legacy raw JSON blob with case-variant timestamps & names consolidates cleanly
        //         across both entry orderings, and a second `compact()` is strictly zero-write idempotent.
        let orderings: [[RawEntry]] = [
            [
                RawEntry(app: AppRef(bundleID: "com.apple.Safari", name: "Safari"), stamps: [t1]),
                RawEntry(app: AppRef(bundleID: " com.apple.safari ", name: "   "), stamps: [t3]),
                RawEntry(app: AppRef(bundleID: "COM.APPLE.SAFARI", name: "com.apple.safari"), stamps: [t2]),
                // Equal-timestamp case variants must tie-break by `<` ("com.apple.Notes" < "com.apple.notes").
                RawEntry(app: AppRef(bundleID: "com.apple.notes", name: "Notes"), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: "com.apple.Notes", name: "Notes"), stamps: [t2]),
            ],
            [
                RawEntry(app: AppRef(bundleID: "com.apple.Notes", name: "Notes"), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: "com.apple.notes", name: "Notes"), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: "COM.APPLE.SAFARI", name: "com.apple.safari"), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: " com.apple.safari ", name: "   "), stamps: [t3]),
                RawEntry(app: AppRef(bundleID: "com.apple.Safari", name: "Safari"), stamps: [t1]),
            ],
        ]

        for entries in orderings {
            let defaults = makeIsolatedDefaults()
            let legacyBlob = RawBlob(
                entries: entries,
                names: [
                    "com.apple.Safari": "Safari",
                    "COM.APPLE.SAFARI": "com.apple.safari",
                    " com.apple.notes ": "Notes",
                    "com.apple.notes": "Notes",
                ]
            )
            defaults.set(try JSONEncoder().encode(legacyBlob), forKey: UsageStore.storageKey)

            let store = UsageStore(defaults: defaults, clock: { now })
            let beforeCompact = store.allRecords()
            XCTAssertEqual(beforeCompact.count, 2)
            XCTAssertEqual(beforeCompact[0].app, AppRef(bundleID: "com.apple.Notes", name: "Notes"))
            XCTAssertEqual(beforeCompact[0].activations, 2)
            XCTAssertEqual(beforeCompact[0].lastUsed, t2)
            XCTAssertEqual(beforeCompact[1].app, AppRef(bundleID: "com.apple.safari", name: "Safari"))
            XCTAssertEqual(beforeCompact[1].activations, 3)
            XCTAssertEqual(beforeCompact[1].lastUsed, t3)

            let writes = AtomicWriteCounter()
            let observer = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: defaults,
                queue: nil
            ) { _ in
                writes.increment()
            }
            defer { NotificationCenter.default.removeObserver(observer) }

            store.compact()
            store.flush()
            XCTAssertGreaterThanOrEqual(writes.value, 1)

            let compactedData = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
            let decoded = try JSONDecoder().decode(RawBlob.self, from: compactedData)
            XCTAssertEqual(decoded.entries.count, 2)
            XCTAssertEqual(decoded.entries[0].app, AppRef(bundleID: "com.apple.Notes", name: "Notes"))
            XCTAssertEqual(decoded.entries[0].stamps, [t2, t2])
            XCTAssertEqual(decoded.entries[1].app, AppRef(bundleID: "com.apple.safari", name: "Safari"))
            XCTAssertEqual(decoded.entries[1].stamps, [t1, t2, t3])
            XCTAssertEqual(
                decoded.names,
                [
                    "com.apple.Notes": "Notes",
                    "com.apple.safari": "Safari",
                ]
            )

            // Reloaded records match pre-compact records identically.
            let reloaded = UsageStore(defaults: defaults, clock: { now })
            XCTAssertEqual(reloaded.allRecords(), beforeCompact)

            // Second compact (both in-memory and reloaded) must be a strict zero-write no-op.
            let writesAfterFirstCompact = writes.value
            store.compact()
            store.flush()
            reloaded.compact()
            reloaded.flush()

            XCTAssertEqual(writes.value, writesAfterFirstCompact)
            XCTAssertEqual(defaults.data(forKey: UsageStore.storageKey), compactedData)
        }
    }

    // MARK: - 3. DebugSessionSnapshot case-insensitive tokenization, counts & blocklist

    func test_debugSessionSnapshot_caseInsensitiveTokenizationCountsAndBlocklist() throws {
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let settings = SnapshotSettings(
            summonPosition: .mouse,
            doubleTapTrigger: .command,
            panelScale: 1.0,
            iconSize: 48,
            hudDiameter: 380,
            showAllProfile: true,
            autoSwitchEnabled: false,
            hapticFeedbackEnabled: true,
            directionalBeamEnabled: false
        )

        let work = BindingProfile(
            name: "Work",
            pinnedBundleIDs: ["com.apple.Safari", nil, "com.acme.Editor", nil],
            overflowPinnedBundleIDs: [
                "com.apple.safari",     // overlaps visible pin (case variant) -> excluded
                "COM.ACME.EDITOR",      // overlaps visible pin (case variant) -> excluded
                "com.apple.Notes",      // effective overflow #1
                "com.apple.notes",      // duplicate overflow (case variant) -> excluded
                " COM.APPLE.NOTES ",    // duplicate overflow (padded case variant) -> excluded
            ],
            slotCount: 4,
            triggerBundleIDs: [
                "com.apple.Safari",
                "com.apple.safari",
                "COM.APPLE.SAFARI",
                "com.acme.Editor",
                " com.acme.editor ",
            ]
        )
        let home = BindingProfile(
            name: "Home",
            pinnedBundleIDs: ["com.apple.safari", "COM.APPLE.NOTES", nil, nil],
            slotCount: 4
        )

        let actions: [String: [HaloAction]] = [
            "com.apple.safari": [
                HaloAction(label: "Bookmarks", kind: .openURL, payload: "https://example.com/1"),
            ],
            "COM.APPLE.SAFARI": [
                HaloAction(label: "History", kind: .openURL, payload: "https://example.com/2"),
            ],
            "com.acme.editor": [
                HaloAction(label: "Workspace", kind: .openFolder, payload: "~/Code"),
            ],
            "com.apple.notes": [
                HaloAction(label: "Quick Note", kind: .openFolder, payload: "~/Notes"),
            ],
            "com.unreferenced.App": [
                HaloAction(label: "Ignored", kind: .openFolder, payload: "~/Ignored"),
            ],
        ]

        let usageRecords = [
            // Case-variant system processes must be filtered out by UsageInsights.systemBundleBlocklist.
            UsageRecord(app: AppRef(bundleID: "com.apple.spotlight", name: "Spotlight"), activations: 500, lastUsed: now.addingTimeInterval(-10)),
            UsageRecord(app: AppRef(bundleID: "COM.APPLE.DOCK", name: "Dock"), activations: 400, lastUsed: now.addingTimeInterval(-15)),
            UsageRecord(app: AppRef(bundleID: " com.apple.WINDOWMANAGER ", name: "WindowManager"), activations: 300, lastUsed: now.addingTimeInterval(-20)),
            // Case-variant Safari usage records must merge and share "app-01" with Work's pinned "com.apple.Safari".
            UsageRecord(app: AppRef(bundleID: "com.apple.safari", name: "Safari"), activations: 14, lastUsed: now.addingTimeInterval(-60)),
            UsageRecord(app: AppRef(bundleID: "COM.APPLE.SAFARI", name: "Safari"), activations: 6, lastUsed: now.addingTimeInterval(-7200)),
            // Case-variant unpinned app with equal timestamps tie-breaks canonical bundleID by `<`.
            UsageRecord(app: AppRef(bundleID: "com.example.tool", name: "Tool"), activations: 5, lastUsed: now.addingTimeInterval(-300)),
            UsageRecord(app: AppRef(bundleID: "com.example.Tool", name: "Tool"), activations: 4, lastUsed: now.addingTimeInterval(-300)),
        ]

        let anonForward = DebugSessionSnapshot.make(
            profiles: [work, home],
            activeProfileID: work.id,
            actions: actions,
            usageRecords: usageRecords,
            settings: settings,
            anonymize: true,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )
        let anonReversed = DebugSessionSnapshot.make(
            profiles: [work, home],
            activeProfileID: work.id,
            actions: actions,
            usageRecords: Array(usageRecords.reversed()),
            settings: settings,
            anonymize: true,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )
        XCTAssertEqual(anonForward, anonReversed)

        // First-seen token order: Safari=app-01, Editor=app-02, Notes (overflow)=app-03, Tool (usage)=app-04.
        XCTAssertEqual(anonForward.profiles[0].pinnedSlots, ["app-01", nil, "app-02", nil])
        XCTAssertEqual(anonForward.profiles[0].overflowPinCount, 1)
        XCTAssertEqual(anonForward.profiles[0].triggerAppCount, 2)
        // Safari (2 actions across 2 case keys) + Editor (1) + Notes overflow (1) = 4.
        XCTAssertEqual(anonForward.profiles[0].customActionCount, 4)

        // Home pins case-variant Safari & Notes and reuses the exact same tokens ("app-01", "app-03").
        XCTAssertEqual(anonForward.profiles[1].pinnedSlots, ["app-01", "app-03", nil, nil])
        XCTAssertEqual(anonForward.profiles[1].customActionCount, 3)

        // Usage summary filters Spotlight/Dock/WindowManager and consolidates Safari (20) and Tool (9).
        XCTAssertEqual(
            anonForward.usageSummary,
            [
                SnapshotUsageEntry(appToken: "app-01", activations7d: 20, lastUsedBucket: .underOneHour),
                SnapshotUsageEntry(appToken: "app-04", activations7d: 9, lastUsedBucket: .underOneHour),
            ]
        )

        // Non-anonymized snapshot is also permutation-invariant for merged canonical bundleIDs.
        let plainForward = DebugSessionSnapshot.make(
            profiles: [work, home],
            activeProfileID: work.id,
            actions: actions,
            usageRecords: usageRecords,
            settings: settings,
            anonymize: false,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )
        let plainReversed = DebugSessionSnapshot.make(
            profiles: [work, home],
            activeProfileID: work.id,
            actions: actions,
            usageRecords: Array(usageRecords.reversed()),
            settings: settings,
            anonymize: false,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )
        XCTAssertEqual(plainForward, plainReversed)
        XCTAssertEqual(plainForward.usageSummary.map(\.appToken), ["com.apple.safari", "com.example.Tool"])
        XCTAssertEqual(plainForward.usageSummary.map(\.activations7d), [20, 9])

        // JSON round-trip preserves everything without leaking bundle IDs when anonymized.
        let encoded = try anonForward.encodedJSON()
        let decoded = try DebugSessionSnapshot.decode(from: encoded)
        XCTAssertEqual(decoded, anonForward)
        let json = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertFalse(json.lowercased().contains("safari"))
        XCTAssertFalse(json.lowercased().contains("spotlight"))
        XCTAssertFalse(json.lowercased().contains("dock"))
    }
}
