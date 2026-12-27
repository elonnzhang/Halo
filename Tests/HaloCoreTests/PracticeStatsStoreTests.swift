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
            lastPlayedAt: day1,
            recentMedianMs: [420]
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

    // MARK: Recent reaction-time trend ring buffer

    func test_recentMedianMs_appendsChronologicallyAndCapsAtTwelveFIFO() {
        XCTAssertEqual(PracticeModeRecord.maxRecentRuns, 12)
        let store = makeStore()

        let medians = (1...15).map { 600 - $0 * 15 } // 585, 570, ..., 375
        for (idx, ms) in medians.enumerated() {
            let date = day1.addingTimeInterval(TimeInterval(idx * 60))
            store.submit(summary(medianReactionMs: ms, bestReactionMs: ms - 40), at: date)
        }

        let record = try? XCTUnwrap(store.record(for: .speedDrill))
        XCTAssertEqual(record?.completedRuns, 15)
        XCTAssertEqual(record?.recentMedianMs.count, PracticeModeRecord.maxRecentRuns)
        XCTAssertEqual(record?.recentMedianMs, Array(medians.suffix(12)))
    }

    func test_recentMedianMs_skipsZeroAndNegativeMedianRuns() {
        let store = makeStore()

        store.submit(allMissSummary(mode: .speedDrill), at: day1)
        XCTAssertEqual(store.record(for: .speedDrill)?.recentMedianMs, [])

        store.submit(summary(mode: .speedDrill, medianReactionMs: 450), at: day1)
        store.submit(allMissSummary(mode: .speedDrill), at: day2)
        store.submit(summary(mode: .speedDrill, medianReactionMs: -10), at: day2)
        store.submit(summary(mode: .speedDrill, medianReactionMs: 390), at: day2)

        let record = store.record(for: .speedDrill)
        XCTAssertEqual(record?.completedRuns, 5)
        XCTAssertEqual(record?.recentMedianMs, [450, 390])
    }

    func test_recentTrendDeltaMs_nilForZeroOrOneRun_signedForTwoOrMore() {
        let empty = PracticeModeRecord()
        XCTAssertNil(empty.recentTrendDeltaMs)

        let single = PracticeModeRecord(completedRuns: 1, recentMedianMs: [420])
        XCTAssertNil(single.recentTrendDeltaMs)

        let improving = PracticeModeRecord(completedRuns: 3, recentMedianMs: [500, 440, 380])
        XCTAssertEqual(improving.recentTrendDeltaMs, -120)

        let slowing = PracticeModeRecord(completedRuns: 3, recentMedianMs: [350, 390, 430])
        XCTAssertEqual(slowing.recentTrendDeltaMs, 80)

        let flat = PracticeModeRecord(completedRuns: 2, recentMedianMs: [400, 400])
        XCTAssertEqual(flat.recentTrendDeltaMs, 0)
    }

    func test_legacyV1RecordJSON_withoutRecentMedianMs_decodesSeamlessly() throws {
        let legacyJSON = """
        {
          "speedDrill": {
            "bestAccuracy": 0.875,
            "bestMedianReactionMs": 410,
            "bestSingleReactionMs": 290,
            "bestStreak": 5,
            "completedRuns": 3,
            "lastPlayedAt": 720518400
          }
        }
        """
        let defaults = makeIsolatedDefaults()
        defaults.set(Data(legacyJSON.utf8), forKey: PracticeStatsStore.storageKey)

        let store = PracticeStatsStore(defaults: defaults)
        let decoded = try XCTUnwrap(store.record(for: .speedDrill))
        XCTAssertEqual(decoded.completedRuns, 3)
        XCTAssertEqual(decoded.bestMedianReactionMs, 410)
        XCTAssertEqual(decoded.bestSingleReactionMs, 290)
        XCTAssertEqual(decoded.bestAccuracy, 0.875, accuracy: 1e-9)
        XCTAssertEqual(decoded.bestStreak, 5)
        XCTAssertEqual(decoded.recentMedianMs, [])
        XCTAssertNil(decoded.recentTrendDeltaMs)

        // Submitting after legacy decode starts recording recentMedianMs cleanly.
        let delta = store.submit(summary(mode: .speedDrill, medianReactionMs: 380), at: day2)
        XCTAssertEqual(delta.record.recentMedianMs, [380])
        XCTAssertEqual(delta.record.completedRuns, 4)
    }

    func test_reset_modeAndAll_clearsRecentMedianMs() {
        let store = makeStore()
        store.submit(summary(mode: .speedDrill, medianReactionMs: 460), at: day1)
        store.submit(summary(mode: .speedDrill, medianReactionMs: 410), at: day2)
        store.submit(summary(mode: .colorMemory, medianReactionMs: 520), at: day1)
        store.submit(summary(mode: .colorMemory, medianReactionMs: 480), at: day2)

        XCTAssertEqual(store.record(for: .speedDrill)?.recentMedianMs, [460, 410])
        XCTAssertEqual(store.record(for: .colorMemory)?.recentMedianMs, [520, 480])

        store.reset(mode: .speedDrill)
        XCTAssertNil(store.record(for: .speedDrill))
        XCTAssertEqual(store.record(for: .colorMemory)?.recentMedianMs, [520, 480])

        // Re-submitting to reset mode starts a fresh ring buffer.
        let afterSingleReset = store.submit(summary(mode: .speedDrill, medianReactionMs: 430), at: day2)
        XCTAssertEqual(afterSingleReset.record.recentMedianMs, [430])

        store.reset()
        XCTAssertNil(store.record(for: .speedDrill))
        XCTAssertNil(store.record(for: .colorMemory))

        let afterResetAll = store.submit(summary(mode: .colorMemory, medianReactionMs: 470), at: day2)
        XCTAssertEqual(afterResetAll.record.recentMedianMs, [470])
    }

    func test_decode_sanitizesInvalidAndOversizedRecentMedianMs() throws {
        let dirtyJSON = """
        {
          "speedDrill": {
            "bestAccuracy": 0.9,
            "bestMedianReactionMs": 320,
            "bestSingleReactionMs": 240,
            "bestStreak": 6,
            "completedRuns": 16,
            "recentMedianMs": [0, -50, 500, 490, 480, 470, 460, 450, 440, 430, 420, 410, 400, 390, 380, 370]
          }
        }
        """
        let defaults = makeIsolatedDefaults()
        defaults.set(Data(dirtyJSON.utf8), forKey: PracticeStatsStore.storageKey)

        let store = PracticeStatsStore(defaults: defaults)
        let decoded = try XCTUnwrap(store.record(for: .speedDrill))
        XCTAssertEqual(decoded.recentMedianMs.count, PracticeModeRecord.maxRecentRuns)
        XCTAssertEqual(decoded.recentMedianMs, [480, 470, 460, 450, 440, 430, 420, 410, 400, 390, 380, 370])
    }

    func test_decode_sanitizesCorruptNumericFields() throws {
        let corruptJSON = """
        {
          "speedDrill": {
            "bestAccuracy": 2.5,
            "bestMedianReactionMs": 0,
            "bestSingleReactionMs": -10,
            "bestStreak": -2,
            "completedRuns": -4
          },
          "guided": {
            "bestAccuracy": -0.75,
            "bestMedianReactionMs": -50,
            "bestSingleReactionMs": 0,
            "bestStreak": -9,
            "completedRuns": -1
          }
        }
        """
        let defaults = makeIsolatedDefaults()
        defaults.set(Data(corruptJSON.utf8), forKey: PracticeStatsStore.storageKey)

        let store = PracticeStatsStore(defaults: defaults)
        let speed = try XCTUnwrap(store.record(for: .speedDrill))
        XCTAssertEqual(speed.completedRuns, 0)
        XCTAssertNil(speed.bestMedianReactionMs)
        XCTAssertNil(speed.bestSingleReactionMs)
        XCTAssertEqual(speed.bestAccuracy, 1.0, accuracy: 1e-9)
        XCTAssertEqual(speed.bestStreak, 0)

        let guided = try XCTUnwrap(store.record(for: .guided))
        XCTAssertEqual(guided.completedRuns, 0)
        XCTAssertNil(guided.bestMedianReactionMs)
        XCTAssertNil(guided.bestSingleReactionMs)
        XCTAssertEqual(guided.bestAccuracy, 0.0, accuracy: 1e-9)
        XCTAssertEqual(guided.bestStreak, 0)

        // First real run after corrupt decode cleanly establishes speed best.
        let delta = store.submit(summary(mode: .guided, accuracy: 0.5, medianReactionMs: 360, bestReactionMs: 240, longestStreak: 3), at: day1)
        XCTAssertTrue(delta.isNewBestSpeed)
        XCTAssertNil(delta.previousBestMedianMs)
        XCTAssertEqual(delta.record.completedRuns, 1)
        XCTAssertEqual(delta.record.bestMedianReactionMs, 360)
        XCTAssertEqual(delta.record.bestSingleReactionMs, 240)
        XCTAssertEqual(delta.record.bestAccuracy, 0.5, accuracy: 1e-9)
        XCTAssertEqual(delta.record.bestStreak, 3)
    }

    func test_submit_nonFiniteAccuracy_treatedAsZeroAndNeverBecomesPersonalBest() throws {
        let defaults = makeIsolatedDefaults()
        let store = PracticeStatsStore(defaults: defaults)

        for nonFinite in [Double.nan, Double.infinity, -Double.infinity] {
            let delta = store.submit(summary(accuracy: nonFinite, medianReactionMs: 400), at: day1)
            XCTAssertFalse(delta.isNewBestAccuracy, "non-finite accuracy \(nonFinite) must never set a personal best")
            XCTAssertEqual(delta.record.bestAccuracy, 0.0, accuracy: 1e-9)
        }

        // Persisted JSON remains valid and reloadable.
        let reloaded = PracticeStatsStore(defaults: defaults)
        XCTAssertEqual(try XCTUnwrap(reloaded.record(for: .speedDrill)).bestAccuracy, 0.0, accuracy: 1e-9)

        // Existing valid accuracy is never overwritten by non-finite submissions.
        let baseline = reloaded.submit(summary(accuracy: 0.6, medianReactionMs: 400), at: day1)
        XCTAssertTrue(baseline.isNewBestAccuracy)
        XCTAssertEqual(baseline.record.bestAccuracy, 0.6, accuracy: 1e-9)

        for nonFinite in [Double.nan, Double.infinity, -Double.infinity] {
            let delta = reloaded.submit(summary(accuracy: nonFinite, medianReactionMs: 400), at: day2)
            XCTAssertFalse(delta.isNewBestAccuracy)
            XCTAssertEqual(delta.record.bestAccuracy, 0.6, accuracy: 1e-9)
        }
    }

    func test_submit_saturatesCompletedRunsAtIntMax_withoutOverflow() throws {
        let maxRunsJSON = """
        {
          "speedDrill": {
            "bestAccuracy": 0.75,
            "bestMedianReactionMs": 420,
            "bestSingleReactionMs": 300,
            "bestStreak": 4,
            "completedRuns": \(Int.max),
            "recentMedianMs": [420]
          }
        }
        """
        let defaults = makeIsolatedDefaults()
        defaults.set(Data(maxRunsJSON.utf8), forKey: PracticeStatsStore.storageKey)
        let store = PracticeStatsStore(defaults: defaults)

        let delta = store.submit(
            summary(mode: .speedDrill, accuracy: 1.0, medianReactionMs: 350, bestReactionMs: 240, longestStreak: 8),
            at: day2
        )
        XCTAssertEqual(delta.record.completedRuns, Int.max)
        XCTAssertTrue(delta.isNewBestSpeed)
        XCTAssertTrue(delta.isNewBestAccuracy)
        XCTAssertTrue(delta.isNewBestStreak)
        XCTAssertEqual(delta.record.bestMedianReactionMs, 350)
        XCTAssertEqual(delta.record.bestSingleReactionMs, 240)
        XCTAssertEqual(delta.record.lastPlayedAt, day2)
        XCTAssertEqual(store.record(for: .speedDrill)?.completedRuns, Int.max)
    }

    func test_submit_negativeReactionTimesAndStreak_neverPolluteRecords() {
        let store = makeStore()

        // First submission with all-negative reaction times and streak leaves speed/streak clean.
        let first = store.submit(
            summary(
                mode: .colorMemory,
                accuracy: 0.5,
                medianReactionMs: Int.min,
                bestReactionMs: -25,
                longestStreak: Int.min
            ),
            at: day1
        )
        XCTAssertFalse(first.isNewBestSpeed)
        XCTAssertTrue(first.isNewBestAccuracy)
        XCTAssertFalse(first.isNewBestStreak)
        XCTAssertNil(first.record.bestMedianReactionMs)
        XCTAssertNil(first.record.bestSingleReactionMs)
        XCTAssertEqual(first.record.bestStreak, 0)
        XCTAssertEqual(first.record.recentMedianMs, [])

        // Establish valid bests.
        _ = store.submit(
            summary(mode: .colorMemory, accuracy: 0.75, medianReactionMs: 410, bestReactionMs: 290, longestStreak: 5),
            at: day1
        )

        // Subsequent negative bestReactionMs / medianReactionMs must not overwrite existing bests.
        let after = store.submit(
            summary(
                mode: .colorMemory,
                accuracy: 0.5,
                medianReactionMs: -1,
                bestReactionMs: Int.min,
                longestStreak: -10
            ),
            at: day2
        )
        XCTAssertFalse(after.isNewBestSpeed)
        XCTAssertFalse(after.isNewBestStreak)
        XCTAssertEqual(after.record.bestMedianReactionMs, 410)
        XCTAssertEqual(after.record.bestSingleReactionMs, 290)
        XCTAssertEqual(after.record.bestStreak, 5)
        XCTAssertEqual(after.record.recentMedianMs, [410])
    }

    func test_practiceModeRecord_initSanitizesBounds_andTrendDeltaNeverOverflows() {
        let sanitized = PracticeModeRecord(
            completedRuns: -5,
            bestMedianReactionMs: -10,
            bestSingleReactionMs: 0,
            bestAccuracy: .nan,
            bestStreak: -3,
            recentMedianMs: [-5, 0, 500, 400]
        )
        XCTAssertEqual(sanitized.completedRuns, 0)
        XCTAssertNil(sanitized.bestMedianReactionMs)
        XCTAssertNil(sanitized.bestSingleReactionMs)
        XCTAssertEqual(sanitized.bestAccuracy, 0, accuracy: 1e-9)
        XCTAssertEqual(sanitized.bestStreak, 0)
        XCTAssertEqual(sanitized.recentMedianMs, [500, 400])
        XCTAssertEqual(sanitized.recentTrendDeltaMs, -100)

        // Extreme mutated values saturate instead of trapping.
        var rising = PracticeModeRecord()
        rising.recentMedianMs = [Int.min, Int.max]
        XCTAssertEqual(rising.recentTrendDeltaMs, Int.max)

        var falling = PracticeModeRecord()
        falling.recentMedianMs = [Int.max, Int.min]
        XCTAssertEqual(falling.recentTrendDeltaMs, Int.min)
    }

    // MARK: - Wave-14 Track A regressions (non-finite dates & thread safety)

    func test_submit_nonFiniteDate_fallsBackToFiniteDateAndPersists() throws {
        for nonFiniteInterval in [Double.nan, Double.infinity, -Double.infinity] {
            let defaults = makeIsolatedDefaults()
            let store = PracticeStatsStore(defaults: defaults)
            let badDate = Date(timeIntervalSinceReferenceDate: nonFiniteInterval)

            let before = Date()
            let delta = store.submit(summary(medianReactionMs: 390), at: badDate)
            let after = Date()

            let lastPlayed = try XCTUnwrap(delta.record.lastPlayedAt)
            XCTAssertTrue(lastPlayed.timeIntervalSinceReferenceDate.isFinite)
            XCTAssertGreaterThanOrEqual(lastPlayed, before.addingTimeInterval(-1))
            XCTAssertLessThanOrEqual(lastPlayed, after.addingTimeInterval(1))

            // Persisted JSON must encode cleanly and round-trip across instances.
            let reloaded = PracticeStatsStore(defaults: defaults)
            let persisted = try XCTUnwrap(reloaded.record(for: .speedDrill))
            XCTAssertEqual(persisted.completedRuns, 1)
            XCTAssertEqual(persisted.bestMedianReactionMs, 390)
            let persistedDate = try XCTUnwrap(persisted.lastPlayedAt)
            XCTAssertTrue(persistedDate.timeIntervalSinceReferenceDate.isFinite)
        }
    }

    func test_concurrentSubmitsAndReads_areThreadSafeAndLoseNoRuns() throws {
        let defaults = makeIsolatedDefaults()
        let store = PracticeStatsStore(defaults: defaults)
        let iterations = 24
        let sample = summary(mode: .speedDrill, medianReactionMs: 400, bestReactionMs: 280, longestStreak: 5)
        let timestamp = day1

        let group = DispatchGroup()
        let workerQueue = DispatchQueue(label: "test.practice-stats.concurrent", attributes: .concurrent)

        for _ in 0..<iterations {
            group.enter()
            workerQueue.async {
                _ = store.submit(sample, at: timestamp)
                group.leave()
            }
            group.enter()
            workerQueue.async {
                _ = store.record(for: .speedDrill)
                group.leave()
            }
        }
        group.wait()

        let finalRecord = try XCTUnwrap(store.record(for: .speedDrill))
        XCTAssertEqual(finalRecord.completedRuns, iterations)
        XCTAssertEqual(finalRecord.bestMedianReactionMs, 400)

        let reloaded = try XCTUnwrap(PracticeStatsStore(defaults: defaults).record(for: .speedDrill))
        XCTAssertEqual(reloaded.completedRuns, iterations)
    }

    // MARK: - Wave-59: Lossy per-mode decoding

    func test_corruptSingleModeEntry_preservesHealthyModesAcrossReadAndSubmit() throws {
        let mixedJSON = """
        {
          "speedDrill": {
            "bestAccuracy": 0.875,
            "bestMedianReactionMs": 410,
            "bestSingleReactionMs": 290,
            "bestStreak": 5,
            "completedRuns": 3,
            "recentMedianMs": [450, 410]
          },
          "guided": {
            "bestAccuracy": 1.0,
            "bestMedianReactionMs": 520,
            "bestSingleReactionMs": 390,
            "bestStreak": 4,
            "completedRuns": 2,
            "recentMedianMs": [580, 520]
          },
          "colorMemory": {
            "completedRuns": "not-an-int"
          }
        }
        """
        let defaults = makeIsolatedDefaults()
        defaults.set(Data(mixedJSON.utf8), forKey: PracticeStatsStore.storageKey)
        let store = PracticeStatsStore(defaults: defaults)

        let speed = try XCTUnwrap(store.record(for: .speedDrill))
        XCTAssertEqual(speed.completedRuns, 3)
        XCTAssertEqual(speed.bestMedianReactionMs, 410)
        XCTAssertEqual(speed.bestSingleReactionMs, 290)
        XCTAssertEqual(speed.bestAccuracy, 0.875, accuracy: 1e-9)
        XCTAssertEqual(speed.bestStreak, 5)
        XCTAssertEqual(speed.recentMedianMs, [450, 410])

        let guided = try XCTUnwrap(store.record(for: .guided))
        XCTAssertEqual(guided.completedRuns, 2)
        XCTAssertEqual(guided.bestMedianReactionMs, 520)
        XCTAssertEqual(guided.bestSingleReactionMs, 390)
        XCTAssertEqual(guided.bestAccuracy, 1.0, accuracy: 1e-9)
        XCTAssertEqual(guided.bestStreak, 4)
        XCTAssertEqual(guided.recentMedianMs, [580, 520])

        XCTAssertNil(store.record(for: .colorMemory))

        // Submitting a run for the previously corrupted mode must preserve both healthy modes.
        let delta = store.submit(
            summary(mode: .colorMemory, accuracy: 0.75, medianReactionMs: 480, bestReactionMs: 360, longestStreak: 3),
            at: day2
        )
        XCTAssertNil(delta.previousBestMedianMs)
        XCTAssertEqual(delta.record.completedRuns, 1)
        XCTAssertEqual(delta.record.bestMedianReactionMs, 480)

        let reloaded = PracticeStatsStore(defaults: defaults)
        XCTAssertEqual(reloaded.record(for: .speedDrill), speed)
        XCTAssertEqual(reloaded.record(for: .guided), guided)
        XCTAssertEqual(reloaded.record(for: .colorMemory), delta.record)
    }

    func test_corruptModeVariants_missingFieldsWrongTypeAndNull_preserveHealthyModes() throws {
        let variants: [String] = [
            // Missing required fields (bestAccuracy, bestStreak)
            """
            {
              "speedDrill": { "bestAccuracy": 0.5, "bestStreak": 2, "completedRuns": 1 },
              "guided": { "bestAccuracy": 0.75, "bestStreak": 3, "completedRuns": 2 },
              "colorMemory": { "completedRuns": 4 }
            }
            """,
            // Wrong value type (scalar string instead of object)
            """
            {
              "speedDrill": { "bestAccuracy": 0.5, "bestStreak": 2, "completedRuns": 1 },
              "guided": { "bestAccuracy": 0.75, "bestStreak": 3, "completedRuns": 2 },
              "colorMemory": "corrupted"
            }
            """,
            // Null entry
            """
            {
              "speedDrill": { "bestAccuracy": 0.5, "bestStreak": 2, "completedRuns": 1 },
              "guided": { "bestAccuracy": 0.75, "bestStreak": 3, "completedRuns": 2 },
              "colorMemory": null
            }
            """,
        ]

        for json in variants {
            let defaults = makeIsolatedDefaults()
            defaults.set(Data(json.utf8), forKey: PracticeStatsStore.storageKey)
            let store = PracticeStatsStore(defaults: defaults)

            XCTAssertEqual(store.record(for: .speedDrill)?.completedRuns, 1)
            XCTAssertEqual(store.record(for: .guided)?.completedRuns, 2)
            XCTAssertNil(store.record(for: .colorMemory))
        }

        // Top-level non-object JSON still degrades cleanly to empty.
        for nonObject in ["[]", "\"hello\"", "42", "null"] {
            let defaults = makeIsolatedDefaults()
            defaults.set(Data(nonObject.utf8), forKey: PracticeStatsStore.storageKey)
            let store = PracticeStatsStore(defaults: defaults)
            for mode in PracticeMode.allCases {
                XCTAssertNil(store.record(for: mode))
            }
        }
    }
}
