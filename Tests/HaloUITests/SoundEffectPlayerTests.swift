import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class SoundEffectPlayerTests: XCTestCase {
    private final class StubSound: NSObject {
        let name: String
        init(name: String) { self.name = name }
    }

    func test_disabledPreference_suppressesLookupAndPlaybackForAllEffects() {
        var loadedNames: [String] = []
        var playedNames: [String] = []

        let player = SoundEffectPlayer(
            isEnabled: { false },
            loadSound: { name in
                loadedNames.append(name)
                return StubSound(name: name)
            },
            playSound: { raw in
                if let stub = raw as? StubSound {
                    playedNames.append(stub.name)
                }
            }
        )

        for effect in HaloSoundEffect.allCases {
            player.play(effect)
        }

        XCTAssertTrue(loadedNames.isEmpty)
        XCTAssertTrue(playedNames.isEmpty)
    }

    func test_enabledPreference_cachesOncePerEffectAndReplaysSilently() {
        var loadedNames: [String] = []
        var playedNames: [String] = []

        let player = SoundEffectPlayer(
            isEnabled: { true },
            loadSound: { name in
                loadedNames.append(name)
                return StubSound(name: name)
            },
            playSound: { raw in
                if let stub = raw as? StubSound {
                    playedNames.append(stub.name)
                }
            }
        )

        for _ in 0..<3 {
            for effect in HaloSoundEffect.allCases {
                player.play(effect)
            }
        }

        let expectedUnique = HaloSoundEffect.allCases.map(\.systemSoundName)
        XCTAssertEqual(loadedNames, expectedUnique, "Each effect should only be loaded once and cached")
        XCTAssertEqual(playedNames.count, HaloSoundEffect.allCases.count * 3)
        XCTAssertEqual(Array(playedNames.prefix(expectedUnique.count)), expectedUnique)
    }

    func test_livePreferenceToggleAndMissingSound_behaveCleanly() {
        var enabled = false
        var loadCalls = 0
        var playCalls = 0

        let player = SoundEffectPlayer(
            isEnabled: { enabled },
            loadSound: { name in
                loadCalls += 1
                return name == HaloSoundEffect.commit.systemSoundName ? nil : StubSound(name: name)
            },
            playSound: { _ in playCalls += 1 }
        )

        player.play(.summon)
        XCTAssertEqual(loadCalls, 0)
        XCTAssertEqual(playCalls, 0)

        enabled = true
        player.play(.summon)
        player.play(.summon)
        XCTAssertEqual(loadCalls, 1)
        XCTAssertEqual(playCalls, 2)

        // Missing sound returns cleanly without crashing or incrementing playCalls.
        player.play(.commit)
        XCTAssertEqual(loadCalls, 2)
        XCTAssertEqual(playCalls, 2)

        enabled = false
        player.play(.summon)
        XCTAssertEqual(playCalls, 2)
    }

    func test_missingSound_negativeCacheProbesLoadSoundOnlyOnce() {
        var loadCalls = 0
        var playCalls = 0

        let player = SoundEffectPlayer(
            isEnabled: { true },
            loadSound: { _ in
                loadCalls += 1
                return nil
            },
            playSound: { _ in playCalls += 1 },
            slideMinInterval: 0.030,
            clock: { 10.0 }
        )

        for _ in 0..<5 {
            player.play(.slide)
        }

        XCTAssertEqual(loadCalls, 1, "Missing sound should be negatively cached after first failed lookup")
        XCTAssertEqual(playCalls, 0)
    }

    func test_slideThrottle_dropsWithinInterval_allowsAfterInterval_andRecoversOnClockRollback() {
        var now: TimeInterval = 0.0
        var playCalls = 0

        let player = SoundEffectPlayer(
            isEnabled: { true },
            loadSound: { name in StubSound(name: name) },
            playSound: { _ in playCalls += 1 },
            slideMinInterval: 0.030,
            clock: { now }
        )

        // First tick always plays.
        player.play(.slide)
        XCTAssertEqual(playCalls, 1)

        // Within 30ms window -> throttled.
        now = 0.010
        player.play(.slide)
        now = 0.029
        player.play(.slide)
        XCTAssertEqual(playCalls, 1)

        // At exactly 30ms (exact binary multiple 0.030 - 0.0 == 0.030) -> allowed.
        now = 0.030
        player.play(.slide)
        XCTAssertEqual(playCalls, 2)

        // Within next 30ms window -> throttled.
        now = 0.045
        player.play(.slide)
        XCTAssertEqual(playCalls, 2)

        // After interval at higher uptime -> allowed.
        now = 10.000
        player.play(.slide)
        XCTAssertEqual(playCalls, 3)

        // Clock rollback (now < last) -> allowed and resets baseline.
        now = 5.000
        player.play(.slide)
        XCTAssertEqual(playCalls, 4)

        // New baseline at 5.000 throttles 5.015 and allows 5.035.
        now = 5.015
        player.play(.slide)
        XCTAssertEqual(playCalls, 4)

        now = 5.035
        player.play(.slide)
        XCTAssertEqual(playCalls, 5)

        // Non-finite timestamps are rejected without altering baseline.
        now = .nan
        player.play(.slide)
        now = .infinity
        player.play(.slide)
        XCTAssertEqual(playCalls, 5)

        now = 5.070
        player.play(.slide)
        XCTAssertEqual(playCalls, 6)
    }

    func test_summonAndCommit_areNeverThrottled() {
        var playedNames: [String] = []

        let player = SoundEffectPlayer(
            isEnabled: { true },
            loadSound: { name in StubSound(name: name) },
            playSound: { raw in
                if let stub = raw as? StubSound {
                    playedNames.append(stub.name)
                }
            },
            slideMinInterval: 0.030,
            clock: { 10.0 }
        )

        player.play(.slide)
        player.play(.summon)
        player.play(.summon)
        player.play(.commit)
        player.play(.commit)
        // Immediate second `.slide` at same timestamp is throttled.
        player.play(.slide)

        XCTAssertEqual(playedNames, [
            HaloSoundEffect.slide.systemSoundName,
            HaloSoundEffect.summon.systemSoundName,
            HaloSoundEffect.summon.systemSoundName,
            HaloSoundEffect.commit.systemSoundName,
            HaloSoundEffect.commit.systemSoundName,
        ])
    }

    func test_disabledPreference_doesNotPoisonSlideThrottleOrMissingCache() {
        var enabled = false
        var now: TimeInterval = 10.0
        var shouldLoad = false
        var loadCalls = 0
        var playCalls = 0

        let player = SoundEffectPlayer(
            isEnabled: { enabled },
            loadSound: { name in
                loadCalls += 1
                return shouldLoad ? StubSound(name: name) : nil
            },
            playSound: { _ in playCalls += 1 },
            slideMinInterval: 0.030,
            clock: { now }
        )

        // Disabled call while sound would be nil must not populate `missing` or call `loadSound`.
        player.play(.slide)
        XCTAssertEqual(loadCalls, 0)
        XCTAssertEqual(playCalls, 0)

        // Enable with sound available -> loads and plays cleanly.
        enabled = true
        shouldLoad = true
        player.play(.slide)
        XCTAssertEqual(loadCalls, 1)
        XCTAssertEqual(playCalls, 1)

        // Disabled call at t = 10.050 must not advance `lastSlideTime`.
        enabled = false
        now = 10.050
        player.play(.slide)
        XCTAssertEqual(playCalls, 1)

        // Re-enabled at t = 10.055 (>= 30ms from 10.000) -> plays immediately.
        enabled = true
        now = 10.055
        player.play(.slide)
        XCTAssertEqual(playCalls, 2)
    }
}
