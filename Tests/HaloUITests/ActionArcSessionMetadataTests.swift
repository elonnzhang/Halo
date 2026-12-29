import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class ActionArcSessionMetadataTests: XCTestCase {
    private let bundleID = "com.test.sessionarc"

    private func makeArc(slot: Int, isAppRunning: Bool = true) -> ActiveArc {
        ActiveArc(
            slotIndex: slot,
            bundleID: bundleID,
            appName: "SessionArc",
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

    private func makeSlots(_ bundleIDs: [String?]) -> [HaloSlot] {
        let color = IdentityColor(lightness: 0.6, chroma: 0.18, hue: 210)
        return bundleIDs.enumerated().map { idx, bid in
            if let bid {
                return HaloSlot(
                    id: idx,
                    app: AppRef(bundleID: bid, name: bid),
                    identityColor: color,
                    runState: .running
                )
            }
            return HaloSlot.emptySlot(id: idx, fallback: color)
        }
    }

    private func makeWindows() -> [AppWindowSummary] {
        [
            AppWindowSummary(id: 11, title: "Main", isMinimized: false),
            AppWindowSummary(id: 22, title: "Inspector", isMinimized: true),
        ]
    }

    func test_resolveInitialRunningState_reliesOnlyOnLivePID() {
        XCTAssertFalse(ActiveArc.resolveInitialRunningState(liveProcessIdentifier: nil))
        XCTAssertTrue(ActiveArc.resolveInitialRunningState(liveProcessIdentifier: 4242))
        XCTAssertTrue(ActiveArc.resolveInitialRunningState(liveProcessIdentifier: 1))
    }

    func test_updateActiveArcMetadata_withMatchingSessionID_survivesMultiStepRelocation() throws {
        let state = HaloState()
        state.slotCount = 5
        state.slots = makeSlots([bundleID, "com.a", "com.b", "com.c", "com.d"])
        state.phase = .hovering(0)

        // Open arc at slot 0, then relocate 0 -> 2 (intermediate slot) -> 3 (final slot).
        state.showArc(makeArc(slot: 0))
        let sessionID = try XCTUnwrap(state.activeArc?.sessionID)

        // Step 1: 0 -> 2 (e.g., fetch started while anchored at intermediate slot 2).
        state.slots = makeSlots(["com.a", "com.b", bundleID, "com.c", "com.d"])
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.activeArc?.slotIndex, 2)
        XCTAssertEqual(state.activeArc?.sessionID, sessionID)

        // Step 2: 2 -> 3 before async fullscreen/window fetches complete.
        state.slots = makeSlots(["com.a", "com.b", "com.c", bundleID, "com.d"])
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.activeArc?.slotIndex, 3)
        XCTAssertEqual(state.activeArc?.sessionID, sessionID)

        // Without sessionID, slotIndex=2 matches neither origin (0) nor current (3) and would drop.
        let windows = makeWindows()
        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 2)
        state.updateActiveArcWindows(windows, forBundleID: bundleID, slotIndex: 2)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])

        // With matching sessionID, both updates apply cleanly despite intermediate slotIndex=2.
        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 2, sessionID: sessionID)
        state.updateActiveArcWindows(windows, forBundleID: bundleID, slotIndex: 2, sessionID: sessionID)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, windows)
        XCTAssertEqual(state.activeArc?.slotIndex, 3)
        XCTAssertEqual(state.activeArc?.sessionID, sessionID)
    }

    func test_updateActiveArcMetadata_withStaleSessionID_isRejectedAfterReopenOnSameSlot() throws {
        let state = HaloState()
        state.slotCount = 4
        state.slots = makeSlots([bundleID, "com.a", "com.b", "com.c"])
        state.phase = .hovering(0)

        // First presentation on slot 0.
        state.showArc(makeArc(slot: 0))
        let firstSessionID = try XCTUnwrap(state.activeArc?.sessionID)

        // Close and reopen on the exact same slot and bundleID -> mints a new sessionID.
        state.hideArc()
        state.showArc(makeArc(slot: 0))
        let secondSessionID = try XCTUnwrap(state.activeArc?.sessionID)
        XCTAssertNotEqual(firstSessionID, secondSessionID)

        // Late results from the first session must be rejected even though slotIndex & bundleID match.
        let staleWindows = makeWindows()
        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 0, sessionID: firstSessionID)
        state.updateActiveArcWindows(staleWindows, forBundleID: bundleID, slotIndex: 0, sessionID: firstSessionID)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])

        // Results carrying the active second sessionID succeed.
        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 0, sessionID: secondSessionID)
        state.updateActiveArcWindows(staleWindows, forBundleID: bundleID, slotIndex: 0, sessionID: secondSessionID)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, staleWindows)
    }

    func test_updateActiveArcMetadata_nilSessionID_preservesLegacySlotMatching() {
        let state = HaloState()
        state.slotCount = 4
        state.slots = makeSlots(["com.a", bundleID, "com.b", "com.c"])
        state.phase = .hovering(1)
        state.showArc(makeArc(slot: 1))

        // Relocate 1 -> 3: origin slot (1) and current slot (3) match; unrelated slot (2) is rejected.
        state.slots = makeSlots(["com.a", "com.b", "com.c", bundleID])
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.activeArc?.slotIndex, 3)

        let windows = makeWindows()
        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 2, sessionID: nil)
        state.updateActiveArcWindows(windows, forBundleID: bundleID, slotIndex: 2, sessionID: nil)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])

        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 1, sessionID: nil)
        state.updateActiveArcWindows(windows, forBundleID: bundleID, slotIndex: 3, sessionID: nil)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, windows)
    }

    func test_updateActiveArcMetadata_withMatchingSessionID_stillRejectsNonRunningOrMismatchedBundle() throws {
        let state = HaloState()
        state.slotCount = 4
        state.slots = makeSlots([bundleID, "com.a", "com.b", "com.c"])
        state.phase = .hovering(0)

        // 1. Non-running arc rejects updates even with matching sessionID and bundleID.
        state.showArc(makeArc(slot: 0, isAppRunning: false))
        let nonRunningSession = try XCTUnwrap(state.activeArc?.sessionID)
        let windows = makeWindows()
        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 0, sessionID: nonRunningSession)
        state.updateActiveArcWindows(windows, forBundleID: bundleID, slotIndex: 0, sessionID: nonRunningSession)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])

        // 2. Running arc rejects mismatched bundleID even with matching sessionID.
        state.updateActiveArcRunningState(true, forBundleID: bundleID)
        XCTAssertEqual(state.activeArc?.sessionID, nonRunningSession)
        state.updateActiveArcFullscreen(true, forBundleID: "com.other.app", slotIndex: 0, sessionID: nonRunningSession)
        state.updateActiveArcWindows(windows, forBundleID: "com.other.app", slotIndex: 0, sessionID: nonRunningSession)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])

        // 3. Running arc accepts matching bundleID + matching sessionID.
        state.updateActiveArcFullscreen(true, forBundleID: bundleID, slotIndex: 0, sessionID: nonRunningSession)
        state.updateActiveArcWindows(windows, forBundleID: bundleID, slotIndex: 0, sessionID: nonRunningSession)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, windows)
    }
}
