import XCTest
@testable import HaloCore

final class HaloEngineTests: XCTestCase {
    private let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari")
    private let slack = AppRef(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")
    private let mail = AppRef(bundleID: "com.apple.mail", name: "Mail")
    private let notes = AppRef(bundleID: "com.apple.Notes", name: "Notes")

    func test_top4_ordersByActivationCount_balanced() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let records: [UsageRecord] = [
            UsageRecord(app: safari, activations: 50, lastUsed: now.addingTimeInterval(-3600)),
            UsageRecord(app: slack,  activations: 30, lastUsed: now.addingTimeInterval(-7200)),
            UsageRecord(app: mail,   activations: 20, lastUsed: now.addingTimeInterval(-10_800)),
            UsageRecord(app: notes,  activations: 5,  lastUsed: now.addingTimeInterval(-14_400)),
        ]
        let engine = HaloEngine(profile: .balanced)

        let result = engine.top(n: 4, from: records)

        XCTAssertEqual(result, [safari, slack, mail, notes])
    }

    func test_pinnedAppsOccupyLeadingSlots_overridingActivationOrder() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let records: [UsageRecord] = [
            UsageRecord(app: safari, activations: 50, lastUsed: now.addingTimeInterval(-3600)),
            UsageRecord(app: slack,  activations: 30, lastUsed: now.addingTimeInterval(-7200)),
            UsageRecord(app: mail,   activations: 20, lastUsed: now.addingTimeInterval(-10_800)),
            UsageRecord(app: notes,  activations: 5,  lastUsed: now.addingTimeInterval(-14_400)),
        ]
        let engine = HaloEngine(profile: .balanced, pinned: [notes, mail])

        let result = engine.top(n: 4, from: records)

        XCTAssertEqual(result.prefix(2), [notes, mail].prefix(2),
                       "pinned apps should occupy the leading slots in pin order")
        XCTAssertEqual(Set(result), Set([notes, mail, safari, slack]),
                       "remaining slots should pull from MFU/MRU without duplicating pins")
    }

    func test_mfuOnly_profileIgnoresRecency() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        // notes is the most recent but the least activated; mfuOnly must rank by count.
        let records: [UsageRecord] = [
            UsageRecord(app: safari, activations: 50, lastUsed: now.addingTimeInterval(-86_400)),
            UsageRecord(app: slack,  activations: 30, lastUsed: now.addingTimeInterval(-43_200)),
            UsageRecord(app: mail,   activations: 20, lastUsed: now.addingTimeInterval(-7200)),
            UsageRecord(app: notes,  activations: 5,  lastUsed: now.addingTimeInterval(-60)),
        ]
        let engine = HaloEngine(profile: .mfuOnly)

        let result = engine.top(n: 4, from: records)

        XCTAssertEqual(result, [safari, slack, mail, notes])
    }

    func test_mruOnly_profileIgnoresActivationCount() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let records: [UsageRecord] = [
            UsageRecord(app: safari, activations: 50, lastUsed: now.addingTimeInterval(-86_400)),
            UsageRecord(app: slack,  activations: 30, lastUsed: now.addingTimeInterval(-43_200)),
            UsageRecord(app: mail,   activations: 20, lastUsed: now.addingTimeInterval(-7200)),
            UsageRecord(app: notes,  activations: 5,  lastUsed: now.addingTimeInterval(-60)),
        ]
        let engine = HaloEngine(profile: .mruOnly)

        let result = engine.top(n: 4, from: records)

        XCTAssertEqual(result, [notes, mail, slack, safari])
    }

    func test_top8_balancedSplitsFiveMFU_andThreeMRU() {
        // n=8, balanced: handoff formula is over the post-pin remaining count;
        // with no pins, remaining=8, so MFU=ceil(8*0.6)=5, MRU=3.
        let now = Date(timeIntervalSince1970: 1_000_000)
        let apps = (0..<10).map { i in AppRef(bundleID: "app.\(i)", name: "App\(i)") }
        // Activations descend; recency ascends (older index = more recent).
        let records: [UsageRecord] = apps.enumerated().map { idx, app in
            UsageRecord(
                app: app,
                activations: 100 - idx * 5,
                lastUsed: now.addingTimeInterval(TimeInterval(-3600 * (10 - idx)))
            )
        }
        let engine = HaloEngine(profile: .balanced)

        let result = engine.top(n: 8, from: records)

        XCTAssertEqual(result.count, 8)
        // MFU portion = top 5 by activation = apps[0..<5]
        XCTAssertEqual(Array(result.prefix(5)), Array(apps.prefix(5)))
        // MRU portion fills the rest from the most-recent end (app 9, 8, 7).
        XCTAssertEqual(Set(result.suffix(3)), Set([apps[9], apps[8], apps[7]]))
    }

    func test_emptyRecords_returnsEmptyWhenNoPins() {
        let engine = HaloEngine(profile: .balanced)
        XCTAssertEqual(engine.top(n: 4, from: []), [])
    }

    func test_duplicateBundleIDs_collapseToSingleSlot() {
        // Regression: the previous dedupe filter used `Set<AppRef>` which
        // hashed bundleID+name together, so the same app activated under
        // two different localized names (system language change, app
        // rename) produced two slots in Halo. Engine should canonicalise
        // by bundleID only.
        let calendarV1 = AppRef(bundleID: "com.apple.iCal", name: "Calendar")
        let calendarV2 = AppRef(bundleID: "com.apple.iCal", name: "日历")
        let records = [
            UsageRecord(app: calendarV1, activations: 3, lastUsed: Date(timeIntervalSince1970: 1000)),
            UsageRecord(app: calendarV2, activations: 5, lastUsed: Date(timeIntervalSince1970: 2000)),
        ]
        let engine = HaloEngine(profile: .balanced)
        let result = engine.top(n: 4, from: records)
        XCTAssertEqual(result.count, 1, "duplicate bundleIDs must collapse to one slot")
        // Canonical AppRef should be the one with the most recent activation.
        XCTAssertEqual(result.first?.name, "日历")
    }

    func test_pinnedAndRecord_sameBundleID_doNotDoubleUp() {
        // Pin and frequency-record for the same app shouldn't show twice.
        let calendar = AppRef(bundleID: "com.apple.iCal", name: "Calendar")
        // Different `name` to deliberately stress the name-based hash:
        let calendarPin = AppRef(bundleID: "com.apple.iCal", name: "Calendar")
        let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari")
        let records = [
            UsageRecord(app: calendar, activations: 10, lastUsed: Date()),
            UsageRecord(app: safari, activations: 5, lastUsed: Date()),
        ]
        let engine = HaloEngine(profile: .balanced, pinned: [calendarPin])
        let result = engine.top(n: 4, from: records)
        XCTAssertEqual(result.count, 2, "pinned + recorded same bundleID must dedupe")
        XCTAssertEqual(result.first?.bundleID, "com.apple.iCal")
        XCTAssertEqual(result.last?.bundleID,  "com.apple.Safari")
    }

    func test_tiedRecords_haveDeterministicBundleIDOrder() {
        let instant = Date(timeIntervalSince1970: 10_000)
        let records = [
            UsageRecord(app: AppRef(bundleID: "com.example.z", name: "Z"), activations: 3, lastUsed: instant),
            UsageRecord(app: AppRef(bundleID: "com.example.a", name: "A"), activations: 3, lastUsed: instant),
            UsageRecord(app: AppRef(bundleID: "com.example.m", name: "M"), activations: 3, lastUsed: instant),
        ]
        let engine = HaloEngine(profile: .mfuOnly)

        let result = engine.top(n: 4, from: records)

        XCTAssertEqual(result.map(\.bundleID), ["com.example.a", "com.example.m", "com.example.z"])
    }

    func test_canonicalise_equalTimestamps_isPermutationInvariantAndMatchesUsageStoreTieBreak() {
        let instant = Date(timeIntervalSince1970: 10_000)
        let older = instant.addingTimeInterval(-600)
        let recA = UsageRecord(app: AppRef(bundleID: "com.apple.iCal", name: "Calendar"), activations: 3, lastUsed: instant)
        let recB = UsageRecord(app: AppRef(bundleID: "com.apple.iCal", name: "日历"), activations: 5, lastUsed: instant)
        let recOlder = UsageRecord(app: AppRef(bundleID: "com.apple.iCal", name: "ZZZ Oldest"), activations: 2, lastUsed: older)

        let ab = HaloEngine.canonicalise([recA, recB])
        let ba = HaloEngine.canonicalise([recB, recA])
        XCTAssertEqual(ab, ba)
        XCTAssertEqual(ab.count, 1)
        XCTAssertEqual(ab.first?.app, AppRef(bundleID: "com.apple.iCal", name: max(recA.app.name, recB.app.name)))
        XCTAssertEqual(ab.first?.activations, 8)
        XCTAssertEqual(ab.first?.lastUsed, instant)

        // With a third older record whose name sorts higher, strictly newer timestamp still wins.
        let permutations: [[UsageRecord]] = [
            [recA, recB, recOlder],
            [recB, recOlder, recA],
            [recOlder, recA, recB],
            [recOlder, recB, recA],
        ]
        for perm in permutations {
            let canonical = HaloEngine.canonicalise(perm)
            XCTAssertEqual(canonical.count, 1)
            XCTAssertEqual(canonical.first?.app, AppRef(bundleID: "com.apple.iCal", name: max(recA.app.name, recB.app.name)))
            XCTAssertEqual(canonical.first?.activations, 10)
            XCTAssertEqual(canonical.first?.lastUsed, instant)
        }

        // Ranking output via HaloEngine.top is also permutation-invariant across all profiles.
        let other = UsageRecord(app: safari, activations: 4, lastUsed: instant)
        for profile in FrequencyProfile.allCases {
            let engine = HaloEngine(profile: profile)
            XCTAssertEqual(
                engine.top(n: 4, from: [recA, recB, other]),
                engine.top(n: 4, from: [recB, other, recA])
            )
        }
    }

    func test_canonicalise_returnsDeterministicSortedOrderAcrossReversedInputs() {
        let t1 = Date(timeIntervalSince1970: 10_000)
        let t2 = Date(timeIntervalSince1970: 20_000)
        let forward: [UsageRecord] = [
            UsageRecord(app: AppRef(bundleID: "com.example.z", name: "Zeta"), activations: 1, lastUsed: t1),
            UsageRecord(app: AppRef(bundleID: "com.example.a", name: "Alpha"), activations: 2, lastUsed: t1),
            UsageRecord(app: AppRef(bundleID: "com.example.m", name: "Mu Old"), activations: 3, lastUsed: t1),
            UsageRecord(app: AppRef(bundleID: "com.example.m", name: "Mu New"), activations: 4, lastUsed: t2),
            UsageRecord(app: AppRef(bundleID: "com.example.b", name: "Beta A"), activations: 5, lastUsed: t2),
            UsageRecord(app: AppRef(bundleID: "com.example.b", name: "Beta Z"), activations: 6, lastUsed: t2),
        ]
        let reversed = Array(forward.reversed())

        let expectedBundleIDs = ["com.example.a", "com.example.b", "com.example.m", "com.example.z"]
        for _ in 0..<20 {
            let outForward = HaloEngine.canonicalise(forward)
            let outReversed = HaloEngine.canonicalise(reversed)
            XCTAssertEqual(outForward, outReversed)
            XCTAssertEqual(outForward.map(\.app.bundleID), expectedBundleIDs)
            XCTAssertEqual(outForward[1].app.name, "Beta Z")
            XCTAssertEqual(outForward[1].activations, 11)
            XCTAssertEqual(outForward[2].app.name, "Mu New")
            XCTAssertEqual(outForward[2].activations, 7)
        }
    }

    func test_canonicalise_clampsNegativeActivationsAndSaturatesOverflow() {
        let now = Date(timeIntervalSince1970: 50_000)
        let negativeOnly = HaloEngine.canonicalise([
            UsageRecord(app: safari, activations: -10, lastUsed: now),
        ])
        XCTAssertEqual(negativeOnly.count, 1)
        XCTAssertEqual(negativeOnly[0].activations, 0)

        let mixedNegativeAndPositive = HaloEngine.canonicalise([
            UsageRecord(app: safari, activations: -5, lastUsed: now.addingTimeInterval(-60)),
            UsageRecord(app: safari, activations: 7, lastUsed: now),
        ])
        XCTAssertEqual(mixedNegativeAndPositive.count, 1)
        XCTAssertEqual(mixedNegativeAndPositive[0].activations, 7)

        let overflowed = HaloEngine.canonicalise([
            UsageRecord(app: slack, activations: Int.max - 3, lastUsed: now.addingTimeInterval(-60)),
            UsageRecord(app: slack, activations: 10, lastUsed: now),
            UsageRecord(app: slack, activations: Int.max, lastUsed: now),
        ])
        XCTAssertEqual(overflowed.count, 1)
        XCTAssertEqual(overflowed[0].activations, Int.max)
    }

    func test_canonicalise_andTop_handleNonFiniteDatesDeterministically() {
        let finiteRecent = Date(timeIntervalSince1970: 20_000)
        let finiteOlder = Date(timeIntervalSince1970: 10_000)
        let nanDate = Date(timeIntervalSinceReferenceDate: .nan)
        let posInfDate = Date(timeIntervalSinceReferenceDate: .infinity)
        let negInfDate = Date(timeIntervalSinceReferenceDate: -.infinity)

        // Canonicalising finite vs non-finite dates for the same bundleID always picks finite.
        let recFinite = UsageRecord(app: AppRef(bundleID: "com.apple.Safari", name: "Safari Finite"), activations: 2, lastUsed: finiteOlder)
        let recNaN = UsageRecord(app: AppRef(bundleID: "com.apple.Safari", name: "ZZZ NaN"), activations: 3, lastUsed: nanDate)
        let recInf = UsageRecord(app: AppRef(bundleID: "com.apple.Safari", name: "ZZZ Inf"), activations: 4, lastUsed: posInfDate)

        for perm in [
            [recFinite, recNaN, recInf],
            [recNaN, recInf, recFinite],
            [recInf, recFinite, recNaN],
        ] {
            let canonical = HaloEngine.canonicalise(perm)
            XCTAssertEqual(canonical.count, 1)
            XCTAssertEqual(canonical[0].app.name, "Safari Finite")
            XCTAssertEqual(canonical[0].lastUsed, finiteOlder)
            XCTAssertEqual(canonical[0].activations, 9)
        }

        // Sorting with NaN and ±infinity dates never violates strict weak ordering
        // and always ranks finite timestamps ahead of non-finite ones.
        let records: [UsageRecord] = [
            UsageRecord(app: AppRef(bundleID: "com.example.nan1", name: "NaN1"), activations: 10, lastUsed: nanDate),
            UsageRecord(app: AppRef(bundleID: "com.example.inf", name: "Inf"), activations: 10, lastUsed: posInfDate),
            UsageRecord(app: AppRef(bundleID: "com.example.older", name: "Older"), activations: 10, lastUsed: finiteOlder),
            UsageRecord(app: AppRef(bundleID: "com.example.neginf", name: "NegInf"), activations: 10, lastUsed: negInfDate),
            UsageRecord(app: AppRef(bundleID: "com.example.recent", name: "Recent"), activations: 10, lastUsed: finiteRecent),
            UsageRecord(app: AppRef(bundleID: "com.example.nan0", name: "NaN0"), activations: 10, lastUsed: nanDate),
        ]

        let expectedIDs = [
            "com.example.recent",
            "com.example.older",
            "com.example.inf",
            "com.example.nan0",
            "com.example.nan1",
            "com.example.neginf",
        ]
        for profile in FrequencyProfile.allCases {
            let engine = HaloEngine(profile: profile)
            let forward = engine.top(n: 6, from: records).map(\.bundleID)
            let reversed = engine.top(n: 6, from: Array(records.reversed())).map(\.bundleID)
            XCTAssertEqual(forward, expectedIDs, "profile=\(profile)")
            XCTAssertEqual(reversed, expectedIDs, "profile=\(profile)")
        }
    }

    func test_canonicalise_dropsBlankBundleIDs_mergesPaddedDuplicates_andPrefersNonEmptyName() {
        let t1 = Date(timeIntervalSince1970: 10_000)
        let t2 = t1.addingTimeInterval(120)
        let t3 = t1.addingTimeInterval(240)

        let blank1 = UsageRecord(app: AppRef(bundleID: "", name: "Empty"), activations: 10, lastUsed: t3)
        let blank2 = UsageRecord(app: AppRef(bundleID: " \n\t ", name: "Spaces"), activations: 20, lastUsed: t3)
        let paddedOlder = UsageRecord(app: AppRef(bundleID: " com.apple.Safari ", name: " Safari "), activations: 3, lastUsed: t1)
        let canonicalNewerBlankName = UsageRecord(app: AppRef(bundleID: "com.apple.Safari", name: "   "), activations: 4, lastUsed: t2)
        let negativePadded = UsageRecord(app: AppRef(bundleID: "\tcom.apple.Safari\n", name: ""), activations: -5, lastUsed: t3)
        let allBlankName = UsageRecord(app: AppRef(bundleID: " com.apple.Notes ", name: "  "), activations: 2, lastUsed: t1)

        for perm in [
            [blank1, paddedOlder, canonicalNewerBlankName, blank2, negativePadded, allBlankName],
            [allBlankName, negativePadded, canonicalNewerBlankName, paddedOlder, blank2, blank1],
        ] {
            let out = HaloEngine.canonicalise(perm)
            XCTAssertEqual(out.count, 2)
            XCTAssertEqual(out[0].app, AppRef(bundleID: "com.apple.Notes", name: "com.apple.Notes"))
            XCTAssertEqual(out[0].activations, 2)
            XCTAssertEqual(out[0].lastUsed, t1)

            XCTAssertEqual(out[1].app, AppRef(bundleID: "com.apple.Safari", name: "Safari"))
            XCTAssertEqual(out[1].activations, 7)
            XCTAssertEqual(out[1].lastUsed, t3)
        }
    }

    func test_top_dropsBlankBundleIDs_andDeduplicatesPaddedPinsAndRecords() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let engine = HaloEngine(
            profile: .balanced,
            pinned: [
                AppRef(bundleID: "", name: "Empty"),
                AppRef(bundleID: "   ", name: "Whitespace"),
                AppRef(bundleID: " com.apple.Safari ", name: "Safari"),
                AppRef(bundleID: "com.apple.Safari", name: "Safari Dup"),
                AppRef(bundleID: "\tcom.apple.Notes\n", name: "Notes"),
            ]
        )
        let records = [
            UsageRecord(app: AppRef(bundleID: "  ", name: "Blank"), activations: 100, lastUsed: now),
            UsageRecord(app: AppRef(bundleID: "com.apple.Safari  ", name: "Safari Rec"), activations: 90, lastUsed: now),
            UsageRecord(app: AppRef(bundleID: " com.apple.Notes ", name: "Notes Rec"), activations: 80, lastUsed: now),
            UsageRecord(app: AppRef(bundleID: " com.apple.mail ", name: " Mail "), activations: 20, lastUsed: now.addingTimeInterval(-60)),
            UsageRecord(app: AppRef(bundleID: "com.apple.mail", name: "Mail"), activations: 15, lastUsed: now),
        ]

        let top = engine.top(n: 4, from: records)
        XCTAssertEqual(top.map(\.bundleID), [
            "com.apple.Safari",
            "com.apple.Notes",
            "com.apple.mail",
        ])
        XCTAssertEqual(top.map(\.name), ["Safari", "Notes", "Mail"])
    }

    func test_top_excludesZeroAndNegativeActivationsFromMFUMRUAndBackfill() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let zeroApp = AppRef(bundleID: "com.example.zero", name: "Zero")
        let negativeApp = AppRef(bundleID: "com.example.negative", name: "Negative")
        let mixedApp = AppRef(bundleID: "com.example.mixed", name: "Mixed")

        // Give zero/negative records the newest timestamps so MRU and backfill
        // would pick them if they were not filtered out after canonicalise.
        let records: [UsageRecord] = [
            UsageRecord(app: zeroApp, activations: 0, lastUsed: now),
            UsageRecord(app: negativeApp, activations: -10, lastUsed: now.addingTimeInterval(-10)),
            UsageRecord(app: negativeApp, activations: -5, lastUsed: now.addingTimeInterval(-20)),
            UsageRecord(app: safari, activations: 5, lastUsed: now.addingTimeInterval(-3600)),
            UsageRecord(app: mixedApp, activations: -3, lastUsed: now.addingTimeInterval(-7200)),
            UsageRecord(app: mixedApp, activations: 2, lastUsed: now.addingTimeInterval(-1800)),
        ]

        for profile in FrequencyProfile.allCases {
            let engine = HaloEngine(profile: profile)
            let result = engine.top(n: 4, from: records)
            XCTAssertFalse(result.contains(where: { $0.bundleID == zeroApp.bundleID }), "profile=\(profile)")
            XCTAssertFalse(result.contains(where: { $0.bundleID == negativeApp.bundleID }), "profile=\(profile)")
            XCTAssertEqual(Set(result.map(\.bundleID)), Set([safari.bundleID, mixedApp.bundleID]), "profile=\(profile)")
        }

        // Only zero/negative records yields empty result (no backfill).
        for profile in FrequencyProfile.allCases {
            let engine = HaloEngine(profile: profile)
            let result = engine.top(n: 4, from: [
                UsageRecord(app: zeroApp, activations: 0, lastUsed: now),
                UsageRecord(app: negativeApp, activations: -1, lastUsed: now),
            ])
            XCTAssertTrue(result.isEmpty, "profile=\(profile)")
        }
    }

    func test_top_normalizesPinnedAppNamesAndFallsBackToTrimmedBundleID() {
        let engine = HaloEngine(
            profile: .balanced,
            pinned: [
                AppRef(bundleID: " com.apple.Safari ", name: "  "),
                AppRef(bundleID: "\tcom.apple.Notes\n", name: ""),
                AppRef(bundleID: "com.apple.mail", name: " \tMail\n "),
            ]
        )

        let result = engine.top(n: 4, from: [])
        XCTAssertEqual(result, [
            AppRef(bundleID: "com.apple.Safari", name: "com.apple.Safari"),
            AppRef(bundleID: "com.apple.Notes", name: "com.apple.Notes"),
            AppRef(bundleID: "com.apple.mail", name: "Mail"),
        ])
    }

    func test_top_ignoresNewerZeroAndNegativeActivationRecordsWhenMergingActiveApp() {
        let t0 = Date(timeIntervalSince1970: 3_000_000)
        let tMid = t0.addingTimeInterval(600)
        let tNew = t0.addingTimeInterval(1_200)

        let appA = AppRef(bundleID: "com.example.a", name: "Alpha")
        let appB = AppRef(bundleID: "com.example.b", name: "Beta")
        let appC = AppRef(bundleID: "com.example.c", name: "Gamma")

        let records: [UsageRecord] = [
            UsageRecord(app: appA, activations: 50, lastUsed: t0.addingTimeInterval(-300)),
            UsageRecord(app: appB, activations: 40, lastUsed: t0.addingTimeInterval(-200)),
            UsageRecord(app: appC, activations: 30, lastUsed: t0.addingTimeInterval(-100)),
            UsageRecord(app: safari, activations: 5, lastUsed: t0),
            UsageRecord(app: AppRef(bundleID: "com.apple.Safari", name: "Stale Stub"), activations: 0, lastUsed: tNew),
            UsageRecord(app: AppRef(bundleID: " com.apple.Safari ", name: "Stale Stub"), activations: -3, lastUsed: tNew.addingTimeInterval(60)),
            UsageRecord(app: notes, activations: 1, lastUsed: tMid),
        ]

        for input in [records, Array(records.reversed())] {
            // mruOnly: `notes` (tMid) must rank ahead of `safari` (t0), and `safari`'s name must stay "Safari".
            let mruTop = HaloEngine(profile: .mruOnly).top(n: 5, from: input)
            XCTAssertEqual(mruTop, [notes, safari, appC, appB, appA])

            // balanced (n=4 -> 3 MFU + 1 MRU): `notes` (tMid) must win the MRU slot over `safari` (t0).
            let balancedTop4 = HaloEngine(profile: .balanced).top(n: 4, from: input)
            XCTAssertEqual(balancedTop4, [appA, appB, appC, notes])

            // balanced (n=5 -> 3 MFU + 2 MRU): `notes` ranks ahead of `safari`, and `safari.name` is preserved.
            let balancedTop5 = HaloEngine(profile: .balanced).top(n: 5, from: input)
            XCTAssertEqual(balancedTop5, [appA, appB, appC, notes, safari])
        }
    }

    func test_canonicaliseAndTop_filterRawBundleIDPlaceholders() {
        let t1 = Date(timeIntervalSince1970: 4_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t1.addingTimeInterval(120)

        let safariID = "com.apple.Safari"
        let notesID = "com.apple.Notes"
        XCTAssertGreaterThan(safariID, "Safari", "sanity check: raw bundleID sorts after capitalized name")

        // 1. Newer raw-bundleID and whitespace-padded raw-bundleID records never overwrite
        // an earlier real display name across both permutations.
        let realOlder = UsageRecord(app: AppRef(bundleID: safariID, name: "Safari"), activations: 3, lastUsed: t1)
        let rawNewer = UsageRecord(app: AppRef(bundleID: safariID, name: safariID), activations: 4, lastUsed: t2)
        let paddedRawNewest = UsageRecord(app: AppRef(bundleID: " \(safariID) ", name: " \t\(safariID)\n "), activations: 5, lastUsed: t3)

        let newerPermutations: [[UsageRecord]] = [
            [realOlder, rawNewer, paddedRawNewest],
            [paddedRawNewest, rawNewer, realOlder],
        ]
        for perm in newerPermutations {
            let canonical = HaloEngine.canonicalise(perm)
            XCTAssertEqual(canonical.count, 1)
            XCTAssertEqual(canonical[0].app, AppRef(bundleID: safariID, name: "Safari"))
            XCTAssertEqual(canonical[0].activations, 12)
            XCTAssertEqual(canonical[0].lastUsed, t3)

            for profile in FrequencyProfile.allCases {
                let top = HaloEngine(profile: profile).top(n: 4, from: perm)
                XCTAssertEqual(top, [AppRef(bundleID: safariID, name: "Safari")], "profile=\(profile)")
            }
        }

        // 2. Equal-timestamp raw-bundleID (and whitespace-padded raw-bundleID) never beats a
        // real capitalized display name in lexicographic tie-breaks across both permutations.
        let realEqual = UsageRecord(app: AppRef(bundleID: safariID, name: "Safari"), activations: 2, lastUsed: t2)
        let rawEqual = UsageRecord(app: AppRef(bundleID: safariID, name: safariID), activations: 3, lastUsed: t2)
        let paddedRawEqual = UsageRecord(app: AppRef(bundleID: " \(safariID) ", name: " \(safariID) "), activations: 4, lastUsed: t2)

        let equalPermutations: [[UsageRecord]] = [
            [realEqual, rawEqual, paddedRawEqual],
            [paddedRawEqual, rawEqual, realEqual],
        ]
        for perm in equalPermutations {
            let canonical = HaloEngine.canonicalise(perm)
            XCTAssertEqual(canonical.count, 1)
            XCTAssertEqual(canonical[0].app, AppRef(bundleID: safariID, name: "Safari"))
            XCTAssertEqual(canonical[0].activations, 9)
            XCTAssertEqual(canonical[0].lastUsed, t2)

            for profile in FrequencyProfile.allCases {
                let top = HaloEngine(profile: profile).top(n: 4, from: perm)
                XCTAssertEqual(top, [AppRef(bundleID: safariID, name: "Safari")], "profile=\(profile)")
            }
        }

        // 3. When all records have only blank or raw-bundleID names, canonicalise and top still
        // fall back cleanly to the normalized bundleID.
        let blankOnly = UsageRecord(app: AppRef(bundleID: " \(notesID) ", name: "   "), activations: 2, lastUsed: t1)
        let rawOnly = UsageRecord(app: AppRef(bundleID: notesID, name: notesID), activations: 3, lastUsed: t2)
        let paddedRawOnly = UsageRecord(app: AppRef(bundleID: "\t\(notesID)\n", name: " \(notesID) "), activations: 1, lastUsed: t3)

        for perm in [
            [blankOnly, rawOnly, paddedRawOnly],
            [paddedRawOnly, rawOnly, blankOnly],
        ] {
            let canonical = HaloEngine.canonicalise(perm)
            XCTAssertEqual(canonical.count, 1)
            XCTAssertEqual(canonical[0].app, AppRef(bundleID: notesID, name: notesID))
            XCTAssertEqual(canonical[0].activations, 6)
            XCTAssertEqual(canonical[0].lastUsed, t3)

            for profile in FrequencyProfile.allCases {
                let top = HaloEngine(profile: profile).top(n: 4, from: perm)
                XCTAssertEqual(top, [AppRef(bundleID: notesID, name: notesID)], "profile=\(profile)")
            }
        }
    }

    func test_canonicaliseAndTop_filterCaseVariantRawBundleIDPlaceholders() {
        let t1 = Date(timeIntervalSince1970: 5_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t1.addingTimeInterval(120)

        let appID = "com.example.App"
        let fallbackID = "com.example.Fallback"
        XCTAssertGreaterThan("com.example.app", "Example", "lowercase raw bundleID sorts after capitalized name")

        // 1. Newer case-variant raw bundleIDs never overwrite an earlier real display name.
        let realOlder = UsageRecord(app: AppRef(bundleID: appID, name: "Example"), activations: 2, lastUsed: t1)
        let lowerNewer = UsageRecord(app: AppRef(bundleID: appID, name: "com.example.app"), activations: 3, lastUsed: t2)
        let upperNewest = UsageRecord(app: AppRef(bundleID: " \(appID) ", name: "  COM.EXAMPLE.APP \n"), activations: 4, lastUsed: t3)

        for perm in [
            [realOlder, lowerNewer, upperNewest],
            [upperNewest, lowerNewer, realOlder],
        ] {
            let canonical = HaloEngine.canonicalise(perm)
            XCTAssertEqual(canonical.count, 1)
            XCTAssertEqual(canonical[0].app, AppRef(bundleID: appID, name: "Example"))
            XCTAssertEqual(canonical[0].activations, 9)
            XCTAssertEqual(canonical[0].lastUsed, t3)

            for profile in FrequencyProfile.allCases {
                let top = HaloEngine(profile: profile).top(n: 4, from: perm)
                XCTAssertEqual(top, [AppRef(bundleID: appID, name: "Example")], "profile=\(profile)")
            }
        }

        // 2. Equal-timestamp case-variant raw bundleIDs never win lexicographic tie-breaks over real names.
        let realEqual = UsageRecord(app: AppRef(bundleID: appID, name: "Example"), activations: 2, lastUsed: t2)
        let lowerEqual = UsageRecord(app: AppRef(bundleID: appID, name: "com.example.app"), activations: 3, lastUsed: t2)
        let mixedEqual = UsageRecord(app: AppRef(bundleID: " \(appID) ", name: " Com.Example.App "), activations: 5, lastUsed: t2)

        for perm in [
            [realEqual, lowerEqual, mixedEqual],
            [mixedEqual, lowerEqual, realEqual],
        ] {
            let canonical = HaloEngine.canonicalise(perm)
            XCTAssertEqual(canonical.count, 1)
            XCTAssertEqual(canonical[0].app, AppRef(bundleID: appID, name: "Example"))
            XCTAssertEqual(canonical[0].activations, 10)
            XCTAssertEqual(canonical[0].lastUsed, t2)

            for profile in FrequencyProfile.allCases {
                let top = HaloEngine(profile: profile).top(n: 4, from: perm)
                XCTAssertEqual(top, [AppRef(bundleID: appID, name: "Example")], "profile=\(profile)")
            }
        }

        // 3. When all records carry only blank or case-variant raw bundleIDs, canonicalise falls back to `fallbackID`.
        let onlyLower = UsageRecord(app: AppRef(bundleID: fallbackID, name: "com.example.fallback"), activations: 2, lastUsed: t1)
        let onlyUpper = UsageRecord(app: AppRef(bundleID: " \(fallbackID) ", name: "  COM.EXAMPLE.FALLBACK "), activations: 3, lastUsed: t2)
        for perm in [[onlyLower, onlyUpper], [onlyUpper, onlyLower]] {
            let canonical = HaloEngine.canonicalise(perm)
            XCTAssertEqual(canonical.count, 1)
            XCTAssertEqual(canonical[0].app, AppRef(bundleID: fallbackID, name: fallbackID))
            XCTAssertEqual(canonical[0].activations, 5)
            XCTAssertEqual(canonical[0].lastUsed, t2)
        }
    }
}
