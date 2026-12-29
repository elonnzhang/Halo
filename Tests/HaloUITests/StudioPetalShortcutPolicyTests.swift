import XCTest
import HaloCore
@testable import HaloUI

final class StudioPetalShortcutPolicyTests: XCTestCase {
    func test_canHandlePetalCycleShortcut_exhaustive256CaseTruthTable() {
        var totalCases = 0
        var allowedCases = 0

        for isWindowKey in [false, true] {
            for hasAttachedSheet in [false, true] {
                for hasInteractiveChild in [false, true] {
                    for isTextEditing in [false, true] {
                        for isImmersive in [false, true] {
                            for canEditDraft in [false, true] {
                                for isPetalTab in [false, true] {
                                    for hasMultipleApps in [false, true] {
                                        totalCases += 1
                                        let expected = isWindowKey
                                            && !hasAttachedSheet
                                            && !hasInteractiveChild
                                            && !isTextEditing
                                            && !isImmersive
                                            && canEditDraft
                                            && isPetalTab
                                            && hasMultipleApps
                                        let actual = StudioWindowLifecyclePolicy.canHandlePetalCycleShortcut(
                                            isWindowKey: isWindowKey,
                                            hasAttachedSheet: hasAttachedSheet,
                                            hasInteractiveChild: hasInteractiveChild,
                                            isTextEditing: isTextEditing,
                                            isImmersive: isImmersive,
                                            canEditDraft: canEditDraft,
                                            isPetalTab: isPetalTab,
                                            hasMultipleApps: hasMultipleApps
                                        )
                                        if actual {
                                            allowedCases += 1
                                        }
                                        XCTAssertEqual(
                                            actual,
                                            expected,
                                            """
                                            Mismatch for isWindowKey=\(isWindowKey) \
                                            hasAttachedSheet=\(hasAttachedSheet) \
                                            hasInteractiveChild=\(hasInteractiveChild) \
                                            isTextEditing=\(isTextEditing) \
                                            isImmersive=\(isImmersive) \
                                            canEditDraft=\(canEditDraft) \
                                            isPetalTab=\(isPetalTab) \
                                            hasMultipleApps=\(hasMultipleApps)
                                            """
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        XCTAssertEqual(totalCases, 256)
        XCTAssertEqual(allowedCases, 1)
    }

    func test_profileCycleDeltaCombinedWithPolicy_handlesInternationalLayoutsAndGuards() {
        struct KeySample {
            let label: String
            let characters: String?
            let charactersIgnoringModifiers: String?
            let keyCode: Int
            let expectedDelta: Int?
        }

        let samples: [KeySample] = [
            // US ANSI
            KeySample(label: "US ANSI [", characters: "[", charactersIgnoringModifiers: "[", keyCode: 33, expectedDelta: -1),
            KeySample(label: "US ANSI ]", characters: "]", charactersIgnoringModifiers: "]", keyCode: 30, expectedDelta: 1),
            // German QWERTZ (ü / + on physical ANSI [ / ])
            KeySample(label: "German QWERTZ ü", characters: "ü", charactersIgnoringModifiers: "ü", keyCode: 33, expectedDelta: -1),
            KeySample(label: "German QWERTZ +", characters: "+", charactersIgnoringModifiers: "+", keyCode: 30, expectedDelta: 1),
            // French AZERTY (^ / $ on physical ANSI [ / ])
            KeySample(label: "French AZERTY ^", characters: "^", charactersIgnoringModifiers: "^", keyCode: 33, expectedDelta: -1),
            KeySample(label: "French AZERTY $", characters: "$", charactersIgnoringModifiers: "$", keyCode: 30, expectedDelta: 1),
            // Russian Cyrillic (х / ъ on physical ANSI [ / ])
            KeySample(label: "Russian Cyrillic х", characters: "х", charactersIgnoringModifiers: "х", keyCode: 33, expectedDelta: -1),
            KeySample(label: "Russian Cyrillic ъ", characters: "ъ", charactersIgnoringModifiers: "ъ", keyCode: 30, expectedDelta: 1),
            // Non-matching keys and conflicting ASCII shortcuts
            KeySample(label: "Non-matching letter a", characters: "a", charactersIgnoringModifiers: "a", keyCode: 0, expectedDelta: nil),
            KeySample(label: "Non-matching letter z", characters: "z", charactersIgnoringModifiers: "z", keyCode: 6, expectedDelta: nil),
            KeySample(label: "Standard Dvorak / on keyCode 33", characters: "/", charactersIgnoringModifiers: "/", keyCode: 33, expectedDelta: nil),
            KeySample(label: "Standard Dvorak = on keyCode 30", characters: "=", charactersIgnoringModifiers: "=", keyCode: 30, expectedDelta: nil),
            KeySample(label: "Empty non-bracket keyCode 40", characters: nil, charactersIgnoringModifiers: nil, keyCode: 40, expectedDelta: nil),
        ]

        func resolveCycleDelta(
            sample: KeySample,
            isWindowKey: Bool = true,
            hasAttachedSheet: Bool = false,
            hasInteractiveChild: Bool = false,
            isTextEditing: Bool = false,
            isImmersive: Bool = false,
            canEditDraft: Bool = true,
            isPetalTab: Bool = true,
            hasMultipleApps: Bool = true
        ) -> Int? {
            guard let delta = KeyboardLayoutResolver.profileCycleDelta(
                characters: sample.characters,
                charactersIgnoringModifiers: sample.charactersIgnoringModifiers,
                keyCode: sample.keyCode
            ) else {
                return nil
            }
            guard StudioWindowLifecyclePolicy.canHandlePetalCycleShortcut(
                isWindowKey: isWindowKey,
                hasAttachedSheet: hasAttachedSheet,
                hasInteractiveChild: hasInteractiveChild,
                isTextEditing: isTextEditing,
                isImmersive: isImmersive,
                canEditDraft: canEditDraft,
                isPetalTab: isPetalTab,
                hasMultipleApps: hasMultipleApps
            ) else {
                return nil
            }
            return delta
        }

        for sample in samples {
            XCTAssertEqual(
                resolveCycleDelta(sample: sample),
                sample.expectedDelta,
                "Unexpected delta for \(sample.label) when Studio petal cycling is eligible"
            )
            // When any guard fails, even matching keys must be blocked.
            XCTAssertNil(resolveCycleDelta(sample: sample, isWindowKey: false), "\(sample.label) blocked when not key")
            XCTAssertNil(resolveCycleDelta(sample: sample, hasAttachedSheet: true), "\(sample.label) blocked behind sheet")
            XCTAssertNil(resolveCycleDelta(sample: sample, hasInteractiveChild: true), "\(sample.label) blocked behind child window")
            XCTAssertNil(resolveCycleDelta(sample: sample, isTextEditing: true), "\(sample.label) blocked during text edit")
            XCTAssertNil(resolveCycleDelta(sample: sample, isImmersive: true), "\(sample.label) blocked in immersive preview")
            XCTAssertNil(resolveCycleDelta(sample: sample, canEditDraft: false), "\(sample.label) blocked when draft not editable")
            XCTAssertNil(resolveCycleDelta(sample: sample, isPetalTab: false), "\(sample.label) blocked outside Petal tab")
            XCTAssertNil(resolveCycleDelta(sample: sample, hasMultipleApps: false), "\(sample.label) blocked with <= 1 app")
        }
    }
}
