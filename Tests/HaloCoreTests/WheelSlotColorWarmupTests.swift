import XCTest
@testable import HaloCore

final class WheelSlotColorWarmupTests: XCTestCase {
    private func color(hue: Double, chroma: Double = 0.16, lightness: Double = 0.66) -> IdentityColor {
        IdentityColor(lightness: lightness, chroma: chroma, hue: hue)
    }

    private func resolvedSlot(
        index: Int,
        bundleID: String?,
        color: IdentityColor = IdentityConflictResolver.neutral,
        isPinned: Bool = false,
        hasCandidateColor: Bool = false
    ) -> WheelResolvedSlot {
        WheelResolvedSlot(
            index: index,
            app: bundleID.map { AppRef(bundleID: $0, name: $0) },
            isPinned: isPinned,
            identityColor: color,
            hasCandidateColor: hasCandidateColor
        )
    }

    func test_missingColorBundleIDs_skipsOverridesCachedEmptyAndDeduplicatesInSlotOrder() {
        let overrideColor = color(hue: 120)
        let snapshot = WheelSlotSnapshot(
            configuredSlotCount: 8,
            slots: [
                resolvedSlot(index: 0, bundleID: nil),                       // empty slot -> skip
                resolvedSlot(index: 1, bundleID: "   "),                     // blank bundleID -> skip
                resolvedSlot(index: 2, bundleID: "com.example.overridden"),  // manual override -> skip
                resolvedSlot(index: 3, bundleID: "com.example.cached"),      // already cached -> skip
                resolvedSlot(index: 4, bundleID: "com.example.coldA"),       // include #1
                resolvedSlot(index: 5, bundleID: "com.example.coldB"),       // include #2
                resolvedSlot(index: 6, bundleID: "com.example.coldA"),       // duplicate -> skip
                resolvedSlot(index: 7, bundleID: " com.example.coldC \n"),   // trimmed -> include #3
            ]
        )

        let cached: Set<String> = ["com.example.cached"]
        let overrides: [String: IdentityColor] = [
            "com.example.overridden": overrideColor,
        ]

        let missing = WheelSlotColorWarmupPolicy.missingColorBundleIDs(
            in: snapshot,
            identityOverrides: overrides,
            isCached: { cached.contains($0) }
        )

        XCTAssertEqual(
            missing,
            ["com.example.coldA", "com.example.coldB", "com.example.coldC"]
        )
    }

    func test_resolvedColorUpdates_onlyReturnsChangedMatchingBundleSlotsAndPreservesMismatched() {
        let neutral = IdentityConflictResolver.neutral
        let blue = color(hue: 220)
        let green = color(hue: 145)
        let red = color(hue: 25)
        let purple = color(hue: 290)

        let currentSlots: [WheelSlotColorWarmupPolicy.SlotColorState] = [
            // Slot 0: neutral -> blue (matching bundleID, changed) -> MUST UPDATE
            .init(slotID: 0, bundleID: "com.example.safari", identityColor: neutral),
            // Slot 1: green -> green (matching bundleID, unchanged) -> MUST SKIP
            .init(slotID: 1, bundleID: "com.example.notes", identityColor: green),
            // Slot 2: bundleID changed in refreshed snapshot -> MUST SKIP
            .init(slotID: 2, bundleID: "com.example.mail", identityColor: neutral),
            // Slot 3: empty slot in current -> MUST SKIP
            .init(slotID: 3, bundleID: nil, identityColor: neutral),
            // Slot 4: occupied in current, now empty in refreshed -> MUST SKIP
            .init(slotID: 4, bundleID: "com.example.finder", identityColor: neutral),
            // Slot 5: hue-shifted conflict update (red -> purple, matching bundleID) -> MUST UPDATE
            .init(slotID: 5, bundleID: "com.example.music", identityColor: red),
            // Slot 6: missing from refreshed snapshot -> MUST SKIP
            .init(slotID: 6, bundleID: "com.example.calendar", identityColor: neutral),
        ]

        let refreshedSnapshot = WheelSlotSnapshot(
            configuredSlotCount: 8,
            slots: [
                resolvedSlot(index: 0, bundleID: "com.example.safari", color: blue, hasCandidateColor: true),
                resolvedSlot(index: 1, bundleID: "com.example.notes", color: green, hasCandidateColor: true),
                resolvedSlot(index: 2, bundleID: "com.example.different", color: red, hasCandidateColor: true),
                resolvedSlot(index: 3, bundleID: "com.example.newapp", color: blue, hasCandidateColor: true),
                resolvedSlot(index: 4, bundleID: nil, color: neutral, hasCandidateColor: false),
                resolvedSlot(index: 5, bundleID: "com.example.music", color: purple, hasCandidateColor: true),
            ]
        )

        let updates = WheelSlotColorWarmupPolicy.resolvedColorUpdates(
            currentSlots: currentSlots,
            refreshedSnapshot: refreshedSnapshot
        )

        XCTAssertEqual(updates.count, 2)
        XCTAssertEqual(updates[0], blue)
        XCTAssertEqual(updates[5], purple)
        XCTAssertNil(updates[1])
        XCTAssertNil(updates[2])
        XCTAssertNil(updates[3])
        XCTAssertNil(updates[4])
        XCTAssertNil(updates[6])
    }
}
