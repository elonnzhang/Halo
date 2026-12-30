import XCTest
@testable import HaloCore

final class UsageStoreTests: XCTestCase {
    private let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari")
    private let slack = AppRef(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")

    private func makeStore(now: Date) -> UsageStore {
        UsageStore(defaults: makeIsolatedDefaults(), clock: { now })
    }

    func test_recordActivation_incrementsCountAndUpdatesLastUsed() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let store = makeStore(now: now)

        store.recordActivation(of: safari)
        store.recordActivation(of: safari)
        store.recordActivation(of: slack)

        let records = store.allRecords()
        let safariRec = records.first { $0.app == safari }
        let slackRec = records.first { $0.app == slack }
        XCTAssertEqual(safariRec?.activations, 2)
        XCTAssertEqual(slackRec?.activations, 1)
        XCTAssertEqual(safariRec?.lastUsed, now)
    }

    func test_activationsOlderThan7Days_areDroppedFromCount() {
        var current = Date(timeIntervalSince1970: 1_000_000)
        let defaults = makeIsolatedDefaults()

        let store = UsageStore(defaults: defaults, clock: { current })

        store.recordActivation(of: safari)         // day 0
        current = current.addingTimeInterval(86_400 * 8)  // jump 8 days forward
        store.recordActivation(of: safari)         // day 8

        let records = store.allRecords()
        let safariRec = records.first { $0.app == safari }
        XCTAssertEqual(safariRec?.activations, 1,
                       "day-0 activation should fall outside the 7-day window")
    }

    func test_persistence_roundTripsAcrossInstances() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let defaults = makeIsolatedDefaults()

        let storeA = UsageStore(defaults: defaults, clock: { now })
        storeA.recordActivation(of: safari)
        storeA.recordActivation(of: safari)
        storeA.flush()

        let storeB = UsageStore(defaults: defaults, clock: { now })
        let rec = storeB.allRecords().first { $0.app == safari }
        XCTAssertEqual(rec?.activations, 2)
    }

    func test_reset_removesPersistedData_evenWithARecordJustBefore() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let defaults = makeIsolatedDefaults()

        let store = UsageStore(defaults: defaults, clock: { now })
        store.recordActivation(of: safari)
        store.flush()
        store.recordActivation(of: slack)
        store.reset()
        store.flush()

        XCTAssertNil(defaults.data(forKey: UsageStore.storageKey))
        XCTAssertTrue(store.allRecords().isEmpty)
        XCTAssertTrue(UsageStore(defaults: defaults, clock: { now }).allRecords().isEmpty)
    }

    func test_resetThenFlush_clearsMemoryAndDefaults_andAllowsCleanSubsequentRecording() {
        let initialTime = Date(timeIntervalSince1970: 1_000_000)
        var current = initialTime
        let defaults = makeIsolatedDefaults()

        let store = UsageStore(defaults: defaults, clock: { current })
        store.recordActivation(of: safari)
        store.recordActivation(of: safari)
        store.recordActivation(of: slack)
        store.flush()
        XCTAssertNotNil(defaults.data(forKey: UsageStore.storageKey))
        XCTAssertEqual(store.allRecords().count, 2)

        store.reset()
        store.flush()

        XCTAssertTrue(store.allRecords().isEmpty)
        XCTAssertNil(defaults.data(forKey: UsageStore.storageKey))
        XCTAssertTrue(UsageStore(defaults: defaults, clock: { current }).allRecords().isEmpty)

        let laterTime = initialTime.addingTimeInterval(60)
        current = laterTime
        store.recordActivation(of: slack)
        store.flush()

        let inMemory = store.allRecords()
        XCTAssertEqual(inMemory.count, 1)
        XCTAssertEqual(inMemory.first?.app, slack)
        XCTAssertEqual(inMemory.first?.activations, 1)
        XCTAssertEqual(inMemory.first?.lastUsed, laterTime)

        let reloaded = UsageStore(defaults: defaults, clock: { current }).allRecords()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.first?.app, slack)
        XCTAssertEqual(reloaded.first?.activations, 1)
        XCTAssertEqual(reloaded.first?.lastUsed, laterTime)
    }

    func test_duplicateEntryBlobInDefaults_decodesWithoutCrashingAndMergesTimestamps() throws {
        struct RawEntry: Encodable {
            let app: AppRef
            let stamps: [Date]
        }
        struct RawBlob: Encodable {
            let entries: [RawEntry]
            let names: [String: String]
        }

        let t1 = Date(timeIntervalSince1970: 1_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t1.addingTimeInterval(120)
        let now = t1.addingTimeInterval(180)
        let defaults = makeIsolatedDefaults()

        let rawBlob = RawBlob(
            entries: [
                RawEntry(app: safari, stamps: [t1]),
                RawEntry(app: slack, stamps: [t2]),
                RawEntry(app: safari, stamps: [t2, t3]),
            ],
            names: [
                safari.bundleID: safari.name,
                slack.bundleID: slack.name,
            ]
        )
        let data = try JSONEncoder().encode(rawBlob)
        defaults.set(data, forKey: UsageStore.storageKey)

        let store = UsageStore(defaults: defaults, clock: { now })
        let records = store.allRecords()

        let safariRec = records.first { $0.app.bundleID == safari.bundleID }
        let slackRec = records.first { $0.app.bundleID == slack.bundleID }
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(safariRec?.app, safari)
        XCTAssertEqual(safariRec?.activations, 3)
        XCTAssertEqual(safariRec?.lastUsed, t3)
        XCTAssertEqual(slackRec?.app, slack)
        XCTAssertEqual(slackRec?.activations, 1)
        XCTAssertEqual(slackRec?.lastUsed, t2)
    }

    func test_corruptBlobInDefaults_decodesGracefullyAndAllowsSubsequentRecording() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let defaults = makeIsolatedDefaults()
        defaults.set(Data("{corrupt-json".utf8), forKey: UsageStore.storageKey)

        let store = UsageStore(defaults: defaults, clock: { now })
        XCTAssertTrue(store.allRecords().isEmpty)

        store.recordActivation(of: safari)
        store.flush()

        let reloaded = UsageStore(defaults: defaults, clock: { now }).allRecords()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.first?.app, safari)
        XCTAssertEqual(reloaded.first?.activations, 1)
    }

    func test_renamedApp_allRecordsReturnsLatestDisplayName_inMemoryAndAfterReload() {
        let t1 = Date(timeIntervalSince1970: 1_000_000)
        let t2 = t1.addingTimeInterval(60)
        var current = t1
        let defaults = makeIsolatedDefaults()

        let oldApp = AppRef(bundleID: "com.example.renamed", name: "Old Name")
        let newApp = AppRef(bundleID: "com.example.renamed", name: "New Name")

        let store = UsageStore(defaults: defaults, clock: { current })
        store.recordActivation(of: oldApp)
        current = t2
        store.recordActivation(of: newApp)

        let inMemory = store.allRecords().filter { $0.app.bundleID == oldApp.bundleID }
        XCTAssertEqual(inMemory.count, 1)
        XCTAssertEqual(inMemory.first?.app.name, "New Name")
        XCTAssertEqual(inMemory.first?.activations, 2)
        XCTAssertEqual(inMemory.first?.lastUsed, t2)

        store.flush()

        let reloaded = UsageStore(defaults: defaults, clock: { current })
            .allRecords()
            .filter { $0.app.bundleID == oldApp.bundleID }
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.first?.app.name, "New Name")
        XCTAssertEqual(reloaded.first?.activations, 2)
        XCTAssertEqual(reloaded.first?.lastUsed, t2)
    }

    func test_renamedAppWithEmptyNamesMap_tieBreaksDeterministicallyByNewestTimestamp() throws {
        struct RawEntry: Encodable {
            let app: AppRef
            let stamps: [Date]
        }
        struct RawBlob: Encodable {
            let entries: [RawEntry]
            let names: [String: String]
        }

        let t1 = Date(timeIntervalSince1970: 1_000_000)
        let t2 = t1.addingTimeInterval(300)
        let now = t2.addingTimeInterval(60)
        let bundleID = "com.example.legacy-renamed"
        let olderApp = AppRef(bundleID: bundleID, name: "Legacy Name")
        let newerApp = AppRef(bundleID: bundleID, name: "Current Name")

        // Verify both entry orders across repeated reloads to rule out Dictionary iteration order.
        let orderings: [[RawEntry]] = [
            [RawEntry(app: olderApp, stamps: [t1]), RawEntry(app: newerApp, stamps: [t2])],
            [RawEntry(app: newerApp, stamps: [t2]), RawEntry(app: olderApp, stamps: [t1])],
        ]

        for entries in orderings {
            let defaults = makeIsolatedDefaults()
            let data = try JSONEncoder().encode(RawBlob(entries: entries, names: [:]))
            defaults.set(data, forKey: UsageStore.storageKey)

            for _ in 0..<20 {
                let records = UsageStore(defaults: defaults, clock: { now })
                    .allRecords()
                    .filter { $0.app.bundleID == bundleID }
                XCTAssertEqual(records.count, 1)
                XCTAssertEqual(records.first?.app.name, "Current Name")
                XCTAssertEqual(records.first?.activations, 2)
                XCTAssertEqual(records.first?.lastUsed, t2)
            }
        }

        // Equal timestamps tie-break deterministically by lexicographical name regardless of entry order.
        let equalOrderings: [[RawEntry]] = [
            [RawEntry(app: olderApp, stamps: [t1]), RawEntry(app: newerApp, stamps: [t1])],
            [RawEntry(app: newerApp, stamps: [t1]), RawEntry(app: olderApp, stamps: [t1])],
        ]
        for entries in equalOrderings {
            let defaults = makeIsolatedDefaults()
            let data = try JSONEncoder().encode(RawBlob(entries: entries, names: [:]))
            defaults.set(data, forKey: UsageStore.storageKey)
            for _ in 0..<20 {
                let records = UsageStore(defaults: defaults, clock: { now })
                    .allRecords()
                    .filter { $0.app.bundleID == bundleID }
                XCTAssertEqual(records.count, 1)
                XCTAssertEqual(records.first?.app.name, max(olderApp.name, newerApp.name))
                XCTAssertEqual(records.first?.activations, 2)
                XCTAssertEqual(records.first?.lastUsed, t1)
            }
        }
    }

    func test_concurrentActivationsAndFlush_persistsAllRecordsWithoutDeadlock() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let defaults = makeIsolatedDefaults()
        let store = UsageStore(defaults: defaults, clock: { now })
        let app = safari
        let iterations = 20

        let group = DispatchGroup()
        let workerQueue = DispatchQueue(label: "test.usage-store.concurrent", attributes: .concurrent)

        for _ in 0..<iterations {
            group.enter()
            workerQueue.async {
                store.recordActivation(of: app)
                group.leave()
            }
            group.enter()
            workerQueue.async {
                store.flush()
                group.leave()
            }
        }
        group.wait()
        store.flush()

        let reloaded = UsageStore(defaults: defaults, clock: { now }).allRecords()
        let rec = reloaded.first { $0.app == app }
        XCTAssertEqual(rec?.activations, iterations)
    }

    func test_concurrentActivationsResetAndFlush_remainsConsistentWithoutDeadlock() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let defaults = makeIsolatedDefaults()
        let store = UsageStore(defaults: defaults, clock: { now })
        let app = safari

        let group = DispatchGroup()
        let workerQueue = DispatchQueue(label: "test.usage-store.reset-stress", attributes: .concurrent)

        for i in 0..<24 {
            group.enter()
            workerQueue.async {
                if i.isMultiple(of: 6) {
                    store.reset()
                } else {
                    store.recordActivation(of: app)
                }
                group.leave()
            }
            group.enter()
            workerQueue.async {
                store.flush()
                group.leave()
            }
        }
        group.wait()

        // Final reset + flush must leave both memory and UserDefaults empty.
        store.reset()
        store.flush()
        XCTAssertTrue(store.allRecords().isEmpty)
        XCTAssertTrue(UsageStore(defaults: defaults, clock: { now }).allRecords().isEmpty)
    }

    func test_allRecords_isDeterministicallySortedByBundleID_inMemoryAndAfterReload() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let defaults = makeIsolatedDefaults()
        let store = UsageStore(defaults: defaults, clock: { now })

        let apps = [
            AppRef(bundleID: "com.example.z", name: "Zeta"),
            AppRef(bundleID: "com.example.a", name: "Alpha"),
            AppRef(bundleID: "com.example.m", name: "Mu"),
            AppRef(bundleID: "com.example.b", name: "Beta"),
        ]
        for app in apps {
            store.recordActivation(of: app)
        }
        // Extra activation on a later-recorded app should not affect bundleID ordering.
        store.recordActivation(of: apps[0])

        let expected = [
            "com.example.a",
            "com.example.b",
            "com.example.m",
            "com.example.z",
        ]

        for _ in 0..<20 {
            XCTAssertEqual(store.allRecords().map(\.app.bundleID), expected)
        }

        store.flush()

        for _ in 0..<20 {
            let reloaded = UsageStore(defaults: defaults, clock: { now })
            XCTAssertEqual(reloaded.allRecords().map(\.app.bundleID), expected)
        }
    }

    func test_encodedJSON_isDeterministicAcrossRepeatedRunsAndDistinctInsertionOrders() throws {
        struct DecodedEntry: Decodable {
            let app: AppRef
            let stamps: [Date]
        }
        struct DecodedBlob: Decodable {
            let entries: [DecodedEntry]
            let names: [String: String]
        }

        let now = Date(timeIntervalSince1970: 1_000_000)
        let alpha = AppRef(bundleID: "com.example.a", name: "Alpha")
        let beta = AppRef(bundleID: "com.example.b", name: "Beta")
        let mu = AppRef(bundleID: "com.example.m", name: "Mu")
        let zeta = AppRef(bundleID: "com.example.z", name: "Zeta")

        let orderings: [[AppRef]] = [
            [alpha, beta, mu, zeta],
            [zeta, mu, beta, alpha],
            [mu, alpha, zeta, beta],
            [beta, zeta, alpha, mu],
        ]

        var baselineData: Data?
        for order in orderings {
            for _ in 0..<5 {
                let defaults = makeIsolatedDefaults()
                let store = UsageStore(defaults: defaults, clock: { now })
                for app in order {
                    store.recordActivation(of: app)
                }
                store.flush()
                let encoded = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
                if let baselineData {
                    XCTAssertEqual(encoded, baselineData)
                } else {
                    baselineData = encoded
                }
            }
        }

        // Also verify same-bundleID activations with distinct names consolidate into one canonical entry on disk.
        let renamedOlder = AppRef(bundleID: "com.example.dup", name: "Alpha Name")
        let renamedNewer = AppRef(bundleID: "com.example.dup", name: "Zeta Name")
        let defaults = makeIsolatedDefaults()
        let store = UsageStore(defaults: defaults, clock: { now })
        store.recordActivation(of: zeta)
        store.recordActivation(of: renamedNewer)
        store.recordActivation(of: alpha)
        store.recordActivation(of: renamedOlder)
        store.flush()

        let firstPayload = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
        let decoded = try JSONDecoder().decode(DecodedBlob.self, from: firstPayload)
        XCTAssertEqual(
            decoded.entries.map { "\($0.app.bundleID)|\($0.app.name)" },
            [
                "com.example.a|Alpha",
                "com.example.dup|Alpha Name",
                "com.example.z|Zeta",
            ]
        )
        XCTAssertEqual(decoded.entries[1].stamps, [now, now])

        // Repeated reload + compact cycles must produce byte-identical JSON.
        for _ in 0..<10 {
            let reloaded = UsageStore(defaults: defaults, clock: { now })
            reloaded.compact()
            reloaded.flush()
            XCTAssertEqual(defaults.data(forKey: UsageStore.storageKey), firstPayload)
        }
    }

    // MARK: - Wave-14 Track A regressions (non-finite clock dates)

    func test_nonFiniteClockDates_areSanitizedAcrossRecordAllRecordsAndCompact() throws {
        for nonFiniteInterval in [Double.nan, Double.infinity, -Double.infinity] {
            let defaults = makeIsolatedDefaults()
            let badDate = Date(timeIntervalSinceReferenceDate: nonFiniteInterval)
            let before = Date()
            let store = UsageStore(defaults: defaults, clock: { badDate })

            store.recordActivation(of: safari)
            store.recordActivation(of: safari)
            store.compact()
            store.flush()
            let after = Date()

            let records = store.allRecords()
            XCTAssertEqual(records.count, 1)
            let rec = try XCTUnwrap(records.first)
            XCTAssertEqual(rec.app, safari)
            XCTAssertEqual(rec.activations, 2)
            XCTAssertTrue(rec.lastUsed.timeIntervalSinceReferenceDate.isFinite)
            XCTAssertGreaterThanOrEqual(rec.lastUsed, before.addingTimeInterval(-1))
            XCTAssertLessThanOrEqual(rec.lastUsed, after.addingTimeInterval(1))

            // Persisted JSON must be valid and reloadable cleanly.
            XCTAssertNotNil(defaults.data(forKey: UsageStore.storageKey))
            let reloaded = UsageStore(defaults: defaults, clock: { Date() }).allRecords()
            XCTAssertEqual(reloaded.count, 1)
            XCTAssertEqual(reloaded.first?.activations, 2)
        }
    }

    func test_filterRecentFiniteAndMergeRecords_dropNonFiniteTimestampsAndGuardNonFiniteNow() throws {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let recent = now.addingTimeInterval(-120)
        let stale = now.addingTimeInterval(-(UsageStore.windowSeconds + 60))
        let nanDate = Date(timeIntervalSinceReferenceDate: .nan)
        let posInf = Date(timeIntervalSinceReferenceDate: .infinity)
        let negInf = Date(timeIntervalSinceReferenceDate: -.infinity)

        // +infinity must be filtered out even though `+infinity >= cutoff` evaluates true.
        let filtered = UsageStore.filterRecentFinite([nanDate, posInf, negInf, stale, recent], now: now)
        XCTAssertEqual(filtered, [recent])

        let onlyBadApp = AppRef(bundleID: "com.example.bad", name: "Bad")
        let mixedApp = AppRef(bundleID: "com.example.mixed", name: "Mixed")
        let merged = UsageStore.mergeRecords(
            timestamps: [
                onlyBadApp: [nanDate, posInf, negInf],
                mixedApp: [posInf, recent, nanDate, stale],
            ],
            names: [:],
            now: now
        )
        XCTAssertEqual(merged.count, 1)
        let rec = try XCTUnwrap(merged.first)
        XCTAssertEqual(rec.app, mixedApp)
        XCTAssertEqual(rec.activations, 1)
        XCTAssertEqual(rec.lastUsed, recent)

        // Non-finite `now` falls back to current finite `Date()` so current timestamps survive.
        let liveNow = Date()
        for badNow in [nanDate, posInf, negInf] {
            let kept = UsageStore.filterRecentFinite([liveNow, nanDate, posInf, negInf], now: badNow)
            XCTAssertEqual(kept, [liveNow])
        }
    }

    func test_saturatingAdd_clampsAtIntMaxWithoutTrapping() {
        XCTAssertEqual(UsageStore.saturatingAdd(3, 4), 7)
        XCTAssertEqual(UsageStore.saturatingAdd(Int.max, 1), Int.max)
        XCTAssertEqual(UsageStore.saturatingAdd(Int.max - 5, 100), Int.max)
    }

    // MARK: - Wave-32: No-op UsageStore.compact() skips unnecessary UserDefaults writes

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

    func test_compact_onEmptyDefaults_writesNothing() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let defaults = makeIsolatedDefaults()
        let writes = AtomicWriteCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in
            writes.increment()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let store = UsageStore(defaults: defaults, clock: { now })
        store.compact()
        store.flush()

        XCTAssertNil(defaults.data(forKey: UsageStore.storageKey))
        XCTAssertEqual(writes.value, 0)
    }

    func test_compact_whenAllRecordsFreshAndNoOrphanedNames_skipsDefaultsWrite() throws {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var current = t0
        let defaults = makeIsolatedDefaults()

        let store = UsageStore(defaults: defaults, clock: { current })
        store.recordActivation(of: safari)
        current = t0.addingTimeInterval(3_600)
        store.recordActivation(of: slack)
        store.flush()

        let baselineData = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))

        let writes = AtomicWriteCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in
            writes.increment()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // Still within the 7-day window — neither in-memory nor reloaded compact should write.
        current = t0.addingTimeInterval(86_400 * 2)
        store.compact()
        store.flush()

        let reloaded = UsageStore(defaults: defaults, clock: { current })
        reloaded.compact()
        reloaded.flush()

        XCTAssertEqual(writes.value, 0)
        XCTAssertEqual(defaults.data(forKey: UsageStore.storageKey), baselineData)
    }

    func test_compact_withExpiredTimestamps_prunesAndPersists() throws {
        struct DecodedEntry: Decodable {
            let app: AppRef
            let stamps: [Date]
        }
        struct DecodedBlob: Decodable {
            let entries: [DecodedEntry]
            let names: [String: String]
        }

        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var current = t0
        let defaults = makeIsolatedDefaults()

        let store = UsageStore(defaults: defaults, clock: { current })
        store.recordActivation(of: safari)               // day 0 (will expire)
        current = t0.addingTimeInterval(86_400 * 3)
        store.recordActivation(of: slack)                // day 3 (stays fresh)
        store.flush()

        let beforeData = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))

        let writes = AtomicWriteCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in
            writes.increment()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // Advance to day 8 so safari is > 7 days old while slack is 5 days old.
        current = t0.addingTimeInterval(86_400 * 8)
        store.compact()
        store.flush()

        XCTAssertGreaterThanOrEqual(writes.value, 1)
        let afterData = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
        XCTAssertNotEqual(afterData, beforeData)

        let decoded = try JSONDecoder().decode(DecodedBlob.self, from: afterData)
        XCTAssertEqual(decoded.entries.map(\.app), [slack])
        XCTAssertEqual(decoded.names, [slack.bundleID: slack.name])
    }

    func test_compact_withOrphanedNames_prunesAndPersists() throws {
        struct RawEntry: Codable {
            let app: AppRef
            let stamps: [Date]
        }
        struct RawBlob: Codable {
            let entries: [RawEntry]
            let names: [String: String]
        }

        let now = Date(timeIntervalSince1970: 1_000_000)
        let defaults = makeIsolatedDefaults()
        let seeded = RawBlob(
            entries: [RawEntry(app: safari, stamps: [now])],
            names: [
                safari.bundleID: safari.name,
                "com.example.orphaned": "Orphaned App",
            ]
        )
        let seededData = try JSONEncoder().encode(seeded)
        defaults.set(seededData, forKey: UsageStore.storageKey)

        let writes = AtomicWriteCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in
            writes.increment()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let store = UsageStore(defaults: defaults, clock: { now })
        store.compact()
        store.flush()

        XCTAssertGreaterThanOrEqual(writes.value, 1)
        let persistedData = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
        let decoded = try JSONDecoder().decode(RawBlob.self, from: persistedData)
        XCTAssertEqual(decoded.entries.map(\.app), [safari])
        XCTAssertEqual(decoded.names, [safari.bundleID: safari.name])
    }

    // MARK: - Wave-53: Bundle ID normalization & display name preservation

    func test_recordActivation_blankBundleID_isIgnoredWithZeroDiskWrites() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let defaults = makeIsolatedDefaults()
        let writes = AtomicWriteCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in
            writes.increment()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let store = UsageStore(defaults: defaults, clock: { now })
        for rawID in ["", "   ", "\n\t  "] {
            store.recordActivation(of: AppRef(bundleID: rawID, name: "Ghost"))
        }
        store.flush()

        XCTAssertEqual(writes.value, 0)
        XCTAssertNil(defaults.data(forKey: UsageStore.storageKey))
        XCTAssertTrue(store.allRecords().isEmpty)
    }

    func test_paddedBundleIDs_mergeIntoCanonicalRecordAcrossRecordMergeAndAllRecords() throws {
        let t1 = Date(timeIntervalSince1970: 1_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t1.addingTimeInterval(120)
        var current = t1
        let defaults = makeIsolatedDefaults()

        let store = UsageStore(defaults: defaults, clock: { current })
        store.recordActivation(of: AppRef(bundleID: " com.apple.Safari ", name: " Safari "))
        current = t2
        store.recordActivation(of: AppRef(bundleID: "com.apple.Safari", name: "Safari"))
        current = t3
        store.recordActivation(of: AppRef(bundleID: "\tcom.apple.Safari\n", name: "Safari Tech"))
        store.flush()

        for records in [store.allRecords(), UsageStore(defaults: defaults, clock: { current }).allRecords()] {
            XCTAssertEqual(records.count, 1)
            let rec = try XCTUnwrap(records.first)
            XCTAssertEqual(rec.app, AppRef(bundleID: "com.apple.Safari", name: "Safari Tech"))
            XCTAssertEqual(rec.activations, 3)
            XCTAssertEqual(rec.lastUsed, t3)
        }

        // Direct mergeRecords: canonical key in `names` takes precedence over padded duplicate;
        // blank bundleIDs and blank names are ignored.
        let merged = UsageStore.mergeRecords(
            timestamps: [
                AppRef(bundleID: "   ", name: "Ignored"): [t3],
                AppRef(bundleID: " com.apple.Safari ", name: "Old"): [t1],
                AppRef(bundleID: "com.apple.Safari", name: "  "): [t2, t3],
                AppRef(bundleID: " com.apple.Notes ", name: "  "): [t2],
            ],
            names: [
                "   ": "Ghost",
                " com.apple.Safari ": "Padded Safari",
                "com.apple.Safari": "Canonical Safari",
                "com.apple.Notes": "   ",
                " com.apple.Notes ": " Notes ",
            ],
            now: t3
        )
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].app, AppRef(bundleID: "com.apple.Notes", name: "Notes"))
        XCTAssertEqual(merged[0].activations, 1)
        XCTAssertEqual(merged[0].lastUsed, t2)
        XCTAssertEqual(merged[1].app, AppRef(bundleID: "com.apple.Safari", name: "Canonical Safari"))
        XCTAssertEqual(merged[1].activations, 3)
        XCTAssertEqual(merged[1].lastUsed, t3)
    }

    func test_recordActivation_blankDisplayName_preservesExistingValidName() throws {
        let t1 = Date(timeIntervalSince1970: 1_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t1.addingTimeInterval(120)
        var current = t1
        let defaults = makeIsolatedDefaults()

        let store = UsageStore(defaults: defaults, clock: { current })
        store.recordActivation(of: safari)
        current = t2
        store.recordActivation(of: AppRef(bundleID: "com.apple.Safari", name: ""))
        current = t3
        store.recordActivation(of: AppRef(bundleID: " com.apple.Safari ", name: "  \n\t "))
        store.flush()

        for records in [store.allRecords(), UsageStore(defaults: defaults, clock: { current }).allRecords()] {
            XCTAssertEqual(records.count, 1)
            let rec = try XCTUnwrap(records.first)
            XCTAssertEqual(rec.app, safari)
            XCTAssertEqual(rec.activations, 3)
            XCTAssertEqual(rec.lastUsed, t3)
        }

        // First activation with blank name falls back to canonical bundleID, and a later valid name replaces it.
        let freshDefaults = makeIsolatedDefaults()
        let freshStore = UsageStore(defaults: freshDefaults, clock: { current })
        freshStore.recordActivation(of: AppRef(bundleID: " com.apple.Notes ", name: "   "))
        XCTAssertEqual(freshStore.allRecords().first?.app, AppRef(bundleID: "com.apple.Notes", name: "com.apple.Notes"))

        freshStore.recordActivation(of: AppRef(bundleID: "com.apple.Notes", name: " Notes "))
        XCTAssertEqual(freshStore.allRecords().first?.app, AppRef(bundleID: "com.apple.Notes", name: "Notes"))
        XCTAssertEqual(freshStore.allRecords().first?.activations, 2)
    }

    func test_compact_cleansAndMergesDirtyPersistedBlob_whileCleanCompactIsZeroWrite() throws {
        struct RawEntry: Codable {
            let app: AppRef
            let stamps: [Date]
        }
        struct RawBlob: Codable {
            let entries: [RawEntry]
            let names: [String: String]
        }

        let t1 = Date(timeIntervalSince1970: 1_000_000)
        let t2 = t1.addingTimeInterval(60)
        let now = t1.addingTimeInterval(120)
        let defaults = makeIsolatedDefaults()

        let dirty = RawBlob(
            entries: [
                RawEntry(app: AppRef(bundleID: "   ", name: "Blank"), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: " com.apple.Safari ", name: " Safari "), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: "com.apple.Safari", name: "Safari"), stamps: [t1]),
            ],
            names: [
                "   ": "Ghost",
                " com.apple.Safari ": "Padded Safari",
                "com.apple.Safari": "Safari",
                "com.example.orphan": "Orphan",
            ]
        )
        defaults.set(try JSONEncoder().encode(dirty), forKey: UsageStore.storageKey)

        let writes = AtomicWriteCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { _ in
            writes.increment()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let store = UsageStore(defaults: defaults, clock: { now })
        store.compact()
        store.flush()

        XCTAssertGreaterThanOrEqual(writes.value, 1)
        let cleanedData = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
        let decoded = try JSONDecoder().decode(RawBlob.self, from: cleanedData)
        XCTAssertEqual(decoded.entries.count, 1)
        XCTAssertEqual(decoded.entries[0].app, safari)
        XCTAssertEqual(decoded.entries[0].stamps, [t1, t2])
        XCTAssertEqual(decoded.names, [safari.bundleID: safari.name])

        // Second compact (in-memory and reloaded) on the now-clean blob must write zero times.
        let writesAfterClean = writes.value
        store.compact()
        store.flush()
        let reloaded = UsageStore(defaults: defaults, clock: { now })
        reloaded.compact()
        reloaded.flush()

        XCTAssertEqual(writes.value, writesAfterClean)
        XCTAssertEqual(defaults.data(forKey: UsageStore.storageKey), cleanedData)
    }

    // MARK: - Wave-59: Future clock skew capping

    func test_filterRecentFinite_retainsMinorFutureSkewAndDropsBeyondFiveMinutes() {
        XCTAssertEqual(UsageStore.maxFutureSkewSeconds, 300)

        let now = Date(timeIntervalSince1970: 2_000_000)
        let recentPast = now.addingTimeInterval(-60)
        let plus60s = now.addingTimeInterval(60)
        let plus299s = now.addingTimeInterval(299)
        let plus300s = now.addingTimeInterval(300)
        let plus301s = now.addingTimeInterval(301)
        let plusOneYear = now.addingTimeInterval(365 * 86_400)

        let filtered = UsageStore.filterRecentFinite(
            [recentPast, plus60s, plus299s, plus300s, plus301s, plusOneYear],
            now: now
        )
        XCTAssertEqual(filtered, [recentPast, plus60s, plus299s, plus300s])
    }

    func test_futureSkewedTimestamps_filteredFromAllRecordsAndPrunedByCompact() throws {
        struct RawEntry: Codable {
            let app: AppRef
            let stamps: [Date]
        }
        struct RawBlob: Codable {
            let entries: [RawEntry]
            let names: [String: String]
        }

        let now = Date(timeIntervalSince1970: 2_000_000)
        let plus60s = now.addingTimeInterval(60)
        let plus299s = now.addingTimeInterval(299)
        let plus301s = now.addingTimeInterval(301)
        let plusOneYear = now.addingTimeInterval(365 * 86_400)
        let futureOnlyApp = AppRef(bundleID: "com.example.future-only", name: "FutureApp")

        let defaults = makeIsolatedDefaults()
        let seeded = RawBlob(
            entries: [
                RawEntry(app: safari, stamps: [now, plus60s, plus299s, plus301s, plusOneYear]),
                RawEntry(app: futureOnlyApp, stamps: [plus301s, plusOneYear]),
            ],
            names: [
                safari.bundleID: safari.name,
                futureOnlyApp.bundleID: futureOnlyApp.name,
            ]
        )
        defaults.set(try JSONEncoder().encode(seeded), forKey: UsageStore.storageKey)

        let store = UsageStore(defaults: defaults, clock: { now })

        // `allRecords()` keeps minor skew (<= 300s) and drops > 300s timestamps
        // so `futureOnlyApp` cannot stay MRU #1 or inflate `safari`'s count/lastUsed.
        let records = store.allRecords()
        XCTAssertEqual(records.count, 1)
        let safariRec = try XCTUnwrap(records.first)
        XCTAssertEqual(safariRec.app, safari)
        XCTAssertEqual(safariRec.activations, 3)
        XCTAssertEqual(safariRec.lastUsed, plus299s)

        // `compact()` prunes the far-future timestamps and orphaned name on disk.
        store.compact()
        store.flush()

        let persistedData = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
        let decoded = try JSONDecoder().decode(RawBlob.self, from: persistedData)
        XCTAssertEqual(decoded.entries.count, 1)
        XCTAssertEqual(decoded.entries[0].app, safari)
        XCTAssertEqual(decoded.entries[0].stamps, [now, plus60s, plus299s])
        XCTAssertEqual(decoded.names, [safari.bundleID: safari.name])

        // Reloading from disk confirms the pruned state persists cleanly.
        let reloaded = UsageStore(defaults: defaults, clock: { now }).allRecords()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.first?.app, safari)
        XCTAssertEqual(reloaded.first?.activations, 3)
        XCTAssertEqual(reloaded.first?.lastUsed, plus299s)
    }

    // MARK: - Wave-146 F4: Consolidate renamed / re-localized entries on disk

    func test_relocalizedApp_consolidatesToSingleDiskEntryWithSortedTimestamps() throws {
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
        var current = t1
        let defaults = makeIsolatedDefaults()

        let store = UsageStore(defaults: defaults, clock: { current })
        store.recordActivation(of: AppRef(bundleID: "com.apple.finder", name: "Finder"))
        current = t2
        store.recordActivation(of: AppRef(bundleID: "com.apple.finder", name: "Finder"))
        current = t3
        store.recordActivation(of: AppRef(bundleID: "com.apple.finder", name: "访达"))
        store.compact()
        store.flush()

        let payload = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
        let decoded = try JSONDecoder().decode(RawBlob.self, from: payload)
        let finderEntries = decoded.entries.filter { $0.app.bundleID == "com.apple.finder" }
        XCTAssertEqual(finderEntries.count, 1)
        XCTAssertEqual(finderEntries[0].app, AppRef(bundleID: "com.apple.finder", name: "访达"))
        XCTAssertEqual(finderEntries[0].stamps, [t1, t2, t3])
        XCTAssertEqual(decoded.names["com.apple.finder"], "访达")

        let records = UsageStore(defaults: defaults, clock: { current }).allRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].app, AppRef(bundleID: "com.apple.finder", name: "访达"))
        XCTAssertEqual(records[0].activations, 3)
        XCTAssertEqual(records[0].lastUsed, t3)

        // Legacy persisted blob with split Finder / 访达 entries also consolidates via compact().
        let legacyDefaults = makeIsolatedDefaults()
        let legacyBlob = RawBlob(
            entries: [
                RawEntry(app: AppRef(bundleID: "com.apple.finder", name: "Finder"), stamps: [t3, t1]),
                RawEntry(app: AppRef(bundleID: "com.apple.finder", name: "访达"), stamps: [t2]),
            ],
            names: ["com.apple.finder": "访达"]
        )
        legacyDefaults.set(try JSONEncoder().encode(legacyBlob), forKey: UsageStore.storageKey)

        let legacyStore = UsageStore(defaults: legacyDefaults, clock: { t3 })
        legacyStore.compact()
        legacyStore.flush()

        let consolidatedData = try XCTUnwrap(legacyDefaults.data(forKey: UsageStore.storageKey))
        let consolidated = try JSONDecoder().decode(RawBlob.self, from: consolidatedData)
        XCTAssertEqual(consolidated.entries.count, 1)
        XCTAssertEqual(consolidated.entries[0].app, AppRef(bundleID: "com.apple.finder", name: "访达"))
        XCTAssertEqual(consolidated.entries[0].stamps, [t1, t2, t3])
        XCTAssertEqual(consolidated.names, ["com.apple.finder": "访达"])
    }

    func test_compact_expiredOldNameNeverOverridesInWindowName_andSecondCompactIsIdempotent() throws {
        struct RawEntry: Codable {
            let app: AppRef
            let stamps: [Date]
        }
        struct RawBlob: Codable {
            let entries: [RawEntry]
            let names: [String: String]
        }

        let now = Date(timeIntervalSince1970: 3_000_000)
        let expiredStamp = now.addingTimeInterval(-(UsageStore.windowSeconds + 3_600))
        let recentStamp1 = now.addingTimeInterval(-3_600)
        let recentStamp2 = now.addingTimeInterval(-60)

        let bundleID = "com.example.relocalized"
        // Use a lexicographically greater expired name ("Zeta Legacy") and empty `names`
        // so only window-first filtering prevents the expired entry from winning.
        let seeded = RawBlob(
            entries: [
                RawEntry(app: AppRef(bundleID: bundleID, name: "Zeta Legacy"), stamps: [expiredStamp]),
                RawEntry(app: AppRef(bundleID: bundleID, name: "Alpha Current"), stamps: [recentStamp2, recentStamp1]),
                RawEntry(app: AppRef(bundleID: "com.example.expired-only", name: "Gone"), stamps: [expiredStamp]),
            ],
            names: [
                "com.example.expired-only": "Gone",
            ]
        )

        let defaults = makeIsolatedDefaults()
        defaults.set(try JSONEncoder().encode(seeded), forKey: UsageStore.storageKey)

        let store = UsageStore(defaults: defaults, clock: { now })
        store.compact()
        store.flush()

        let firstPayload = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
        let decoded = try JSONDecoder().decode(RawBlob.self, from: firstPayload)
        XCTAssertEqual(decoded.entries.count, 1)
        XCTAssertEqual(decoded.entries[0].app, AppRef(bundleID: bundleID, name: "Alpha Current"))
        XCTAssertEqual(decoded.entries[0].stamps, [recentStamp1, recentStamp2])
        XCTAssertEqual(decoded.names, [bundleID: "Alpha Current"])

        // Second compact (both in-memory and freshly reloaded) must be a strict zero-write no-op.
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
        let reloaded = UsageStore(defaults: defaults, clock: { now })
        reloaded.compact()
        reloaded.flush()

        XCTAssertEqual(writes.value, 0)
        XCTAssertEqual(defaults.data(forKey: UsageStore.storageKey), firstPayload)
    }

    // MARK: - Wave-164 Batch 357: Pre-prune display name preservation & raw bundleID hygiene

    func test_recordActivation_withBlankNameAfterWindowExpiry_preservesPriorDisplayName() throws {
        struct RawEntry: Codable {
            let app: AppRef
            let stamps: [Date]
        }
        struct RawBlob: Codable {
            let entries: [RawEntry]
            let names: [String: String]
        }

        let t0 = Date(timeIntervalSince1970: 4_000_000)
        let tExpired = t0.addingTimeInterval(UsageStore.windowSeconds + 86_400)
        var current = t0
        let defaults = makeIsolatedDefaults()

        let store = UsageStore(defaults: defaults, clock: { current })
        store.recordActivation(of: AppRef(bundleID: "com.apple.Safari", name: "Safari"))
        store.flush()

        current = tExpired
        store.recordActivation(of: AppRef(bundleID: "com.apple.Safari", name: "   "))
        store.flush()

        for records in [store.allRecords(), UsageStore(defaults: defaults, clock: { current }).allRecords()] {
            XCTAssertEqual(records.count, 1)
            let rec = try XCTUnwrap(records.first)
            XCTAssertEqual(rec.app, AppRef(bundleID: "com.apple.Safari", name: "Safari"))
            XCTAssertEqual(rec.activations, 1)
            XCTAssertEqual(rec.lastUsed, tExpired)
        }

        let payload = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
        let decoded = try JSONDecoder().decode(RawBlob.self, from: payload)
        XCTAssertEqual(decoded.names, ["com.apple.Safari": "Safari"])

        // Padded dirty key in `blob.names` with expired timestamps also preserves the real name cleanly.
        let dirtyDefaults = makeIsolatedDefaults()
        let dirtyBlob = RawBlob(
            entries: [
                RawEntry(app: AppRef(bundleID: " com.apple.Safari ", name: "   "), stamps: [t0]),
            ],
            names: [
                " com.apple.Safari ": " Safari ",
            ]
        )
        dirtyDefaults.set(try JSONEncoder().encode(dirtyBlob), forKey: UsageStore.storageKey)

        let dirtyStore = UsageStore(defaults: dirtyDefaults, clock: { tExpired })
        dirtyStore.recordActivation(of: AppRef(bundleID: "com.apple.Safari", name: " \t\n "))
        dirtyStore.flush()

        let dirtyRecords = dirtyStore.allRecords()
        XCTAssertEqual(dirtyRecords.count, 1)
        XCTAssertEqual(dirtyRecords[0].app, AppRef(bundleID: "com.apple.Safari", name: "Safari"))
        XCTAssertEqual(dirtyRecords[0].activations, 1)
        XCTAssertEqual(dirtyRecords[0].lastUsed, tExpired)

        let dirtyPayload = try XCTUnwrap(dirtyDefaults.data(forKey: UsageStore.storageKey))
        let dirtyDecoded = try JSONDecoder().decode(RawBlob.self, from: dirtyPayload)
        XCTAssertEqual(dirtyDecoded.names, ["com.apple.Safari": "Safari"])

        // Corrupt raw bundleID in `blob.names` does not shadow a real timestamp display name after expiry.
        let corruptDefaults = makeIsolatedDefaults()
        let corruptBlob = RawBlob(
            entries: [
                RawEntry(app: AppRef(bundleID: "com.apple.Safari", name: "Safari"), stamps: [t0]),
            ],
            names: [
                "com.apple.Safari": "com.apple.Safari",
            ]
        )
        corruptDefaults.set(try JSONEncoder().encode(corruptBlob), forKey: UsageStore.storageKey)

        let corruptStore = UsageStore(defaults: corruptDefaults, clock: { tExpired })
        corruptStore.recordActivation(of: AppRef(bundleID: "com.apple.Safari", name: ""))
        corruptStore.flush()

        let corruptRecords = corruptStore.allRecords()
        XCTAssertEqual(corruptRecords.count, 1)
        XCTAssertEqual(corruptRecords[0].app, AppRef(bundleID: "com.apple.Safari", name: "Safari"))
        let corruptPayload = try XCTUnwrap(corruptDefaults.data(forKey: UsageStore.storageKey))
        let corruptDecoded = try JSONDecoder().decode(RawBlob.self, from: corruptPayload)
        XCTAssertEqual(corruptDecoded.names, ["com.apple.Safari": "Safari"])
    }

    func test_recordActivation_withBlankNameAndNoPriorName_doesNotPersistRawBundleIDInNamesMap() throws {
        struct RawEntry: Codable {
            let app: AppRef
            let stamps: [Date]
        }
        struct RawBlob: Codable {
            let entries: [RawEntry]
            let names: [String: String]
        }

        let t0 = Date(timeIntervalSince1970: 5_000_000)
        let t1 = t0.addingTimeInterval(60)
        var current = t0
        let bid = "com.example.brandnew"
        let defaults = makeIsolatedDefaults()

        let store = UsageStore(defaults: defaults, clock: { current })
        store.recordActivation(of: AppRef(bundleID: " \(bid) ", name: "   "))
        store.flush()

        let initialPayload = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
        let initialDecoded = try JSONDecoder().decode(RawBlob.self, from: initialPayload)
        XCTAssertNil(initialDecoded.names[bid], "blank-name activation must not persist raw bundleID in names map")
        XCTAssertTrue(initialDecoded.names.isEmpty)
        XCTAssertEqual(store.allRecords().first?.app, AppRef(bundleID: bid, name: bid))

        // Merging persisted `names` with a real-named timestamp entry is not clobbered by a raw bundleID.
        let merged = UsageStore.mergeRecords(
            timestamps: [
                AppRef(bundleID: bid, name: "Brand New App"): [t1],
            ],
            names: initialDecoded.names,
            now: t1
        )
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].app, AppRef(bundleID: bid, name: "Brand New App"))

        // Subsequent real-named activation cleanly populates `names[bid]` and consolidates records.
        current = t1
        store.recordActivation(of: AppRef(bundleID: bid, name: "Brand New App"))
        store.flush()

        let updatedPayload = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
        let updatedDecoded = try JSONDecoder().decode(RawBlob.self, from: updatedPayload)
        XCTAssertEqual(updatedDecoded.names[bid], "Brand New App")

        for records in [store.allRecords(), UsageStore(defaults: defaults, clock: { current }).allRecords()] {
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(records[0].app, AppRef(bundleID: bid, name: "Brand New App"))
            XCTAssertEqual(records[0].activations, 2)
            XCTAssertEqual(records[0].lastUsed, t1)
        }

        // Stale legacy `names[bid] == bid` is not retained on blank-name activation.
        let staleDefaults = makeIsolatedDefaults()
        let staleBlob = RawBlob(
            entries: [
                RawEntry(app: AppRef(bundleID: bid, name: bid), stamps: [t0]),
            ],
            names: [
                bid: bid,
            ]
        )
        staleDefaults.set(try JSONEncoder().encode(staleBlob), forKey: UsageStore.storageKey)

        let staleStore = UsageStore(defaults: staleDefaults, clock: { t1 })
        staleStore.recordActivation(of: AppRef(bundleID: bid, name: "   "))
        staleStore.flush()

        let cleanedPayload = try XCTUnwrap(staleDefaults.data(forKey: UsageStore.storageKey))
        let cleanedDecoded = try JSONDecoder().decode(RawBlob.self, from: cleanedPayload)
        XCTAssertNil(cleanedDecoded.names[bid])
    }

    // MARK: - Wave-165 Batch 359: Raw bundleID placeholder filtering in mergeRecords

    func test_mergeRecordsAndAllRecords_filterRawBundleIDPlaceholders_andMatchCompact() throws {
        struct RawEntry: Codable {
            let app: AppRef
            let stamps: [Date]
        }
        struct RawBlob: Codable {
            let entries: [RawEntry]
            let names: [String: String]
        }

        let t1 = Date(timeIntervalSince1970: 6_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t1.addingTimeInterval(120)
        let now = t3.addingTimeInterval(30)

        let safariID = "com.apple.Safari"
        let notesID = "com.apple.Notes"

        // 1. Newer raw-bundleID and whitespace-padded raw-bundleID entries must not overwrite
        // an earlier real display name, while still summing activations and advancing lastUsed.
        let newerPlaceholderMerged = UsageStore.mergeRecords(
            timestamps: [
                AppRef(bundleID: safariID, name: "Safari"): [t1],
                AppRef(bundleID: safariID, name: safariID): [t2],
                AppRef(bundleID: " \(safariID) ", name: " \t\(safariID)\n "): [t3],
            ],
            names: [:],
            now: now
        )
        XCTAssertEqual(newerPlaceholderMerged.count, 1)
        XCTAssertEqual(newerPlaceholderMerged[0].app, AppRef(bundleID: safariID, name: "Safari"))
        XCTAssertEqual(newerPlaceholderMerged[0].activations, 3)
        XCTAssertEqual(newerPlaceholderMerged[0].lastUsed, t3)

        // Verify persisted blob with newer raw/padded placeholders matches before and after compact().
        let newerOrderings: [[RawEntry]] = [
            [
                RawEntry(app: AppRef(bundleID: safariID, name: "Safari"), stamps: [t1]),
                RawEntry(app: AppRef(bundleID: safariID, name: safariID), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: " \(safariID) ", name: " \(safariID) "), stamps: [t3]),
            ],
            [
                RawEntry(app: AppRef(bundleID: " \(safariID) ", name: " \(safariID) "), stamps: [t3]),
                RawEntry(app: AppRef(bundleID: safariID, name: safariID), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: safariID, name: "Safari"), stamps: [t1]),
            ],
        ]
        for entries in newerOrderings {
            let defaults = makeIsolatedDefaults()
            defaults.set(try JSONEncoder().encode(RawBlob(entries: entries, names: [:])), forKey: UsageStore.storageKey)
            let store = UsageStore(defaults: defaults, clock: { now })

            let beforeCompact = store.allRecords()
            XCTAssertEqual(beforeCompact.count, 1)
            XCTAssertEqual(beforeCompact[0].app, AppRef(bundleID: safariID, name: "Safari"))
            XCTAssertEqual(beforeCompact[0].activations, 3)
            XCTAssertEqual(beforeCompact[0].lastUsed, t3)

            store.compact()
            store.flush()
            let afterCompact = store.allRecords()
            let reloaded = UsageStore(defaults: defaults, clock: { now }).allRecords()
            XCTAssertEqual(afterCompact, beforeCompact)
            XCTAssertEqual(reloaded, beforeCompact)
        }

        // 2. Equal-timestamp raw-bundleID ("com.apple.Safari" > "Safari" in ASCII) must never
        // beat a real capitalized display name in lexicographic tie-breaks, across both input
        // orderings, and must match compact() output identically.
        XCTAssertGreaterThan(safariID, "Safari", "sanity check: raw bundleID sorts after capitalized name")
        let equalOrderings: [[RawEntry]] = [
            [
                RawEntry(app: AppRef(bundleID: safariID, name: "Safari"), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: safariID, name: safariID), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: " \(safariID) ", name: " \(safariID) "), stamps: [t2]),
            ],
            [
                RawEntry(app: AppRef(bundleID: " \(safariID) ", name: " \(safariID) "), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: safariID, name: safariID), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: safariID, name: "Safari"), stamps: [t2]),
            ],
        ]
        for entries in equalOrderings {
            for _ in 0..<20 {
                let defaults = makeIsolatedDefaults()
                defaults.set(try JSONEncoder().encode(RawBlob(entries: entries, names: [:])), forKey: UsageStore.storageKey)
                let store = UsageStore(defaults: defaults, clock: { now })

                let beforeCompact = store.allRecords()
                XCTAssertEqual(beforeCompact.count, 1)
                XCTAssertEqual(beforeCompact[0].app, AppRef(bundleID: safariID, name: "Safari"))
                XCTAssertEqual(beforeCompact[0].activations, 3)
                XCTAssertEqual(beforeCompact[0].lastUsed, t2)

                store.compact()
                store.flush()
                let afterCompact = store.allRecords()
                XCTAssertEqual(afterCompact, beforeCompact)
            }
        }

        // 3. When all timestamp entries have only blank or raw-bundleID names, mergeRecords and
        // allRecords() (before and after compact()) still fall back cleanly to normalized bundleID.
        let fallbackTimestamps: [AppRef: [Date]] = [
            AppRef(bundleID: " \(notesID) ", name: "   "): [t1],
            AppRef(bundleID: notesID, name: notesID): [t2],
            AppRef(bundleID: notesID, name: " \(notesID) "): [t3],
        ]
        let fallbackMerged = UsageStore.mergeRecords(
            timestamps: fallbackTimestamps,
            names: [notesID: notesID],
            now: now
        )
        XCTAssertEqual(fallbackMerged.count, 1)
        XCTAssertEqual(fallbackMerged[0].app, AppRef(bundleID: notesID, name: notesID))
        XCTAssertEqual(fallbackMerged[0].activations, 3)
        XCTAssertEqual(fallbackMerged[0].lastUsed, t3)

        let fallbackDefaults = makeIsolatedDefaults()
        let fallbackBlob = RawBlob(
            entries: [
                RawEntry(app: AppRef(bundleID: " \(notesID) ", name: "   "), stamps: [t1]),
                RawEntry(app: AppRef(bundleID: notesID, name: notesID), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: notesID, name: " \(notesID) "), stamps: [t3]),
            ],
            names: [notesID: notesID]
        )
        fallbackDefaults.set(try JSONEncoder().encode(fallbackBlob), forKey: UsageStore.storageKey)
        let fallbackStore = UsageStore(defaults: fallbackDefaults, clock: { now })
        let fallbackBefore = fallbackStore.allRecords()
        XCTAssertEqual(fallbackBefore, fallbackMerged)

        fallbackStore.compact()
        fallbackStore.flush()
        XCTAssertEqual(fallbackStore.allRecords(), fallbackBefore)
        XCTAssertEqual(UsageStore(defaults: fallbackDefaults, clock: { now }).allRecords(), fallbackBefore)
    }

    // MARK: - Wave-170 Batch 369: Case-insensitive raw bundleID placeholder rejection

    func test_caseVariantRawBundleIDPlaceholders_neverPersistAndNeverOverwriteRealNames() throws {
        struct RawEntry: Codable {
            let app: AppRef
            let stamps: [Date]
        }
        struct RawBlob: Codable {
            let entries: [RawEntry]
            let names: [String: String]
        }

        let t1 = Date(timeIntervalSince1970: 7_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t1.addingTimeInterval(120)
        let now = t3.addingTimeInterval(30)
        let bid = "com.example.App"

        // 1. recordActivation with case-variant raw bundleID falls back to `bid` in AppRef.name
        //    without persisting any case-variant placeholder into `blob.names`.
        do {
            var current = t1
            let defaults = makeIsolatedDefaults()
            let store = UsageStore(defaults: defaults, clock: { current })
            store.recordActivation(of: AppRef(bundleID: bid, name: "com.example.app"))
            current = t2
            store.recordActivation(of: AppRef(bundleID: " \(bid) ", name: "  COM.EXAMPLE.APP \n"))
            store.flush()

            let payload = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
            let decoded = try JSONDecoder().decode(RawBlob.self, from: payload)
            XCTAssertTrue(decoded.names.isEmpty, "case-variant placeholders must never be persisted into names")
            XCTAssertEqual(store.allRecords().count, 1)
            XCTAssertEqual(store.allRecords()[0].app, AppRef(bundleID: bid, name: bid))
            XCTAssertEqual(store.allRecords()[0].activations, 2)

            // Once a real display name arrives, it replaces the fallback and resists later case-variant placeholders.
            current = t3
            store.recordActivation(of: AppRef(bundleID: bid, name: "Example App"))
            current = now
            store.recordActivation(of: AppRef(bundleID: bid, name: "com.example.app"))
            store.flush()

            let updatedPayload = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
            let updatedDecoded = try JSONDecoder().decode(RawBlob.self, from: updatedPayload)
            XCTAssertEqual(updatedDecoded.names, [bid: "Example App"])
            for records in [store.allRecords(), UsageStore(defaults: defaults, clock: { now }).allRecords()] {
                XCTAssertEqual(records.count, 1)
                XCTAssertEqual(records[0].app, AppRef(bundleID: bid, name: "Example App"))
                XCTAssertEqual(records[0].activations, 4)
                XCTAssertEqual(records[0].lastUsed, now)
            }
        }

        // 2. allRecords() and compact() ignore newer and equal-timestamp case-variant placeholders
        //    (including when `names` holds a case-variant placeholder) across both entry orderings.
        XCTAssertGreaterThan("com.example.app", "Example App")
        let orderings: [[RawEntry]] = [
            [
                RawEntry(app: AppRef(bundleID: bid, name: "Example App"), stamps: [t1]),
                RawEntry(app: AppRef(bundleID: bid, name: "com.example.app"), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: bid, name: "COM.EXAMPLE.APP"), stamps: [t1]),
            ],
            [
                RawEntry(app: AppRef(bundleID: bid, name: "com.example.app"), stamps: [t2]),
                RawEntry(app: AppRef(bundleID: bid, name: "COM.EXAMPLE.APP"), stamps: [t1]),
                RawEntry(app: AppRef(bundleID: bid, name: "Example App"), stamps: [t1]),
            ],
        ]
        for entries in orderings {
            let defaults = makeIsolatedDefaults()
            let seeded = RawBlob(entries: entries, names: [bid: "COM.EXAMPLE.APP"])
            defaults.set(try JSONEncoder().encode(seeded), forKey: UsageStore.storageKey)
            let store = UsageStore(defaults: defaults, clock: { now })

            let beforeCompact = store.allRecords()
            XCTAssertEqual(beforeCompact.count, 1)
            XCTAssertEqual(beforeCompact[0].app, AppRef(bundleID: bid, name: "Example App"))
            XCTAssertEqual(beforeCompact[0].activations, 3)
            XCTAssertEqual(beforeCompact[0].lastUsed, t2)

            store.compact()
            store.flush()
            let persistedData = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
            let decoded = try JSONDecoder().decode(RawBlob.self, from: persistedData)
            XCTAssertEqual(decoded.entries.count, 1)
            XCTAssertEqual(decoded.entries[0].app, AppRef(bundleID: bid, name: "Example App"))
            XCTAssertEqual(decoded.names, [bid: "Example App"])
            XCTAssertEqual(store.allRecords(), beforeCompact)
        }

        // 3. compact() (`pruned` including `fallbackAppNameByBundleID` and `prunedNames`) cleans
        //    blobs that contain ONLY case-variant placeholders without persisting them into `names`.
        do {
            let defaults = makeIsolatedDefaults()
            let seeded = RawBlob(
                entries: [
                    RawEntry(app: AppRef(bundleID: bid, name: "com.example.app"), stamps: [t1]),
                    RawEntry(app: AppRef(bundleID: " \(bid) ", name: "  COM.EXAMPLE.APP "), stamps: [t2]),
                ],
                names: [
                    bid: "com.example.app",
                    " \(bid) ": "COM.EXAMPLE.APP",
                ]
            )
            defaults.set(try JSONEncoder().encode(seeded), forKey: UsageStore.storageKey)
            let store = UsageStore(defaults: defaults, clock: { now })

            let beforeCompact = store.allRecords()
            XCTAssertEqual(beforeCompact.count, 1)
            XCTAssertEqual(beforeCompact[0].app, AppRef(bundleID: bid, name: bid))
            XCTAssertEqual(beforeCompact[0].activations, 2)
            XCTAssertEqual(beforeCompact[0].lastUsed, t2)

            store.compact()
            store.flush()
            let cleanedData = try XCTUnwrap(defaults.data(forKey: UsageStore.storageKey))
            let decoded = try JSONDecoder().decode(RawBlob.self, from: cleanedData)
            XCTAssertEqual(decoded.entries.count, 1)
            XCTAssertEqual(decoded.entries[0].app, AppRef(bundleID: bid, name: bid))
            XCTAssertEqual(decoded.entries[0].stamps, [t1, t2])
            XCTAssertTrue(decoded.names.isEmpty, "compact must not persist case-variant raw bundleID in names")
            XCTAssertEqual(store.allRecords(), beforeCompact)

            // Second compact on cleaned blob is a strict zero-write no-op.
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
            XCTAssertEqual(writes.value, 0)
        }
    }

    // MARK: - Lossy per-entry / per-timestamp / per-name blob decoding

    func test_lossyBlobDecoding_skipsCorruptEntriesWhilePreservingHealthyApps() throws {
        let t1 = Date(timeIntervalSince1970: 1_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t1.addingTimeInterval(120)
        let now = t1.addingTimeInterval(180)
        let r1 = t1.timeIntervalSinceReferenceDate
        let r2 = t2.timeIntervalSinceReferenceDate
        let r3 = t3.timeIntervalSinceReferenceDate

        let json = """
        {
          "entries": [
            { "app": { "bundleID": "\(safari.bundleID)", "name": "\(safari.name)" }, "stamps": [\(r1)] },
            { "app": { "bundleID": "com.broken.missing-name" }, "stamps": [\(r2)] },
            { "app": { "bundleID": "com.broken.missing-stamps", "name": "Missing" } },
            null,
            42,
            "not-an-entry",
            { "app": { "bundleID": "com.broken.bad-stamps", "name": "BadStamps" }, "stamps": "not-an-array" },
            { "app": { "bundleID": "com.broken.null-stamps", "name": "NullStamps" }, "stamps": null },
            { "app": { "bundleID": "\(safari.bundleID)", "name": "\(safari.name)" }, "stamps": [\(r2), \(r3)] },
            { "app": { "bundleID": "\(slack.bundleID)", "name": "\(slack.name)" }, "stamps": [\(r2)] }
          ],
          "names": {
            "\(safari.bundleID)": "\(safari.name)",
            "\(slack.bundleID)": "\(slack.name)"
          }
        }
        """

        let defaults = makeIsolatedDefaults()
        defaults.set(Data(json.utf8), forKey: UsageStore.storageKey)

        let store = UsageStore(defaults: defaults, clock: { now })
        let records = store.allRecords()
        XCTAssertEqual(records.count, 2)

        let safariRec = try XCTUnwrap(records.first { $0.app.bundleID == safari.bundleID })
        let slackRec = try XCTUnwrap(records.first { $0.app.bundleID == slack.bundleID })
        XCTAssertEqual(safariRec.app, safari)
        XCTAssertEqual(safariRec.activations, 3)
        XCTAssertEqual(safariRec.lastUsed.timeIntervalSinceReferenceDate, r3, accuracy: 0.001)
        XCTAssertEqual(slackRec.app, slack)
        XCTAssertEqual(slackRec.activations, 1)
        XCTAssertEqual(slackRec.lastUsed.timeIntervalSinceReferenceDate, r2, accuracy: 0.001)
    }

    func test_lossyBlobDecoding_skipsCorruptTimestampsWithinEntryWhilePreservingValidStamps() throws {
        let t1 = Date(timeIntervalSince1970: 1_000_000)
        let t2 = t1.addingTimeInterval(90)
        let now = t1.addingTimeInterval(180)
        let r1 = t1.timeIntervalSinceReferenceDate
        let r2 = t2.timeIntervalSinceReferenceDate

        let json = """
        {
          "entries": [
            {
              "app": { "bundleID": "\(safari.bundleID)", "name": "\(safari.name)" },
              "stamps": [\(r1), null, "bad", { "unexpected": 123 }, [1, 2], true, \(r2)]
            }
          ],
          "names": {
            "\(safari.bundleID)": "\(safari.name)"
          }
        }
        """

        let defaults = makeIsolatedDefaults()
        defaults.set(Data(json.utf8), forKey: UsageStore.storageKey)

        let store = UsageStore(defaults: defaults, clock: { now })
        let records = store.allRecords()
        XCTAssertEqual(records.count, 1)
        let safariRec = try XCTUnwrap(records.first)
        XCTAssertEqual(safariRec.app, safari)
        XCTAssertEqual(safariRec.activations, 2)
        XCTAssertEqual(safariRec.lastUsed.timeIntervalSinceReferenceDate, r2, accuracy: 0.001)
    }

    func test_lossyBlobDecoding_skipsCorruptNamesWhilePreservingHealthyDisplayNames() throws {
        let t1 = Date(timeIntervalSince1970: 1_000_000)
        let now = t1.addingTimeInterval(60)
        let r1 = t1.timeIntervalSinceReferenceDate

        let json = """
        {
          "entries": [
            {
              "app": { "bundleID": "\(safari.bundleID)", "name": "Older Safari" },
              "stamps": [\(r1)]
            }
          ],
          "names": {
            "\(safari.bundleID)": "Safari",
            "com.broken.null": null,
            "com.broken.num": 123,
            "com.broken.obj": { "label": "nope" },
            "com.broken.bool": true
          }
        }
        """

        let defaults = makeIsolatedDefaults()
        defaults.set(Data(json.utf8), forKey: UsageStore.storageKey)

        let store = UsageStore(defaults: defaults, clock: { now })
        let records = store.allRecords()
        XCTAssertEqual(records.count, 1)
        let safariRec = try XCTUnwrap(records.first)
        XCTAssertEqual(safariRec.app, safari)
        XCTAssertEqual(safariRec.activations, 1)
        XCTAssertEqual(safariRec.lastUsed.timeIntervalSinceReferenceDate, r1, accuracy: 0.001)
    }

    func test_lossyBlobDecoding_nonContainerTopLevelAndHealthyCompactNoOp() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)

        for raw in ["{corrupt-json", "[]", "\"just-a-string\"", "42", "null"] {
            let defaults = makeIsolatedDefaults()
            defaults.set(Data(raw.utf8), forKey: UsageStore.storageKey)

            let store = UsageStore(defaults: defaults, clock: { now })
            XCTAssertTrue(store.allRecords().isEmpty, "Expected empty records for \(raw)")

            store.recordActivation(of: safari)
            store.flush()

            let reloaded = UsageStore(defaults: defaults, clock: { now })
            let records = reloaded.allRecords()
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(records.first?.app, safari)
            XCTAssertEqual(records.first?.activations, 1)

            // Healthy reloaded blob stays a strict zero-write no-op on compact().
            let writes = AtomicWriteCounter()
            let observer = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: defaults,
                queue: nil
            ) { _ in
                writes.increment()
            }
            defer { NotificationCenter.default.removeObserver(observer) }

            reloaded.compact()
            reloaded.flush()
            XCTAssertEqual(writes.value, 0)
        }
    }

    func test_lossyBlobDecoding_allCorruptStampsEntryCleanedByCompactAndNonContainerNamesPreservesEntries() throws {
        let t1 = Date(timeIntervalSince1970: 1_000_000)
        let now = t1.addingTimeInterval(60)
        let r1 = t1.timeIntervalSinceReferenceDate

        // 1. Entry with all-corrupt stamps does not pollute allRecords(), is pruned by first compact(),
        //    and leaves second compact() as a strict zero-write no-op.
        do {
            let json = """
            {
              "entries": [
                { "app": { "bundleID": "\(safari.bundleID)", "name": "\(safari.name)" }, "stamps": [\(r1)] },
                { "app": { "bundleID": "com.broken.allbad", "name": "AllBad" }, "stamps": [null, "bad"] }
              ],
              "names": {
                "\(safari.bundleID)": "\(safari.name)"
              }
            }
            """
            let defaults = makeIsolatedDefaults()
            defaults.set(Data(json.utf8), forKey: UsageStore.storageKey)

            let store = UsageStore(defaults: defaults, clock: { now })
            let records = store.allRecords()
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(records.first?.app, safari)
            XCTAssertEqual(records.first?.activations, 1)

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
            XCTAssertGreaterThanOrEqual(writes.value, 1, "First compact() should prune empty-stamps entry")

            let writesAfterFirst = writes.value
            store.compact()
            store.flush()
            XCTAssertEqual(writes.value, writesAfterFirst, "Second compact() must be a strict zero-write no-op")

            let reloaded = UsageStore(defaults: defaults, clock: { now })
            XCTAssertEqual(reloaded.allRecords().map(\.app), [safari])
            reloaded.compact()
            reloaded.flush()
            XCTAssertEqual(writes.value, writesAfterFirst, "Reloaded compact() must also be a zero-write no-op")
        }

        // 2. Non-container `names` ("corrupt") still preserves healthy `entries`.
        do {
            let json = """
            {
              "entries": [
                { "app": { "bundleID": "\(safari.bundleID)", "name": "\(safari.name)" }, "stamps": [\(r1)] },
                { "app": { "bundleID": "\(slack.bundleID)", "name": "\(slack.name)" }, "stamps": [\(r1)] }
              ],
              "names": "corrupt"
            }
            """
            let defaults = makeIsolatedDefaults()
            defaults.set(Data(json.utf8), forKey: UsageStore.storageKey)

            let store = UsageStore(defaults: defaults, clock: { now })
            let records = store.allRecords()
            XCTAssertEqual(records.count, 2)
            XCTAssertEqual(records.map(\.app), [safari, slack])
            XCTAssertEqual(records.map(\.activations), [1, 1])
        }
    }
}
