import XCTest
@testable import HaloCore

final class Wave197PracticeAndRunStatePolicyTests: XCTestCase {

    // MARK: - Helpers

    private func color(hue: Double, chroma: Double = 0.16, lightness: Double = 0.68) -> IdentityColor {
        IdentityColor(lightness: lightness, chroma: chroma, hue: hue)
    }

    private func makeTarget(
        slot: Int,
        name: String,
        bundleID: String?,
        color: IdentityColor? = nil
    ) -> PracticeTarget {
        PracticeTarget(slotIndex: slot, appName: name, bundleID: bundleID, color: color)
    }

    // MARK: - 1. PracticeSession.planColorWarmup

    func test_planColorWarmup_matchesCaseInsensitiveAndWhitespaceTrimmedSets() {
        let targets = [
            makeTarget(slot: 0, name: "Safari", bundleID: "  com.apple.Safari \n"),
            makeTarget(slot: 1, name: "Notes", bundleID: "\tCOM.APPLE.NOTES  "),
            makeTarget(slot: 2, name: "Mail", bundleID: " com.apple.Mail "),
            makeTarget(slot: 3, name: "Calendar", bundleID: "  com.apple.iCal  "),
            makeTarget(slot: 4, name: "Already Colored", bundleID: "com.apple.Music", color: color(hue: 15)),
            makeTarget(slot: 5, name: "Empty", bundleID: nil),
        ]

        let plan = PracticeSession.planColorWarmup(
            targets: targets,
            overrideBundleIDs: ["  COM.APPLE.SAFARI  ", "   ", "\n"],
            cachedChromaticBundleIDs: [" com.apple.notes\t", ""],
            cachedMonochromeBundleIDs: ["  COM.APPLE.MAIL\n", "  "]
        )

        XCTAssertTrue(plan.hasNewlyCachedColors)
        XCTAssertEqual(plan.missingBundleIDs, ["com.apple.iCal"])
    }

    func test_planColorWarmup_deduplicatesCaseVariantMissingTargetsPreservingFirstSeenTrimmedForm() {
        let targets = [
            makeTarget(slot: 0, name: "Safari 1", bundleID: "  com.apple.Safari \n"),
            makeTarget(slot: 1, name: "Safari 2", bundleID: "COM.APPLE.SAFARI"),
            makeTarget(slot: 2, name: "Safari 3", bundleID: "com.apple.safari"),
            makeTarget(slot: 3, name: "Notes 1", bundleID: "\tCOM.APPLE.Notes "),
            makeTarget(slot: 4, name: "Notes 2", bundleID: "com.apple.notes"),
        ]

        let plan = PracticeSession.planColorWarmup(
            targets: targets,
            overrideBundleIDs: [],
            cachedChromaticBundleIDs: [],
            cachedMonochromeBundleIDs: []
        )

        XCTAssertFalse(plan.hasNewlyCachedColors)
        XCTAssertEqual(plan.missingBundleIDs, ["com.apple.Safari", "COM.APPLE.Notes"])
    }

    func test_planColorWarmup_skipsBlankAndWhitespaceOnlyTargetBundleIDs() {
        let targets = [
            makeTarget(slot: 0, name: "Empty String", bundleID: ""),
            makeTarget(slot: 1, name: "Spaces", bundleID: "   \t\n  "),
            makeTarget(slot: 2, name: "Real App", bundleID: "  com.apple.Finder  "),
        ]

        // Even if blank entries exist in cachedChromaticBundleIDs, blank targets must never match.
        let plan = PracticeSession.planColorWarmup(
            targets: targets,
            overrideBundleIDs: [""],
            cachedChromaticBundleIDs: ["", "   "],
            cachedMonochromeBundleIDs: ["\n"]
        )

        XCTAssertFalse(plan.hasNewlyCachedColors)
        XCTAssertEqual(plan.missingBundleIDs, ["com.apple.Finder"])
    }

    func test_planColorWarmup_overrideTakesPrecedenceOverCachedChromatic() {
        let targets = [
            makeTarget(slot: 0, name: "Safari", bundleID: "com.apple.Safari"),
        ]

        let plan = PracticeSession.planColorWarmup(
            targets: targets,
            overrideBundleIDs: ["  COM.APPLE.SAFARI  "],
            cachedChromaticBundleIDs: ["com.apple.safari"],
            cachedMonochromeBundleIDs: []
        )

        XCTAssertFalse(plan.hasNewlyCachedColors)
        XCTAssertTrue(plan.missingBundleIDs.isEmpty)
    }

    // MARK: - 2. PracticeSession.updatingDisplayNames

    func test_updatingDisplayNames_prefersExactKeyThenDeterministicCaseInsensitiveFallback() {
        let slots = [
            makeTarget(slot: 0, name: "com.apple.Safari", bundleID: "  com.apple.Safari  "),
            makeTarget(slot: 1, name: "Com.Apple.Notes", bundleID: "Com.Apple.Notes"),
            makeTarget(slot: 2, name: "com.apple.Mail", bundleID: "com.apple.Mail"),
            makeTarget(slot: 3, name: "Empty", bundleID: nil),
        ]
        let session = PracticeSession(mode: .speedDrill, slots: slots, seed: 42)

        let updated = session.updatingDisplayNames([
            // Slot 0: exact trimmed key beats case variants
            "com.apple.Safari": "  Exact Safari  ",
            "COM.APPLE.SAFARI": "Upper Safari",
            "com.apple.safari": "Lower Safari",
            // Slot 1: exact misses -> deterministic fallback picks lexicographically first trimmed key ("COM.APPLE.NOTES")
            "com.apple.notes": "Lower Notes",
            "com.apple.Notes": "Mixed Notes",
            "COM.APPLE.NOTES": "Upper Notes",
            // Slot 2: clean unpadded key beats whitespace-padded key for the same winning case-variant trimmed key
            "  com.apple.mail  ": "Padded Mail",
            "com.apple.mail": "Clean Mail",
        ])

        XCTAssertEqual(updated.slots[0].appName, "Exact Safari")
        XCTAssertEqual(updated.slots[1].appName, "Upper Notes")
        XCTAssertEqual(updated.slots[2].appName, "Clean Mail")
        XCTAssertEqual(updated.slots[3].appName, "Empty")

        // Every generated target mirrors its slot's updated display name.
        for target in updated.targets {
            XCTAssertEqual(target.appName, updated.slots[target.slotIndex].appName)
        }
        XCTAssertEqual(updated.currentTarget?.appName, updated.slots[updated.currentTarget!.slotIndex].appName)
        XCTAssertEqual(updated.state, session.state)
        XCTAssertEqual(updated.seed, session.seed)
        XCTAssertEqual(updated.targets.map(\.slotIndex), session.targets.map(\.slotIndex))
    }

    func test_updatingDisplayNames_rejectsRawBundleIDPlaceholdersAndBlanksAndFallsBackToValidVariant() {
        let slots = [
            makeTarget(slot: 0, name: "Safari Old", bundleID: "com.apple.Safari"),
            makeTarget(slot: 1, name: "Notes Old", bundleID: "com.apple.Notes"),
            makeTarget(slot: 2, name: "Blank Slot", bundleID: "   "),
        ]
        let session = PracticeSession(mode: .speedDrill, slots: slots, seed: 7)

        // Exact key for Safari holds only a case-variant raw bundle ID placeholder -> falls back to valid case variant.
        // Notes only has blank / raw bundle ID entries -> stays unchanged.
        let updated = session.updatingDisplayNames([
            "com.apple.Safari": "  COM.APPLE.SAFARI  ",
            "com.apple.safari": "  Safari Real  ",
            "com.apple.Notes": "   ",
            "COM.APPLE.NOTES": "com.apple.notes",
            "   ": "Should Ignore Blank Key",
        ])

        XCTAssertEqual(updated.slots[0].appName, "Safari Real")
        XCTAssertEqual(updated.slots[1].appName, "Notes Old")
        XCTAssertEqual(updated.slots[2].appName, "Blank Slot")
    }

    func test_updatingDisplayNames_preservesInProgressCompletedAndUnavailableStatesAndUpdatesWeakestDirection() {
        // A. In-progress mid-run (round > 0, attempts recorded)
        let slots = [
            makeTarget(slot: 0, name: "com.apple.Safari", bundleID: "com.apple.Safari"),
            makeTarget(slot: 1, name: "com.apple.Notes", bundleID: "com.apple.Notes"),
            makeTarget(slot: 2, name: "com.apple.Mail", bundleID: "com.apple.Mail"),
            makeTarget(slot: 3, name: "com.apple.iCal", bundleID: "com.apple.iCal"),
        ]
        var inProgress = PracticeSession(mode: .speedDrill, slots: slots, seed: 11)
        let firstTarget = inProgress.currentTarget!
        inProgress.submit(slotIndex: firstTarget.slotIndex, elapsedMs: 250)
        XCTAssertEqual(inProgress.state, .inProgress(round: 1))

        let updatedInProgress = inProgress.updatingDisplayNames([
            "COM.APPLE.SAFARI": "Safari",
            "COM.APPLE.NOTES": "Notes",
            "COM.APPLE.MAIL": "Mail",
            "COM.APPLE.ICAL": "Calendar",
        ])
        XCTAssertEqual(updatedInProgress.state, .inProgress(round: 1))
        XCTAssertEqual(updatedInProgress.attempts, inProgress.attempts)
        XCTAssertEqual(updatedInProgress.currentStreak, inProgress.currentStreak)
        XCTAssertEqual(updatedInProgress.longestStreak, inProgress.longestStreak)
        XCTAssertEqual(
            updatedInProgress.currentTarget?.appName,
            updatedInProgress.slots[updatedInProgress.currentTarget!.slotIndex].appName
        )

        // B. Completed session: preserves summary & attempts, and weakestDirection.appName reflects the updated name
        var completed = PracticeSession(mode: .speedDrill, slots: slots, seed: 11)
        let weakSlotIndex = completed.targets[0].slotIndex
        while let target = completed.currentTarget {
            if target.slotIndex == weakSlotIndex {
                // Force misses + slow reactions on weakSlotIndex so it is guaranteed weakestDirection
                let wrongSlot = (target.slotIndex + 1) % completed.slotCount
                completed.submit(slotIndex: wrongSlot, elapsedMs: 900)
            } else {
                completed.submit(slotIndex: target.slotIndex, elapsedMs: 200)
            }
        }
        guard case .completed(let summaryBefore) = completed.state else {
            return XCTFail("Expected completed session")
        }
        let weakBefore = completed.weakestDirection
        XCTAssertEqual(weakBefore?.slotIndex, weakSlotIndex)
        let weakBundleID = completed.slots[weakSlotIndex].bundleID!
        XCTAssertEqual(weakBefore?.appName, weakBundleID)

        let updatedCompleted = completed.updatingDisplayNames([
            "  \(weakBundleID.uppercased())  ": "Localized Weak App",
        ])
        XCTAssertEqual(updatedCompleted.state, .completed(summaryBefore))
        XCTAssertEqual(updatedCompleted.attempts, completed.attempts)
        XCTAssertEqual(updatedCompleted.weakestDirection?.slotIndex, weakSlotIndex)
        XCTAssertEqual(updatedCompleted.weakestDirection?.appName, "Localized Weak App")

        // C. Unavailable session: preserves .unavailable reason while updating slot names
        let unavailableSlots = [
            makeTarget(slot: 0, name: "com.apple.Safari", bundleID: "com.apple.Safari"),
            makeTarget(slot: 1, name: "Empty", bundleID: nil),
        ]
        let unavailable = PracticeSession(mode: .speedDrill, slots: unavailableSlots, seed: 5)
        XCTAssertEqual(unavailable.state, .unavailable(.insufficientApps(required: 2, available: 1)))

        let updatedUnavailable = unavailable.updatingDisplayNames([
            "COM.APPLE.SAFARI": "Safari",
        ])
        XCTAssertEqual(updatedUnavailable.state, .unavailable(.insufficientApps(required: 2, available: 1)))
        XCTAssertEqual(updatedUnavailable.slots[0].appName, "Safari")
        XCTAssertTrue(updatedUnavailable.targets.isEmpty)
    }

    // MARK: - 3. PracticeSession.hydratingSlots

    func test_hydratingSlots_preservesRoundZeroTargetAcrossCaseAndWhitespaceVariants() {
        let initialSlots = [
            makeTarget(slot: 0, name: "Safari", bundleID: "  com.apple.Safari ", color: color(hue: 210)),
            makeTarget(slot: 1, name: "Notes", bundleID: "COM.APPLE.NOTES", color: color(hue: 55)),
            makeTarget(slot: 2, name: "Mail", bundleID: "com.apple.Mail", color: nil),
            makeTarget(slot: 3, name: "Calendar", bundleID: "com.apple.iCal", color: nil),
        ]
        let initial = PracticeSession(mode: .colorMemory, slots: initialSlots, seed: 100)
        guard let roundZeroBefore = initial.currentTarget else {
            return XCTFail("Expected active Round 0 target")
        }

        // Refresh slots with case/whitespace variants on bundleIDs and newly warmed colors for slots 2 & 3.
        let hydratedSlots = [
            makeTarget(slot: 0, name: "Safari Hydrated", bundleID: "COM.APPLE.SAFARI", color: color(hue: 215)),
            makeTarget(slot: 1, name: "Notes Hydrated", bundleID: "  com.apple.notes \n", color: color(hue: 60)),
            makeTarget(slot: 2, name: "Mail Hydrated", bundleID: "com.apple.Mail", color: color(hue: 140)),
            makeTarget(slot: 3, name: "Calendar Hydrated", bundleID: "com.apple.iCal", color: color(hue: 20)),
        ]
        let hydrated = initial.hydratingSlots(hydratedSlots, seed: 202)

        XCTAssertEqual(hydrated.state, .inProgress(round: 0))
        XCTAssertEqual(hydrated.currentTarget?.slotIndex, roundZeroBefore.slotIndex)
        XCTAssertEqual(hydrated.currentTarget?.appName, hydratedSlots[roundZeroBefore.slotIndex].appName)
        XCTAssertEqual(hydrated.currentTarget?.color, hydratedSlots[roundZeroBefore.slotIndex].color)
        XCTAssertEqual(hydrated.targets.count, PracticeMode.colorMemory.roundCount)
        XCTAssertNotEqual(hydrated.targets[1].slotIndex, roundZeroBefore.slotIndex)
    }

    func test_hydratingSlots_rebuildsWhenActualAppChangesOrBlankBundleIDConflicts() {
        let initialSlots = [
            makeTarget(slot: 0, name: "Safari", bundleID: "com.apple.Safari", color: color(hue: 210)),
            makeTarget(slot: 1, name: "Notes", bundleID: "com.apple.Notes", color: color(hue: 55)),
            makeTarget(slot: 2, name: "Mail", bundleID: "com.apple.Mail", color: color(hue: 140)),
            makeTarget(slot: 3, name: "Calendar", bundleID: "com.apple.iCal", color: color(hue: 20)),
        ]
        let initial = PracticeSession(mode: .speedDrill, slots: initialSlots, seed: 12)
        guard let roundZeroSlot = initial.currentTarget?.slotIndex else {
            return XCTFail("Expected active Round 0 target")
        }

        // Replace the app at roundZeroSlot with a completely different bundle ID.
        var swappedSlots = initialSlots
        swappedSlots[roundZeroSlot] = makeTarget(
            slot: roundZeroSlot,
            name: "Xcode",
            bundleID: "com.apple.dt.Xcode",
            color: color(hue: 230)
        )
        let rebuildSeed: UInt64 = 999
        let rebuilt = initial.hydratingSlots(swappedSlots, seed: rebuildSeed)
        let fresh = PracticeSession(mode: .speedDrill, slots: swappedSlots, seed: rebuildSeed)
        XCTAssertEqual(rebuilt, fresh)

        // Blank vs nil and blank vs blank must never falsely match.
        let blankInitialSlots = [
            makeTarget(slot: 0, name: "Blank", bundleID: "   ", color: color(hue: 10)),
            makeTarget(slot: 1, name: "Notes", bundleID: "com.apple.Notes", color: color(hue: 55)),
            makeTarget(slot: 2, name: "Mail", bundleID: "com.apple.Mail", color: color(hue: 140)),
            makeTarget(slot: 3, name: "Calendar", bundleID: "com.apple.iCal", color: color(hue: 20)),
        ]
        let blankGuided = PracticeSession(mode: .guided, slots: blankInitialSlots, seed: 1)
        XCTAssertEqual(blankGuided.currentTarget?.slotIndex, 0)
        let blankRefreshedSlots = [
            makeTarget(slot: 0, name: "Blank 2", bundleID: "\t\n", color: color(hue: 10)),
            makeTarget(slot: 1, name: "Notes", bundleID: "com.apple.Notes", color: color(hue: 55)),
            makeTarget(slot: 2, name: "Mail", bundleID: "com.apple.Mail", color: color(hue: 140)),
            makeTarget(slot: 3, name: "Calendar", bundleID: "com.apple.iCal", color: color(hue: 20)),
        ]
        let blankRebuilt = blankGuided.hydratingSlots(blankRefreshedSlots, seed: 77)
        let blankFresh = PracticeSession(mode: .guided, slots: blankRefreshedSlots, seed: 77)
        XCTAssertEqual(blankRebuilt, blankFresh)

        // Both nil (empty slot in guided mode) still matches cleanly and preserves Round 0.
        let nilInitialSlots = [
            makeTarget(slot: 0, name: "Empty 1", bundleID: nil),
            makeTarget(slot: 1, name: "Notes", bundleID: "com.apple.Notes"),
            makeTarget(slot: 2, name: "Mail", bundleID: "com.apple.Mail"),
            makeTarget(slot: 3, name: "Calendar", bundleID: "com.apple.iCal"),
        ]
        let nilGuided = PracticeSession(mode: .guided, slots: nilInitialSlots, seed: 1)
        var nilRefreshedSlots = nilInitialSlots
        nilRefreshedSlots[0].appName = "Empty 1 Refreshed"
        let nilHydrated = nilGuided.hydratingSlots(nilRefreshedSlots, seed: 2)
        XCTAssertEqual(nilHydrated.currentTarget?.slotIndex, 0)
        XCTAssertEqual(nilHydrated.currentTarget?.appName, "Empty 1 Refreshed")
    }

    // MARK: - 4. StudioSlotRunStatePolicy

    func test_studioSlotRunStatePolicy_normalizedRunningKeysAndIsRunning() {
        let keys = StudioSlotRunStatePolicy.normalizedRunningKeys([
            "  com.apple.Safari \n",
            "COM.APPLE.NOTES",
            "com.apple.safari",
            "",
            "   \t\n ",
        ])

        XCTAssertEqual(keys, ["com.apple.safari", "com.apple.notes"])

        XCTAssertTrue(StudioSlotRunStatePolicy.isRunning("com.apple.Safari", inNormalizedKeys: keys))
        XCTAssertTrue(StudioSlotRunStatePolicy.isRunning("  COM.APPLE.SAFARI\t", inNormalizedKeys: keys))
        XCTAssertTrue(StudioSlotRunStatePolicy.isRunning("com.apple.notes", inNormalizedKeys: keys))
        XCTAssertFalse(StudioSlotRunStatePolicy.isRunning("com.apple.Mail", inNormalizedKeys: keys))
        XCTAssertFalse(StudioSlotRunStatePolicy.isRunning("", inNormalizedKeys: keys))
        XCTAssertFalse(StudioSlotRunStatePolicy.isRunning("   \n", inNormalizedKeys: keys))
    }

    func test_studioSlotRunStatePolicy_applyRunningBundleIDs_handlesCaseWhitespaceBlanksAndPreservedStates() {
        typealias Entry = StudioSlotRunStatePolicy.SlotEntry

        let slots: [Entry] = [
            // Case-variant + whitespace-padded match -> .launchable transitions to .running
            Entry(bundleID: "  com.apple.Safari \n", runState: .launchable),
            // Case-variant match already .running -> stays .running
            Entry(bundleID: "COM.APPLE.NOTES", runState: .running),
            // Not in running set -> .running transitions to .launchable
            Entry(bundleID: "com.apple.Mail", runState: .running),
            // Blank-only bundleID -> skipped (even if runningIDs contains blank entries)
            Entry(bundleID: "   \t ", runState: .running),
            Entry(bundleID: "", runState: .launchable),
            // Nil bundleID -> skipped
            Entry(bundleID: nil, runState: .empty),
            // Non-toggleable states must be preserved regardless of runningIDs
            Entry(bundleID: "com.apple.Safari", runState: .launching),
            Entry(bundleID: "com.apple.Safari", runState: .failed),
            Entry(bundleID: "com.apple.Safari", runState: .empty),
        ]

        let updated = StudioSlotRunStatePolicy.applyRunningBundleIDs(
            ["  COM.APPLE.SAFARI  ", "com.apple.notes", "", "   "],
            to: slots
        )

        XCTAssertNotNil(updated)
        XCTAssertEqual(updated?.map(\.runState), [
            .running,    // transitioned
            .running,    // stayed running via case-insensitive match
            .launchable, // transitioned
            .running,    // blank-only skipped
            .launchable, // empty skipped
            .empty,      // nil skipped
            .launching,  // preserved
            .failed,     // preserved
            .empty,      // preserved
        ])
    }

    func test_studioSlotRunStatePolicy_applyRunningBundleIDs_returnsNilWhenUnchanged() {
        typealias Entry = StudioSlotRunStatePolicy.SlotEntry

        let slots: [Entry] = [
            Entry(bundleID: "  com.apple.Safari ", runState: .running),
            Entry(bundleID: "com.apple.Mail", runState: .launchable),
            Entry(bundleID: "   ", runState: .running),
            Entry(bundleID: nil, runState: .empty),
            Entry(bundleID: "com.apple.Notes", runState: .launching),
            Entry(bundleID: "com.apple.iCal", runState: .failed),
        ]

        // Running set matches current states via case/whitespace variants -> fast-path nil!
        let result = StudioSlotRunStatePolicy.applyRunningBundleIDs(
            ["\tCOM.APPLE.SAFARI\n", "  "],
            to: slots
        )
        XCTAssertNil(result)
    }
}
