import XCTest
@testable import HaloCore

final class PracticeStatsStoreTests: XCTestCase {

    // MARK: Fixtures

    private let day1 = Date(timeIntervalSince1970: 1_700_000_000)
    private let day2 = Date(timeIntervalSince1970: 1_700_086_400)

    private func summary(
        mode: PracticeMode = .speedDrill,
        totalRounds: Int = 8,
        correctCount: Int = 6,
        accuracy: Double = 0.75,
        medianReactionMs: Int = 420,
        bestReactionMs: Int = 300,
        longestStreak: Int = 4
    ) -> PracticeSummary {
        PracticeSummary(
            mode: mode,
            totalRounds: totalRounds,
            correctCount: correctCount,
            accuracy: accuracy,
            medianReactionMs: medianReactionMs,
            bestReactionMs: bestReactionMs,
            longestStreak: longestStreak
        )
    }

    private func allMissSummary(mode: PracticeMode = .guided) -> PracticeSummary {
        summary(
            mode: mode,
            totalRounds: mode.roundCount,
            correctCount: 0,
            accuracy: 0,
            medianReactionMs: 0,
            bestReactionMs: 0,
            longestStreak: 0
        )
    }

    private func makeStore(_ defaults: UserDefaults? = nil) -> PracticeStatsStore {
        PracticeStatsStore(defaults: defaults ?? makeIsolatedDefaults())
    }

    // MARK: Storage key

    func test_storageKey_isStable() {
        XCTAssertEqual(PracticeStatsStore.storageKey, "halo.practice.stats.v1")
    }

    // MARK: Baseline

    func test_firstSubmit_writesBaselineRecord() {
        let defaults = makeIsolatedDefaults()
        let store = PracticeStatsStore(defaults: defaults)
        XCTAssertNil(store.record(for: .speedDrill))

        let delta = store.submit(summary(), at: day1)

        XCTAssertTrue(delta.isNewBestSpeed)
        XCTAssertTrue(delta.isNewBestAccuracy)
        XCTAssertTrue(delta.isNewBestStreak)
        XCTAssertTrue(delta.hasAnyNewRecord)
        XCTAssertNil(delta.previousBestMedianMs)

        let expected = PracticeModeRecord(
            completedRuns: 1,
            bestMedianReactionMs: 420,
            bestSingleReactionMs: 300,
            bestAccuracy: 0.75,
            bestStreak: 4,
            lastPlayedAt: day1
        )
        XCTAssertEqual(delta.record, expected)
        XCTAssertEqual(store.record(for: .speedDrill), expected)
        XCTAssertNil(store.record(for: .guided))
        XCTAssertNotNil(defaults.data(forKey: PracticeStatsStore.storageKey))
    }

    // MARK: Speed

    func test_fasterMedian_setsSpeedRecord_andReportsPreviousBest() {
        let store = makeStore()
        store.submit(summary(medianReactionMs: 420, bestReactionMs: 300), at: day1)

        let delta = store.submit(
            summary(accuracy: 0.75, medianReactionMs: 380, bestReactionMs: 280, longestStreak: 4),
            at: day2
        )

        XCTAssertTrue(delta.isNewBestSpeed)
        XCTAssertTrue(delta.hasAnyNewRecord)
        XCTAssertEqual(delta.previousBestMedianMs, 420)
        // Matching an existing accuracy / streak is not a new record.
        XCTAssertFalse(delta.isNewBestAccuracy)
        XCTAssertFalse(delta.isNewBestStreak)

        let record = delta.record
        XCTAssertEqual(record.completedRuns, 2)
        XCTAssertEqual(record.bestMedianReactionMs, 380)
        XCTAssertEqual(record.bestSingleReactionMs, 280)
        XCTAssertEqual(record.bestAccuracy, 0.75, accuracy: 1e-9)
        XCTAssertEqual(record.bestStreak, 4)
        XCTAssertEqual(record.lastPlayedAt, day2)
        XCTAssertEqual(store.record(for: .speedDrill), record)
    }

    func test_slowerRun_doesNotOverwritePersonalBests() {
        let store = makeStore()
        store.submit(summary(medianReactionMs: 420, bestReactionMs: 300), at: day1)

        let delta = store.submit(
            summary(
                totalRounds: 8,
                correctCount: 4,
                accuracy: 0.5,
                medianReactionMs: 500,
                bestReactionMs: 350,
                longestStreak: 2
            ),
            at: day2
        )

        XCTAssertFalse(delta.isNewBestSpeed)
        XCTAssertFalse(delta.isNewBestAccuracy)
        XCTAssertFalse(delta.isNewBestStreak)
        XCTAssertFalse(delta.hasAnyNewRecord)
        XCTAssertEqual(delta.previousBestMedianMs, 420)

        let record = delta.record
        XCTAssertEqual(record.completedRuns, 2)
        XCTAssertEqual(record.bestMedianReactionMs, 420)
        XCTAssertEqual(record.bestSingleReactionMs, 300)
        XCTAssertEqual(record.bestAccuracy, 0.75, accuracy: 1e-9)
        XCTAssertEqual(record.bestStreak, 4)
        XCTAssertEqual(record.lastPlayedAt, day2)
    }

    func test_equalMedian_isNotANewSpeedRecord() {
        let store = makeStore()
        store.submit(summary(medianReactionMs: 420), at: day1)

        let delta = store.submit(summary(medianReactionMs: 420), at: day2)

        XCTAssertFalse(delta.isNewBestSpeed)
        XCTAssertFalse(delta.hasAnyNewRecord)
        XCTAssertEqual(delta.previousBestMedianMs, 420)
        XCTAssertEqual(delta.record.bestMedianReactionMs, 420)
    }

    func test_allMissRun_withZeroMedian_doesNotPolluteSpeedBests() {
        let store = makeStore()

        let first = store.submit(allMissSummary(), at: day1)
        XCTAssertFalse(first.isNewBestSpeed)
        XCTAssertFalse(first.isNewBestAccuracy)
        XCTAssertFalse(first.isNewBestStreak)
        XCTAssertFalse(first.hasAnyNewRecord)
        XCTAssertNil(first.previousBestMedianMs)
        XCTAssertEqual(
            first.record,
            PracticeModeRecord(
                completedRuns: 1,
                bestMedianReactionMs: nil,
                bestSingleReactionMs: nil,
                bestAccuracy: 0,
                bestStreak: 0,
                lastPlayedAt: day1
            )
        )

        // First valid speed still counts as a new speed record.
        let valid = store.submit(
            summary(mode: .guided, totalRounds: 4, correctCount: 2, accuracy: 0.5,
                    medianReactionMs: 350, bestReactionMs: 200, longestStreak: 2),
            at: day2
        )
        XCTAssertTrue(valid.isNewBestSpeed)
        XCTAssertNil(valid.previousBestMedianMs)
        XCTAssertEqual(valid.record.bestMedianReactionMs, 350)
        XCTAssertEqual(valid.record.bestSingleReactionMs, 200)
        XCTAssertEqual(valid.record.completedRuns, 2)

        // A later all-miss run must keep the valid bests untouched.
        let later = Date(timeIntervalSince1970: 1_700_172_800)
        let missAgain = store.submit(allMissSummary(), at: later)
        XCTAssertFalse(missAgain.isNewBestSpeed)
        XCTAssertEqual(missAgain.previousBestMedianMs, 350)
        XCTAssertEqual(missAgain.record.bestMedianReactionMs, 350)
        XCTAssertEqual(missAgain.record.bestSingleReactionMs, 200)
        XCTAssertEqual(missAgain.record.bestAccuracy, 0.5, accuracy: 1e-9)
        XCTAssertEqual(missAgain.record.bestStreak, 2)
        XCTAssertEqual(missAgain.record.completedRuns, 3)
        XCTAssertEqual(missAgain.record.lastPlayedAt, later)
    }

    // MARK: Accuracy and streak

    func test_accuracyAndStreakRecords_updateIndependently() {
        let store = makeStore()
        store.submit(
            summary(totalRounds: 8, correctCount: 2, accuracy: 0.25,
                    medianReactionMs: 500, bestReactionMs: 250, longestStreak: 1),
            at: day1
        )

        let delta = store.submit(
            summary(totalRounds: 8, correctCount: 8, accuracy: 1.0,
                    medianReactionMs: 600, bestReactionMs: 310, longestStreak: 5),
            at: day2
        )

        XCTAssertFalse(delta.isNewBestSpeed)
        XCTAssertTrue(delta.isNewBestAccuracy)
        XCTAssertTrue(delta.isNewBestStreak)
        XCTAssertTrue(delta.hasAnyNewRecord)
        XCTAssertEqual(delta.previousBestMedianMs, 500)
        XCTAssertEqual(delta.record.bestMedianReactionMs, 500)
        XCTAssertEqual(delta.record.bestSingleReactionMs, 250)
        XCTAssertEqual(delta.record.bestAccuracy, 1.0, accuracy: 1e-9)
        XCTAssertEqual(delta.record.bestStreak, 5)
    }

    func test_accuracy_isClampedToUnitRange() {
        let store = makeStore()

        let over = store.submit(summary(accuracy: 1.5, medianReactionMs: 400), at: day1)
        XCTAssertTrue(over.isNewBestAccuracy)
        XCTAssertEqual(over.record.bestAccuracy, 1.0, accuracy: 1e-9)

        let under = store.submit(summary(accuracy: -0.4, medianReactionMs: 400), at: day2)
        XCTAssertFalse(under.isNewBestAccuracy)
        XCTAssertEqual(under.record.bestAccuracy, 1.0, accuracy: 1e-9)
        XCTAssertEqual(under.record.completedRuns, 2)
    }

    // MARK: Modes and persistence

    func test_modesTrackRecordsIndependently() {
        let store = makeStore()
        store.submit(summary(mode: .speedDrill, medianReactionMs: 420), at: day1)
        let guided = store.submit(
            summary(mode: .guided, totalRounds: 4, correctCount: 1, accuracy: 0.25,
                    medianReactionMs: 900, bestReactionMs: 700, longestStreak: 1),
            at: day2
        )

        XCTAssertNil(guided.previousBestMedianMs)
        XCTAssertEqual(guided.record.completedRuns, 1)
        XCTAssertEqual(guided.record.bestMedianReactionMs, 900)
        XCTAssertEqual(store.record(for: .speedDrill)?.bestMedianReactionMs, 420)
        XCTAssertEqual(store.record(for: .speedDrill)?.completedRuns, 1)
        XCTAssertNil(store.record(for: .colorMemory))
    }

    func test_recordsPersistAcrossInstances() {
        let defaults = makeIsolatedDefaults()
        let first = PracticeStatsStore(defaults: defaults)
        let speedDelta = first.submit(
            summary(mode: .speedDrill, accuracy: 0.875, medianReactionMs: 375,
                    bestReactionMs: 250, longestStreak: 3),
            at: day1
        )
        let guidedDelta = first.submit(
            summary(mode: .guided, totalRounds: 4, correctCount: 4, accuracy: 1.0,
                    medianReactionMs: 610, bestReactionMs: 500, longestStreak: 4),
            at: day2
        )

        let second = PracticeStatsStore(defaults: defaults)
        XCTAssertEqual(second.record(for: .speedDrill), speedDelta.record)
        XCTAssertEqual(second.record(for: .guided), guidedDelta.record)
        XCTAssertEqual(second.record(for: .speedDrill)?.lastPlayedAt, day1)
        XCTAssertEqual(second.record(for: .guided)?.lastPlayedAt, day2)
        XCTAssertNil(second.record(for: .colorMemory))
    }

    // MARK: Reset

    func test_reset_singleMode_keepsOtherModes() {
        let defaults = makeIsolatedDefaults()
        let store = PracticeStatsStore(defaults: defaults)
        store.submit(summary(mode: .guided, totalRounds: 4, correctCount: 3), at: day1)
        store.submit(summary(mode: .speedDrill), at: day1)
        store.submit(summary(mode: .colorMemory), at: day2)

        store.reset(mode: .speedDrill)

        XCTAssertNil(store.record(for: .speedDrill))
        XCTAssertEqual(store.record(for: .guided)?.completedRuns, 1)
        XCTAssertEqual(store.record(for: .colorMemory)?.completedRuns, 1)

        // Persisted for other instances, and resetting an empty mode is a no-op.
        let reloaded = PracticeStatsStore(defaults: defaults)
        XCTAssertNil(reloaded.record(for: .speedDrill))
        XCTAssertNotNil(reloaded.record(for: .guided))
        reloaded.reset(mode: .speedDrill)
        XCTAssertNotNil(reloaded.record(for: .guided))

        // A fresh run after a single-mode reset has no previous best.
        let delta = reloaded.submit(summary(mode: .speedDrill, medianReactionMs: 390), at: day2)
        XCTAssertNil(delta.previousBestMedianMs)
        XCTAssertEqual(delta.record.completedRuns, 1)
    }

    func test_reset_allModes_clearsEverything() {
        let defaults = makeIsolatedDefaults()
        let store = PracticeStatsStore(defaults: defaults)
        store.submit(summary(mode: .guided, totalRounds: 4, correctCount: 3), at: day1)
        store.submit(summary(mode: .speedDrill), at: day1)
        store.submit(summary(mode: .colorMemory), at: day2)

        store.reset()

        for mode in PracticeMode.allCases {
            XCTAssertNil(store.record(for: mode))
        }
        XCTAssertNil(defaults.data(forKey: PracticeStatsStore.storageKey))
        let reloaded = PracticeStatsStore(defaults: defaults)
        for mode in PracticeMode.allCases {
            XCTAssertNil(reloaded.record(for: mode))
        }

        // Submitting again starts a fresh baseline.
        let delta = reloaded.submit(summary(mode: .speedDrill, medianReactionMs: 390), at: day2)
        XCTAssertNil(delta.previousBestMedianMs)
        XCTAssertEqual(delta.record.completedRuns, 1)
    }

    func test_reset_allModes_whenEmpty_isHarmless() {
        let store = makeStore()
        store.reset()
        store.reset(mode: .guided)
        for mode in PracticeMode.allCases {
            XCTAssertNil(store.record(for: mode))
        }
    }

    // MARK: Corrupt storage

    func test_corruptStoredData_isTreatedAsEmpty_andOverwrittenOnSubmit() {
        let defaults = makeIsolatedDefaults()
        defaults.set(Data("not-json".utf8), forKey: PracticeStatsStore.storageKey)
        let store = PracticeStatsStore(defaults: defaults)

        XCTAssertNil(store.record(for: .speedDrill))

        let delta = store.submit(summary(medianReactionMs: 410), at: day1)
        XCTAssertTrue(delta.isNewBestSpeed)
        XCTAssertNil(delta.previousBestMedianMs)
        XCTAssertEqual(store.record(for: .speedDrill)?.bestMedianReactionMs, 410)
    }
}
