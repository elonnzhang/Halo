import Foundation
import os
import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class Wave177GridCaseParityTests: XCTestCase {

    // MARK: - GridState.resolvedIdentityOverride & identityColor(for:)

    func test_gridStateResolvedIdentityOverride_exactFirstThenCanonicalCaseFallback() {
        let exactColor = IdentityColor(lightness: 0.62, chroma: 0.16, hue: 215)
        let upperCanonical = IdentityColor(lightness: 0.66, chroma: 0.14, hue: 40)
        let lowerCanonical = IdentityColor(lightness: 0.70, chroma: 0.15, hue: 150)
        let dirtyPadded = IdentityColor(lightness: 0.58, chroma: 0.13, hue: 300)

        let overrides: [String: IdentityColor] = [
            " com.apple.safari ": dirtyPadded,
            "com.apple.SAFARI": upperCanonical,
            "com.apple.safari": lowerCanonical,
            "com.apple.Safari": exactColor,
        ]

        XCTAssertNil(GridState.resolvedIdentityOverride(for: "", in: overrides))
        XCTAssertNil(GridState.resolvedIdentityOverride(for: "   \t\n ", in: overrides))

        // Exact trimmed key wins over case variants.
        XCTAssertEqual(
            GridState.resolvedIdentityOverride(for: "com.apple.Safari", in: overrides),
            exactColor
        )
        XCTAssertEqual(
            GridState.resolvedIdentityOverride(for: "  com.apple.Safari\n", in: overrides),
            exactColor
        )
        XCTAssertEqual(
            GridState.resolvedIdentityOverride(for: "com.apple.safari", in: overrides),
            lowerCanonical
        )

        // When exact key is missing, canonical-first lexicographic fallback is deterministic.
        let fallbackOnly: [String: IdentityColor] = [
            " com.apple.safari ": dirtyPadded,
            "com.apple.safari": lowerCanonical,
            "com.apple.SAFARI": upperCanonical,
        ]
        XCTAssertEqual(
            GridState.resolvedIdentityOverride(for: "com.apple.Safari", in: fallbackOnly),
            upperCanonical
        )

        // Whitespace-padded fallback resolves when no canonical key is present.
        XCTAssertEqual(
            GridState.resolvedIdentityOverride(
                for: "com.apple.Safari",
                in: [" com.apple.safari ": dirtyPadded]
            ),
            dirtyPadded
        )
    }

    func test_gridStateIdentityColor_returnsCaseVariantOverrideWithoutTriggeringExtraction() {
        let overrideColor = IdentityColor(lightness: 0.67, chroma: 0.17, hue: 280)
        let state = GridState()

        let extractorCalls = OSAllocatedUnfairLock(initialState: 0)
        state.identityColorExtractorOverride = { _ in
            extractorCalls.withLock { $0 += 1 }
            return (IdentityColor(lightness: 0.5, chroma: 0.1, hue: 90), false)
        }
        state.identityOverridesProvider = {
            [
                "com.apple.Safari": overrideColor,
                " com.apple.NOTES ": IdentityColor(lightness: 0.72, chroma: 0.14, hue: 65),
            ]
        }

        // Case-variant query hits override synchronously without queueing background extraction.
        XCTAssertEqual(state.identityColor(for: "com.apple.safari"), overrideColor)
        XCTAssertEqual(state.identityColor(for: " COM.APPLE.SAFARI "), overrideColor)
        XCTAssertEqual(
            state.identityColor(for: "com.apple.notes"),
            IdentityColor(lightness: 0.72, chroma: 0.14, hue: 65)
        )

        XCTAssertEqual(extractorCalls.withLock { $0 }, 0)
        XCTAssertEqual(state.inFlightIdentityColorCount, 0)
        XCTAssertEqual(state.activeIdentityColorTaskCount, 0)
        XCTAssertEqual(state.cachedIdentityColorCount, 0)
    }

    // MARK: - HoneycombLensView VoiceOver Pinned Parity

    func test_honeycombNormalizedPinnedBundleIDKeys_andVoiceOverValue_caseParityAndSlotSource() {
        let pinnedWord = NSLocalizedString("Pinned", comment: "Slot pin status for VoiceOver")
        let runningWord = NSLocalizedString("Running", comment: "App running status for VoiceOver")

        // In .usageAndPins, both visible and overflow pins are trimmed and lowercased.
        let usageKeys = HoneycombLensView.normalizedPinnedBundleIDKeys(
            slotSource: .usageAndPins,
            pinnedBundleIDs: ["  com.apple.Safari ", nil, "   ", "COM.APPLE.MAIL"],
            overflowPinnedBundleIDs: ["\tcom.apple.Notes\n", ""]
        )
        XCTAssertEqual(
            usageKeys,
            Set(["com.apple.safari", "com.apple.mail", "com.apple.notes"])
        )

        // Visible case-variant pin reports Pinned (and Running when running).
        let safariValue = HoneycombLensView.canvasAccessibilityValue(
            appName: "Safari",
            bundleID: "COM.APPLE.SAFARI",
            isRunning: false,
            activePinnedBundleIDKeys: usageKeys
        )
        XCTAssertEqual(safariValue, "Safari, \(pinnedWord)")

        // Overflow case-variant + whitespace-padded pin reports Running + Pinned.
        let notesValue = HoneycombLensView.canvasAccessibilityValue(
            appName: "Notes",
            bundleID: "  com.apple.NOTES  ",
            isRunning: true,
            activePinnedBundleIDKeys: usageKeys
        )
        XCTAssertEqual(notesValue, "Notes, \(runningWord), \(pinnedWord)")

        // Unpinned app and blank bundle IDs never report Pinned.
        let unpinnedValue = HoneycombLensView.canvasAccessibilityValue(
            appName: "Terminal",
            bundleID: "com.apple.Terminal",
            isRunning: false,
            activePinnedBundleIDKeys: usageKeys
        )
        XCTAssertEqual(unpinnedValue, "Terminal")

        let blankValue = HoneycombLensView.canvasAccessibilityValue(
            appName: "Unknown",
            bundleID: "   ",
            isRunning: false,
            activePinnedBundleIDKeys: usageKeys
        )
        XCTAssertEqual(blankValue, "Unknown")

        // In .runningDockApps, normalized keys are always empty and apps are NOT reported as Pinned.
        let dockKeys = HoneycombLensView.normalizedPinnedBundleIDKeys(
            slotSource: .runningDockApps,
            pinnedBundleIDs: ["com.apple.Safari"],
            overflowPinnedBundleIDs: ["com.apple.Notes"]
        )
        XCTAssertTrue(dockKeys.isEmpty)

        let dockSafariValue = HoneycombLensView.canvasAccessibilityValue(
            appName: "Safari",
            bundleID: "com.apple.Safari",
            isRunning: true,
            activePinnedBundleIDKeys: dockKeys
        )
        XCTAssertEqual(dockSafariValue, "Safari, \(runningWord)")
        XCTAssertFalse(dockSafariValue.contains(pinnedWord))
    }
}
