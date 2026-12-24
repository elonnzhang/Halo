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
}
