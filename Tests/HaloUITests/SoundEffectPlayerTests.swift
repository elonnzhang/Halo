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
}
