import XCTest
@testable import HaloCore

final class SoundEffectsTests: XCTestCase {
    func test_allCases_containsExactOrderedEffects() {
        XCTAssertEqual(HaloSoundEffect.allCases, [.summon, .commit, .slide])
        XCTAssertEqual(HaloSoundEffect.allCases.count, 3)
    }

    func test_systemSoundName_mapsEveryCaseToExpectedBuiltInSound() {
        XCTAssertEqual(HaloSoundEffect.summon.systemSoundName, "Glass")
        XCTAssertEqual(HaloSoundEffect.commit.systemSoundName, "Pop")
        XCTAssertEqual(HaloSoundEffect.slide.systemSoundName, "Tink")
    }

    func test_systemSoundNames_areNonEmptyTrimmedAndUnique() {
        let names = HaloSoundEffect.allCases.map(\.systemSoundName)
        for effect in HaloSoundEffect.allCases {
            let name = effect.systemSoundName
            XCTAssertFalse(name.isEmpty, "systemSoundName must not be empty for \(effect)")
            XCTAssertEqual(
                name.trimmingCharacters(in: .whitespacesAndNewlines),
                name,
                "systemSoundName must not have leading/trailing whitespace for \(effect)"
            )
        }
        XCTAssertEqual(Set(names).count, HaloSoundEffect.allCases.count, "each UX moment should use a distinct system sound")
    }

    func test_rawValue_roundTripsAndRejectsUnknownStrings() {
        XCTAssertEqual(HaloSoundEffect.summon.rawValue, "summon")
        XCTAssertEqual(HaloSoundEffect.commit.rawValue, "commit")
        XCTAssertEqual(HaloSoundEffect.slide.rawValue, "slide")

        for effect in HaloSoundEffect.allCases {
            XCTAssertEqual(HaloSoundEffect(rawValue: effect.rawValue), effect)
        }

        for invalid in ["", "Glass", "Pop", "Tink", "Summon", "unknown"] {
            XCTAssertNil(HaloSoundEffect(rawValue: invalid), "unexpected rawValue match for '\(invalid)'")
        }
    }

    func test_equatableAndHashable_behaveConsistentlyAcrossCases() {
        let all = HaloSoundEffect.allCases
        let set = Set(all)
        XCTAssertEqual(set.count, all.count)

        var labels: [HaloSoundEffect: String] = [:]
        for effect in all {
            labels[effect] = effect.systemSoundName
        }
        XCTAssertEqual(labels[.summon], "Glass")
        XCTAssertEqual(labels[.commit], "Pop")
        XCTAssertEqual(labels[.slide], "Tink")

        XCTAssertEqual(HaloSoundEffect.summon, .summon)
        XCTAssertNotEqual(HaloSoundEffect.summon, .commit)
        XCTAssertNotEqual(HaloSoundEffect.commit, .slide)
        XCTAssertNotEqual(HaloSoundEffect.summon, .slide)
    }

    func test_sendable_transfersAcrossDetachedTasks() async {
        let effects = HaloSoundEffect.allCases
        let mapped: [String] = await Task.detached {
            effects.map(\.systemSoundName)
        }.value
        XCTAssertEqual(mapped, ["Glass", "Pop", "Tink"])
    }
}
