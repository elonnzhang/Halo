import HaloCore
import XCTest
@testable import HaloUI

@MainActor
final class Wave179LauncherAnchorAndArcCaseTests: XCTestCase {
    private func makeSlot(id: Int, bundleID: String?, name: String? = nil) -> HaloSlot {
        let color = IdentityColor(lightness: 0.6, chroma: 0.16, hue: 200)
        if let bundleID {
            return HaloSlot(
                id: id,
                app: AppRef(bundleID: bundleID, name: name ?? bundleID),
                identityColor: color,
                runState: .running,
                isPinned: true
            )
        }
        return HaloSlot.emptySlot(id: id, fallback: color)
    }

    private func makeArc(
        slot: Int,
        bundleID: String,
        appName: String,
        isAppRunning: Bool = true
    ) -> ActiveArc {
        ActiveArc(
            slotIndex: slot,
            bundleID: bundleID,
            appName: appName,
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: true,
            isAppRunning: isAppRunning
        )
    }

    private let sampleWindows = [
        AppWindowSummary(id: 10, title: "Window A", isMinimized: false),
        AppWindowSummary(id: 20, title: "Window B", isMinimized: true),
    ]

    // MARK: - LauncherActionArcAnchorPolicy.bundleIDsMatch

    func test_bundleIDsMatch_trimsComparesCaseInsensitivelyAndNeverMatchesEmptyOrBlank() {
        XCTAssertTrue(LauncherActionArcAnchorPolicy.bundleIDsMatch("com.apple.Safari", "com.apple.Safari"))
        XCTAssertTrue(LauncherActionArcAnchorPolicy.bundleIDsMatch("com.apple.Safari", "com.apple.safari"))
        XCTAssertTrue(LauncherActionArcAnchorPolicy.bundleIDsMatch("  com.apple.Safari \n", "\tCOM.APPLE.SAFARI "))

        XCTAssertFalse(LauncherActionArcAnchorPolicy.bundleIDsMatch("", ""))
        XCTAssertFalse(LauncherActionArcAnchorPolicy.bundleIDsMatch("  ", " "))
        XCTAssertFalse(LauncherActionArcAnchorPolicy.bundleIDsMatch("\n\t", "   "))
        XCTAssertFalse(LauncherActionArcAnchorPolicy.bundleIDsMatch(nil, nil))
        XCTAssertFalse(LauncherActionArcAnchorPolicy.bundleIDsMatch(nil, ""))
        XCTAssertFalse(LauncherActionArcAnchorPolicy.bundleIDsMatch("com.apple.Safari", nil))
        XCTAssertFalse(LauncherActionArcAnchorPolicy.bundleIDsMatch("com.apple.Safari", "  "))
        XCTAssertFalse(LauncherActionArcAnchorPolicy.bundleIDsMatch("com.apple.Safari", "com.apple.Notes"))
    }

    // MARK: - LauncherActionArcAnchorPolicy.resolveAnchorSlot

    func test_resolveAnchorSlot_deadzoneMatchesCaseInsensitiveAndPreservesEmptySlotIsolation() {
        let slots = [
            makeSlot(id: 0, bundleID: "  com.apple.Safari  ", name: "Safari"),
            makeSlot(id: 1, bundleID: nil),
            makeSlot(id: 2, bundleID: "   ", name: "Blank"),
            makeSlot(id: 3, bundleID: "com.apple.Terminal", name: "Terminal"),
        ]

        // Deadzone falls back case-insensitively to slot 0.
        let deadzoneResolved = LauncherActionArcAnchorPolicy.resolveAnchorSlot(
            hoveredSlotID: nil,
            slots: slots,
            slotCount: 6,
            summonOriginBundleID: " COM.APPLE.SAFARI\n"
        )
        XCTAssertEqual(deadzoneResolved?.id, 0)

        // Wave-161 empty-slot isolation: hovering empty `+` slot 1 must STILL return nil.
        let emptyHover = LauncherActionArcAnchorPolicy.resolveAnchorSlot(
            hoveredSlotID: 1,
            slots: slots,
            slotCount: 6,
            summonOriginBundleID: "com.apple.safari"
        )
        XCTAssertNil(emptyHover)

        // Blank origin in deadzone never matches a blank slot bundleID.
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: nil,
                slots: slots,
                slotCount: 6,
                summonOriginBundleID: "   "
            )
        )

        // Out-of-range slot ID is still rejected even when bundleID matches case-insensitively.
        XCTAssertNil(
            LauncherActionArcAnchorPolicy.resolveAnchorSlot(
                hoveredSlotID: nil,
                slots: [makeSlot(id: 4, bundleID: "com.apple.Safari")],
                slotCount: 4,
                summonOriginBundleID: "com.apple.safari"
            )
        )
    }

    // MARK: - LauncherScrollAnchorPolicy.resolveAnchor

    func test_scrollAnchorPolicy_matchesCaseInsensitiveAndTrimmedForOriginAndFallback() {
        let sparseSlots = [
            makeSlot(id: 5, bundleID: " com.apple.Safari "),
            makeSlot(id: 2, bundleID: "com.apple.Finder"),
            makeSlot(id: 1, bundleID: "   "),
        ]

        XCTAssertEqual(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.apple.safari",
                lastFrontmostBundleID: "com.apple.finder",
                slotCount: 6,
                slots: sparseSlots
            ),
            5
        )

        // Falls back to lastFrontmostBundleID case-insensitively when origin is blank.
        XCTAssertEqual(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "  \n ",
                lastFrontmostBundleID: " COM.APPLE.FINDER ",
                slotCount: 6,
                slots: sparseSlots
            ),
            2
        )

        // Non-empty origin not on wheel does not fall back to lastFrontmostBundleID.
        XCTAssertNil(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: "com.example.Other",
                lastFrontmostBundleID: "com.apple.finder",
                slotCount: 6,
                slots: sparseSlots
            )
        )

        // Blank origin and blank lastFrontmost never match a blank slot bundleID.
        XCTAssertNil(
            LauncherScrollAnchorPolicy.resolveAnchor(
                highlightEnabled: true,
                summonOriginBundleID: " ",
                lastFrontmostBundleID: "\t",
                slotCount: 6,
                slots: sparseSlots
            )
        )
    }

    // MARK: - HaloState Action Arc case-insensitive live updates & reconciliation

    func test_haloState_arcUpdates_acceptCaseVariantAndTrimmedBundleIDsAndRejectBlankOrOther() throws {
        let state = HaloState()
        state.slotCount = 6
        state.phase = .hovering(2)
        state.showArc(makeArc(slot: 2, bundleID: "com.apple.Safari", appName: "Safari", isAppRunning: false))
        let sessionID = try XCTUnwrap(state.activeArc?.sessionID)

        // Running-state update with different casing & whitespace succeeds and preserves sessionID.
        state.updateActiveArcRunningState(true, forBundleID: "  com.apple.safari \n")
        XCTAssertEqual(state.activeArc?.isAppRunning, true)
        XCTAssertEqual(state.activeArc?.sessionID, sessionID)

        // Fullscreen and windows updates with different casing succeed.
        state.updateActiveArcFullscreen(true, forBundleID: "COM.APPLE.SAFARI", slotIndex: 2, sessionID: sessionID)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.sessionID, sessionID)

        state.updateActiveArcWindows(sampleWindows, forBundleID: " com.apple.safari ", slotIndex: 2, sessionID: sessionID)
        XCTAssertEqual(state.activeArc?.windows, sampleWindows)
        XCTAssertEqual(state.activeArc?.sessionID, sessionID)

        // Blank or unrelated bundleIDs are ignored.
        state.updateActiveArcFullscreen(false, forBundleID: "   ", slotIndex: 2, sessionID: sessionID)
        state.updateActiveArcFullscreen(false, forBundleID: "com.apple.Notes", slotIndex: 2, sessionID: sessionID)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)

        // Quit update with uppercase casing clears windows/fullscreen and marks not running.
        state.updateActiveArcRunningState(false, forBundleID: "COM.APPLE.SAFARI")
        XCTAssertEqual(state.activeArc?.isAppRunning, false)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])
        XCTAssertEqual(state.activeArc?.sessionID, sessionID)
    }

    func test_reconcileAfterSlotUpdate_keepsArcOpenInPlaceWhenBundleIDCasingNormalizes() throws {
        let state = HaloState()
        var selected: [(Int, String)] = []
        state.onSelectArcWindow = { selected.append(($0, $1)) }
        state.slotCount = 4
        state.slots = [
            makeSlot(id: 0, bundleID: "com.apple.finder", name: "Finder"),
            makeSlot(id: 1, bundleID: "com.apple.safari", name: "com.apple.safari"),
        ]
        state.phase = .hovering(1)
        state.showArc(makeArc(slot: 1, bundleID: "com.apple.safari", appName: "com.apple.safari"))
        let sessionID = try XCTUnwrap(state.activeArc?.sessionID)
        state.updateActiveArcFullscreen(true, forBundleID: "com.apple.safari", slotIndex: 1, sessionID: sessionID)
        state.updateActiveArcWindows(sampleWindows, forBundleID: "com.apple.safari", slotIndex: 1, sessionID: sessionID)
        state.arcHoverChip = 1

        // Live refresh normalizes slot 1's bundleID casing AND warms up its localized display name.
        state.slots = [
            makeSlot(id: 0, bundleID: "com.apple.finder", name: "Finder"),
            makeSlot(id: 1, bundleID: " com.apple.Safari ", name: "Safari"),
        ]
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertEqual(state.activeArc?.slotIndex, 1)
        XCTAssertEqual(state.activeArc?.bundleID, "com.apple.Safari")
        XCTAssertEqual(state.activeArc?.appName, "Safari")
        XCTAssertEqual(state.activeArc?.sessionID, sessionID)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, sampleWindows)
        XCTAssertEqual(state.arcHoverChip, 1, "in-place normalization must preserve chip hover")
        XCTAssertEqual(state.phase, .hovering(1))
        state.activeArc?.onSelectWindow?(20, "com.apple.Safari")
        XCTAssertEqual(selected.map(\.0), [20])

        // If a subsequent refresh only carries a raw bundleID placeholder name, existing valid appName is preserved.
        state.slots = [
            makeSlot(id: 0, bundleID: "com.apple.finder", name: "Finder"),
            makeSlot(id: 1, bundleID: "COM.APPLE.SAFARI", name: "com.apple.safari"),
        ]
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.activeArc?.bundleID, "COM.APPLE.SAFARI")
        XCTAssertEqual(state.activeArc?.appName, "Safari")
        XCTAssertEqual(state.activeArc?.sessionID, sessionID)

        // Late AX callback carrying the original opening lowercase bundleID still applies.
        state.updateActiveArcFullscreen(false, forBundleID: "com.apple.safari", slotIndex: 1, sessionID: sessionID)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
    }

    func test_reconcileAfterSlotUpdate_relocatesArcWhenSlotMovesAndBundleIDCasingNormalizes() throws {
        let state = HaloState()
        var selected: [(Int, String)] = []
        state.onSelectArcWindow = { selected.append(($0, $1)) }
        state.slotCount = 5
        state.slots = [
            makeSlot(id: 0, bundleID: "com.apple.finder", name: "Finder"),
            makeSlot(id: 1, bundleID: "com.apple.safari", name: "com.apple.safari"),
            makeSlot(id: 2, bundleID: "com.apple.Notes", name: "Notes"),
        ]
        state.phase = .previewing(1)
        state.showArc(makeArc(slot: 1, bundleID: "com.apple.safari", appName: "com.apple.safari"))
        let sessionID = try XCTUnwrap(state.activeArc?.sessionID)
        state.updateActiveArcFullscreen(true, forBundleID: "com.apple.safari", slotIndex: 1, sessionID: sessionID)
        state.updateActiveArcWindows(sampleWindows, forBundleID: "com.apple.safari", slotIndex: 1, sessionID: sessionID)
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)

        // Safari shifts from slot 1 -> slot 3 and normalizes casing + localized display name.
        state.slots = [
            makeSlot(id: 0, bundleID: "com.apple.finder", name: "Finder"),
            makeSlot(id: 2, bundleID: "com.apple.Notes", name: "Notes"),
            makeSlot(id: 3, bundleID: "com.apple.Safari", name: "Safari"),
        ]
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertEqual(state.activeArc?.slotIndex, 3)
        XCTAssertEqual(state.activeArc?.bundleID, "com.apple.Safari")
        XCTAssertEqual(state.activeArc?.appName, "Safari")
        XCTAssertEqual(state.activeArc?.sessionID, sessionID)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, sampleWindows)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertEqual(state.phase, .previewing(3))
        state.activeArc?.onSelectWindow?(10, "com.apple.Safari")
        XCTAssertEqual(selected.map(\.0), [10])

        // Delayed AX update referencing original opening slot (1) and old casing still applies.
        state.updateActiveArcFullscreen(false, forBundleID: "com.apple.safari", slotIndex: 1)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
    }

    func test_reconcileAfterSlotUpdate_neverMatchesBlankArcBundleIDAgainstBlankSlot() {
        let state = HaloState()
        state.slotCount = 4
        state.slots = [
            makeSlot(id: 0, bundleID: "   ", name: "Blank"),
            makeSlot(id: 1, bundleID: "", name: "Empty"),
        ]
        state.phase = .hovering(0)
        state.showArc(makeArc(slot: 0, bundleID: "   ", appName: "Blank"))
        XCTAssertNotNil(state.activeArc)

        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertNil(state.activeArc)
    }
}
