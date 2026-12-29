import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class HaloStateArcTests: XCTestCase {
    private func makeArc(slot: Int = 3) -> ActiveArc {
        ActiveArc(
            slotIndex: slot,
            bundleID: "com.test.app",
            appName: "Test",
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: true
        )
    }

    func test_showArc_setsActiveArc_andClearsHoverChip() {
        let state = HaloState()
        state.phase = .idle
        state.arcHoverChip = 99
        state.showArc(makeArc(slot: 2))
        XCTAssertEqual(state.activeArc?.slotIndex, 2)
        XCTAssertNil(state.arcHoverChip)
    }

    func test_showArc_isNoOpWhenHidden() {
        let state = HaloState()
        state.phase = .hidden
        state.showArc(makeArc())
        XCTAssertNil(state.activeArc)
    }

    func test_showArc_isNoOpWhenCommitting() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .committing(3)
        state.showArc(makeArc(slot: 3))
        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.phase, .committing(3))

        state.showArc(makeArc(slot: 1))
        XCTAssertNil(state.activeArc)
        XCTAssertEqual(state.phase, .committing(3))
    }

    func test_showArc_isNoOpWhenChipsEmpty() {
        let state = HaloState()
        state.phase = .idle
        let emptyArc = ActiveArc(
            slotIndex: 2,
            bundleID: "com.test.empty",
            appName: "Empty",
            chips: [],
            appIsFullscreen: false,
            axGranted: true
        )
        state.showArc(emptyArc)
        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
    }

    func test_showArc_withEmptyChips_preservesExistingArcAndFocusState() {
        let state = HaloState()
        state.phase = .idle
        let existing = makeArc(slot: 3)
        state.showArc(existing)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        state.arcHoverChip = 1

        let emptyArc = ActiveArc(
            slotIndex: 5,
            bundleID: "com.test.empty",
            appName: "Empty",
            chips: [],
            appIsFullscreen: false,
            axGranted: true
        )
        state.showArc(emptyArc)
        XCTAssertEqual(state.activeArc?.slotIndex, 3)
        XCTAssertEqual(state.activeArc?.bundleID, "com.test.app")
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        XCTAssertEqual(state.arcHoverChip, 1)
        XCTAssertNil(state.arcSelectedWindowIndex)

        // Also preserves keyboard window focus when active.
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        state.showArc(emptyArc)
        XCTAssertEqual(state.activeArc?.slotIndex, 3)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
    }

    func test_hideArc_clearsState() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc())
        state.arcHoverChip = 1
        state.hideArc()
        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
    }

    // MARK: - Window capsules

    private let twoWindows = [
        AppWindowSummary(id: 0, title: "Doc A", isMinimized: false),
        AppWindowSummary(id: 2, title: "Doc B", isMinimized: true),
    ]

    func test_newArc_startsWithoutWindows() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc())
        XCTAssertEqual(state.activeArc?.windows, [])
    }

    func test_updateActiveArcWindows_updatesMatchingArc() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        XCTAssertEqual(state.activeArc?.slotIndex, 3)
    }

    func test_updateActiveArcWindows_ignoresStaleSlotOrBundle() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 4)
        XCTAssertEqual(state.activeArc?.windows, [])
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.other.app", slotIndex: 3)
        XCTAssertEqual(state.activeArc?.windows, [])
    }

    func test_updateActiveArcWindows_ignoredWithoutArc() {
        let state = HaloState()
        state.phase = .idle
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        XCTAssertNil(state.activeArc)
    }

    func test_hideArc_clearsWindows_andReshowStartsEmpty() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        state.hideArc()
        XCTAssertNil(state.activeArc)
        // A late fetch for the closed arc must not resurrect it.
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        XCTAssertNil(state.activeArc)
        state.showArc(makeArc(slot: 3))
        XCTAssertEqual(state.activeArc?.windows, [])
    }

    func test_arcWindowSelection_forwardsToStateCallback() {
        let state = HaloState()
        state.phase = .idle
        var received: [(Int, String)] = []
        state.onSelectArcWindow = { received.append(($0, $1)) }
        state.showArc(makeArc(slot: 3))
        state.activeArc?.onSelectWindow?(2, "com.test.app")
        XCTAssertEqual(received.map(\.0), [2])
        XCTAssertEqual(received.map(\.1), ["com.test.app"])
    }

    // MARK: - Async fullscreen state

    func test_updateActiveArcFullscreen_updatesMatchingArc() {
        let state = HaloState()
        state.phase = .idle
        var received: [Int] = []
        state.onSelectArcWindow = { id, _ in received.append(id) }
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 3)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        // Windows and the capsule callback survive the rebuild.
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        state.activeArc?.onSelectWindow?(2, "com.test.app")
        XCTAssertEqual(received, [2])
    }

    func test_updateActiveArcFullscreen_ignoresMismatchedBundleID() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcFullscreen(true, forBundleID: "com.other.app", slotIndex: 3)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
    }

    func test_updateActiveArcFullscreen_ignoresMismatchedSlotIndex() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 4)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
    }

    func test_updateActiveArcFullscreen_ignoredWhenArcHidden() {
        let state = HaloState()
        state.phase = .idle
        state.showArc(makeArc(slot: 3))
        state.hideArc()
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 3)
        XCTAssertNil(state.activeArc)
    }

    func test_activeArcEquality_ignoresSelectionCallback() {
        var withCallback = makeArc()
        withCallback.onSelectWindow = { _, _ in }
        XCTAssertEqual(withCallback, makeArc())
        withCallback.windows = twoWindows
        XCTAssertNotEqual(withCallback, makeArc())
    }

    // MARK: - Action Arc vs. keyboard/scroll slot advance arbitration

    func test_advanceSelection_clearsArcHoverChip_andParkedPointerDoesNotRestoreIt() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(3)
        state.showArc(makeArc(slot: 3))
        state.arcHoverChip = 0

        // Keyboard/scroll slot advance must clear the hovered arc chip so
        // Return switches to the new slot instead of executing the old chip.
        state.advanceSelection(by: 1)
        XCTAssertEqual(state.currentHoverSlot, 4)
        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertTrue(state.inputOwnsSelection)

        // Parked cursor still resting on chip 0 must not restore arcHoverChip.
        state.updateArcPointer(chip: 0, pointerMoved: false)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertTrue(state.inputOwnsSelection)

        // Real pointer movement reclaims ownership and selects chip 0.
        state.updateArcPointer(chip: 0, pointerMoved: true)
        XCTAssertEqual(state.arcHoverChip, 0)
        XCTAssertFalse(state.inputOwnsSelection)

        // Once pointer owns selection again, subsequent samples apply normally.
        state.updateArcPointer(chip: 2, pointerMoved: false)
        XCTAssertEqual(state.arcHoverChip, 2)
    }

    func test_updateArcPointer_movedOffChip_releasesInputOwnership() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(1)
        state.showArc(makeArc(slot: 1))
        state.arcHoverChip = 1

        state.advanceSelection(by: 1)
        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertTrue(state.inputOwnsSelection)

        // Real pointer movement off any chip still hands ownership back to pointer.
        state.updateArcPointer(chip: nil, pointerMoved: true)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertFalse(state.inputOwnsSelection)

        state.updateArcPointer(chip: 3, pointerMoved: false)
        XCTAssertEqual(state.arcHoverChip, 3)
    }

    func test_clearStaleArcSelectionForSlotCommit_clearsWindowFocusAndChipHover() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(3)
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)

        // Keyboard-focused window capsule must be cleared before a wheel-slot
        // click/drag commit so `selectedArcWindow` cannot hijack the click.
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertEqual(state.selectedArcWindow, twoWindows[0])

        RadialView.clearStaleArcSelectionForSlotCommit(on: state)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertNil(state.selectedArcWindow)
        XCTAssertNotNil(state.activeArc)

        // Hovered arc chip is also cleared.
        state.arcHoverChip = 2
        RadialView.clearStaleArcSelectionForSlotCommit(on: state)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertNil(state.selectedArcWindow)

        // Calling again when both are already nil is a clean no-op.
        RadialView.clearStaleArcSelectionForSlotCommit(on: state)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertNil(state.selectedArcWindow)
    }

    func test_stepArcWindowSelection_isNoOpWhenCommitting() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(3)
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)

        // Works normally while hovering.
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)

        // Once committing begins, stepping window capsules must be a no-op.
        state.phase = .committing(3)
        let genBefore = state.inputSelectionGeneration
        XCTAssertFalse(state.stepArcWindowSelection(by: 1))
        XCTAssertFalse(state.stepArcWindowSelection(by: -1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertEqual(state.inputSelectionGeneration, genBefore)

        // Also a no-op when no window was focused yet during committing.
        state.arcSelectedWindowIndex = nil
        XCTAssertFalse(state.stepArcWindowSelection(by: 1))
        XCTAssertFalse(state.stepArcWindowSelection(by: -1))
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.inputSelectionGeneration, genBefore)
    }

    func test_updateHover_respectsArcWindowSelection_andReleasesOnPointerMove() {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(3)
        state.showArc(makeArc(slot: 3))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)

        // Stepping window capsules sets arcSelectedWindowIndex without inputOwnsSelection.
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertFalse(state.inputOwnsSelection)

        // A parked cursor polled at 60 Hz must leave phase and arcSelectedWindowIndex intact,
        // whether parked over another slot or inside the center deadzone.
        state.updateHover(slot: 5, pointerMoved: false)
        XCTAssertEqual(state.phase, .hovering(3))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)

        state.updateHover(slot: nil, pointerMoved: false)
        XCTAssertEqual(state.phase, .hovering(3))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)

        // Real pointer movement to another slot clears arcSelectedWindowIndex and transitions phase.
        state.updateHover(slot: 5, pointerMoved: true)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.phase, .hovering(5))

        // Re-focus a window capsule, then verify real pointer movement to nil clears it and idles.
        XCTAssertTrue(state.stepArcWindowSelection(by: -1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)
        XCTAssertFalse(state.inputOwnsSelection)

        state.updateHover(slot: nil, pointerMoved: true)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.phase, .idle)
    }

    // MARK: - Live slot-refresh reconciliation (Batch 104 / Wave-37)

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

    func test_reconcileAfterSlotUpdate_keepsArcIntactWhenAppStaysInSameSlot() {
        let state = HaloState()
        state.slotCount = 5
        state.slots = makeSlots(["com.a", "com.b", "com.test.app", "com.d", "com.e"])
        state.phase = .hovering(2)
        state.scrollAnchor = 2
        state.showArc(makeArc(slot: 2))
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 2)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 2)
        state.arcHoverChip = 1

        // Neighbor changes while target app remains at slot 2.
        state.slots = makeSlots(["com.a", "com.x", "com.test.app", "com.d", "com.e"])
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertEqual(state.activeArc?.slotIndex, 2)
        XCTAssertEqual(state.activeArc?.bundleID, "com.test.app")
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        XCTAssertEqual(state.arcHoverChip, 1)
        XCTAssertEqual(state.phase, .hovering(2))
        XCTAssertEqual(state.scrollAnchor, 2)
    }

    func test_reconcileAfterSlotUpdate_reanchorsArcWhenAppShiftsSlot_preservingArcState() {
        let state = HaloState()
        var selectedWindows: [(Int, String)] = []
        state.onSelectArcWindow = { selectedWindows.append(($0, $1)) }
        state.slotCount = 5
        state.slots = makeSlots(["com.a", "com.b", "com.c", "com.d", "com.test.app"])
        state.phase = .hovering(4)
        state.showArc(makeArc(slot: 4))
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 4)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 4)
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)

        // Earlier app quits: wheel shrinks from 5 to 4 and com.test.app shifts 4 -> 3.
        state.slotCount = 4
        state.slots = makeSlots(["com.b", "com.c", "com.d", "com.test.app"])
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertEqual(state.activeArc?.slotIndex, 3)
        XCTAssertEqual(state.activeArc?.bundleID, "com.test.app")
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
        XCTAssertEqual(state.selectedArcWindow, twoWindows[0])
        XCTAssertEqual(state.phase, .hovering(3))
        state.activeArc?.onSelectWindow?(2, "com.test.app")
        XCTAssertEqual(selectedWindows.map(\.0), [2])

        // Also follows `.previewing` and clears stale `arcHoverChip` on subsequent shift 3 -> 1.
        state.phase = .previewing(3)
        state.arcHoverChip = 2
        state.slots = makeSlots(["com.b", "com.test.app", "com.c", "com.d"])
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertEqual(state.activeArc?.slotIndex, 1)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(state.phase, .previewing(1))
    }

    func test_reconcileAfterSlotUpdate_clearsArcHoverChipOnRelocation_butPreservesWhenSlotUnchanged() {
        let state = HaloState()
        var selectedWindows: [(Int, String)] = []
        state.onSelectArcWindow = { selectedWindows.append(($0, $1)) }
        state.slotCount = 5
        state.slots = makeSlots(["com.a", "com.b", "com.test.app", "com.d", "com.e"])
        state.phase = .hovering(2)
        state.showArc(makeArc(slot: 2))
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 2)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 2)
        state.arcHoverChip = 0

        // App stays at slot 2 while neighbors change: `arcHoverChip` stays intact.
        state.slots = makeSlots(["com.a", "com.x", "com.test.app", "com.y", "com.e"])
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.activeArc?.slotIndex, 2)
        XCTAssertEqual(state.arcHoverChip, 0)

        // App shifts 2 -> 4 while hovering a chip: stale `arcHoverChip` clears so
        // release/Return cannot misfire, while fullscreen, windows, callback, and
        // origin slot survive.
        state.arcHoverChip = 0
        state.slots = makeSlots(["com.a", "com.x", "com.y", "com.e", "com.test.app"])
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertEqual(state.activeArc?.slotIndex, 4)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        XCTAssertEqual(state.phase, .hovering(4))
        state.activeArc?.onSelectWindow?(2, "com.test.app")
        XCTAssertEqual(selectedWindows.map(\.0), [2])

        // Subsequent shift 4 -> 1 with keyboard window selection active preserves
        // `arcSelectedWindowIndex` and origin slot 2 for delayed AX updates.
        XCTAssertTrue(state.stepArcWindowSelection(by: -1))
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)
        state.slots = makeSlots(["com.a", "com.test.app", "com.x", "com.y", "com.e"])
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertEqual(state.activeArc?.slotIndex, 1)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)
        XCTAssertEqual(state.phase, .hovering(1))

        // Delayed AX update referencing original slot 2 still applies.
        state.updateActiveArcFullscreen(false, forBundleID: "com.test.app", slotIndex: 2)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
    }

    func test_reconcileAfterSlotUpdate_dismissesArcWhenTargetAppLeavesWheelOrSlotCountShrinks() {
        let state = HaloState()
        state.slotCount = 5
        state.slots = makeSlots(["com.a", "com.b", "com.c", "com.d", "com.test.app"])
        state.phase = .hovering(4)
        state.showArc(makeArc(slot: 4))
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 4)
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))

        // Target app quits and disappears from the wheel.
        state.slotCount = 4
        state.slots = makeSlots(["com.a", "com.b", "com.c", "com.d"])
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.phase, .idle)

        // Slot count shrinks below `arc.slotIndex` even if backing `slots` hasn't been trimmed.
        state.slotCount = 5
        state.slots = makeSlots(["com.a", "com.b", "com.c", "com.d", "com.test.app"])
        state.phase = .hovering(4)
        state.showArc(makeArc(slot: 4))
        state.arcHoverChip = 1
        state.slotCount = 3
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertEqual(state.phase, .idle)
    }

    func test_reconcileAfterSlotUpdate_resetsOutOfRangeHoverPreviewAndScrollAnchor_whilePreservingCommitting() {
        let state = HaloState()
        state.slotCount = 4
        state.slots = makeSlots(["com.a", "com.b", "com.c", "com.d"])

        // Out-of-range hovering resets to .idle; out-of-range scrollAnchor clears.
        state.phase = .hovering(4)
        state.scrollAnchor = 4
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.phase, .idle)
        XCTAssertNil(state.scrollAnchor)

        // Negative hovering and negative scrollAnchor also reset cleanly.
        state.phase = .hovering(-1)
        state.scrollAnchor = -1
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.phase, .idle)
        XCTAssertNil(state.scrollAnchor)

        // Out-of-range previewing resets to .idle while in-range scrollAnchor stays.
        state.phase = .previewing(6)
        state.scrollAnchor = 2
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.phase, .idle)
        XCTAssertEqual(state.scrollAnchor, 2)

        // Committing dwell must never be disturbed even if its slot index is >= slotCount.
        state.phase = .committing(5)
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.phase, .committing(5))
    }

    func test_reconcileAfterSlotUpdate_preservesOriginSlotForDelayedAsyncFullscreenAndWindowUpdates() {
        let state = HaloState()
        state.slotCount = 5
        state.slots = makeSlots(["com.a", "com.b", "com.c", "com.d", "com.test.app"])
        state.phase = .hovering(4)
        state.showArc(makeArc(slot: 4))

        // First shift: slot 4 -> slot 3.
        state.slotCount = 4
        state.slots = makeSlots(["com.b", "com.c", "com.d", "com.test.app"])
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.activeArc?.slotIndex, 3)

        // Second shift: slot 3 -> slot 2.
        state.slotCount = 3
        state.slots = makeSlots(["com.c", "com.d", "com.test.app"])
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.activeArc?.slotIndex, 2)

        // Unrelated slot index (1) is still rejected for both fullscreen and windows.
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 1)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 1)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])

        // Delayed AX fetches carrying the original opening slot index (4) still apply cleanly.
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 4)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 4)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        XCTAssertEqual(state.activeArc?.slotIndex, 2)

        // Current slot index (2) updates also continue to work.
        state.updateActiveArcFullscreen(false, forBundleID: "com.test.app", slotIndex: 2)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)

        // After hiding and re-showing at slot 2, the old origin slot (4) is cleared and rejected.
        state.hideArc()
        state.showArc(makeArc(slot: 2))
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 4)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 4)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])
    }

    func test_reconcileAfterSlotUpdate_sparseOutOfOrderSlots_keepsArcAtStableSlotID() {
        let color = IdentityColor(lightness: 0.6, chroma: 0.18, hue: 210)
        let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari")
        let finder = AppRef(bundleID: "com.apple.finder", name: "Finder")
        let safariArc = ActiveArc(
            slotIndex: 3,
            bundleID: safari.bundleID,
            appName: safari.name,
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: true
        )

        let state = HaloState()
        state.slotCount = 4
        state.slots = [
            HaloSlot(id: 3, app: safari, identityColor: color, runState: .running),
            HaloSlot(id: 0, app: finder, identityColor: color, runState: .running),
        ]
        state.phase = .hovering(3)
        state.scrollAnchor = 3
        state.showArc(safariArc)
        state.updateActiveArcFullscreen(true, forBundleID: safari.bundleID, slotIndex: 3)
        state.updateActiveArcWindows(twoWindows, forBundleID: safari.bundleID, slotIndex: 3)
        state.arcHoverChip = 1

        // Sparse and out-of-order `slots` still holds Safari at stable `id == 3`
        // (even though its array index is 0); arc must stay anchored at 3.
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertEqual(state.activeArc?.slotIndex, 3)
        XCTAssertEqual(state.activeArc?.bundleID, safari.bundleID)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        XCTAssertEqual(state.arcHoverChip, 1)
        XCTAssertEqual(state.phase, .hovering(3))
        XCTAssertEqual(state.scrollAnchor, 3)
    }

    func test_reconcileAfterSlotUpdate_sparseOutOfOrderSlots_reanchorsToMovedSlotID() {
        let color = IdentityColor(lightness: 0.6, chroma: 0.18, hue: 210)
        let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari")
        let finder = AppRef(bundleID: "com.apple.finder", name: "Finder")
        let safariArc = ActiveArc(
            slotIndex: 3,
            bundleID: safari.bundleID,
            appName: safari.name,
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: true
        )

        let state = HaloState()
        state.slotCount = 4
        state.slots = [
            HaloSlot(id: 3, app: safari, identityColor: color, runState: .running),
            HaloSlot(id: 0, app: finder, identityColor: color, runState: .running),
        ]
        state.phase = .hovering(3)
        state.showArc(safariArc)
        state.updateActiveArcFullscreen(true, forBundleID: safari.bundleID, slotIndex: 3)
        state.updateActiveArcWindows(twoWindows, forBundleID: safari.bundleID, slotIndex: 3)
        state.arcHoverChip = 2

        // Safari moves to `id == 2`, still stored at array index 0.
        state.slots = [
            HaloSlot(id: 2, app: safari, identityColor: color, runState: .running),
            HaloSlot(id: 0, app: finder, identityColor: color, runState: .running),
        ]
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertEqual(state.activeArc?.slotIndex, 2)
        XCTAssertEqual(state.phase, .hovering(2))
        XCTAssertNil(state.arcHoverChip)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, twoWindows)

        // Delayed AX update referencing the original opening slot (3) still applies.
        state.updateActiveArcFullscreen(false, forBundleID: safari.bundleID, slotIndex: 3)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)

        // Also tracks `.previewing` across a sparse move to `id == 1` at array index 0.
        state.phase = .previewing(2)
        state.slots = [
            HaloSlot(id: 1, app: safari, identityColor: color, runState: .running),
            HaloSlot(id: 0, app: finder, identityColor: color, runState: .running),
        ]
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertEqual(state.activeArc?.slotIndex, 1)
        XCTAssertEqual(state.phase, .previewing(1))
    }

    func test_reconcileAfterSlotUpdate_sparseSlots_dismissesArcWhenSlotIDOutOfRange() {
        let color = IdentityColor(lightness: 0.6, chroma: 0.18, hue: 210)
        let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari")
        let finder = AppRef(bundleID: "com.apple.finder", name: "Finder")
        let safariArc = ActiveArc(
            slotIndex: 3,
            bundleID: safari.bundleID,
            appName: safari.name,
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: true
        )

        let state = HaloState()
        state.slotCount = 4
        state.slots = [
            HaloSlot(id: 3, app: safari, identityColor: color, runState: .running),
            HaloSlot(id: 0, app: finder, identityColor: color, runState: .running),
        ]
        state.phase = .hovering(3)
        state.showArc(safariArc)
        state.updateActiveArcWindows(twoWindows, forBundleID: safari.bundleID, slotIndex: 3)
        XCTAssertTrue(state.stepArcWindowSelection(by: 1))

        // Safari moves to `id == 5` (>= slotCount == 4) at array index 0: arc must dismiss.
        state.slots = [
            HaloSlot(id: 5, app: safari, identityColor: color, runState: .running),
            HaloSlot(id: 0, app: finder, identityColor: color, runState: .running),
        ]
        state.reconcileSelectionAndArcAfterSlotUpdate()

        XCTAssertNil(state.activeArc)
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcSelectedWindowIndex)

        // Late AX updates must not resurrect the dismissed arc.
        state.updateActiveArcFullscreen(true, forBundleID: safari.bundleID, slotIndex: 3)
        state.updateActiveArcWindows(twoWindows, forBundleID: safari.bundleID, slotIndex: 5)
        XCTAssertNil(state.activeArc)
    }

    // MARK: - Stable ActiveArc.sessionID & ActionArcView identity

    func test_activeArcSessionID_staysStableAcrossSlotShiftAndFullscreenUpdate_andResetsOnNewShowArc() throws {
        let state = HaloState()
        state.slotCount = 5
        state.slots = makeSlots(["com.a", "com.b", "com.c", "com.d", "com.test.app"])
        state.phase = .hovering(4)

        let openingTemplate = makeArc(slot: 4)
        state.showArc(openingTemplate)
        let initialArc = try XCTUnwrap(state.activeArc)
        let initialSessionID = initialArc.sessionID
        XCTAssertEqual(ActionArcView.arcViewIdentity(for: initialArc), initialSessionID)

        // Background `.runningDockApps` slot shift (4 -> 2) preserves sessionID and view identity.
        state.slotCount = 4
        state.slots = makeSlots(["com.a", "com.b", "com.test.app", "com.d"])
        state.reconcileSelectionAndArcAfterSlotUpdate()
        let shiftedArc = try XCTUnwrap(state.activeArc)
        XCTAssertEqual(shiftedArc.slotIndex, 2)
        XCTAssertEqual(shiftedArc.sessionID, initialSessionID)
        XCTAssertEqual(ActionArcView.arcViewIdentity(for: shiftedArc), initialSessionID)

        // Async fullscreen update (carrying original slot 4) preserves sessionID and view identity.
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 4)
        let fullscreenArc = try XCTUnwrap(state.activeArc)
        XCTAssertTrue(fullscreenArc.appIsFullscreen)
        XCTAssertEqual(fullscreenArc.sessionID, initialSessionID)
        XCTAssertEqual(ActionArcView.arcViewIdentity(for: fullscreenArc), initialSessionID)

        // Async window-capsule update also preserves sessionID.
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 2)
        let windowedArc = try XCTUnwrap(state.activeArc)
        XCTAssertEqual(windowedArc.windows, twoWindows)
        XCTAssertEqual(windowedArc.sessionID, initialSessionID)
        XCTAssertEqual(ActionArcView.arcViewIdentity(for: windowedArc), initialSessionID)

        // Actively opening a new arc via `showArc` allocates a fresh sessionID so the entrance animation replays.
        state.showArc(makeArc(slot: 1))
        let reanchoredArc = try XCTUnwrap(state.activeArc)
        XCTAssertEqual(reanchoredArc.slotIndex, 1)
        XCTAssertNotEqual(reanchoredArc.sessionID, initialSessionID)
        XCTAssertNotEqual(ActionArcView.arcViewIdentity(for: reanchoredArc), initialSessionID)

        // Re-showing even the exact same `ActiveArc` struct value produces a brand-new sessionID.
        let secondSessionID = reanchoredArc.sessionID
        state.showArc(reanchoredArc)
        let reshownArc = try XCTUnwrap(state.activeArc)
        XCTAssertNotEqual(reshownArc.sessionID, secondSessionID)
        XCTAssertNotEqual(ActionArcView.arcViewIdentity(for: reshownArc), secondSessionID)
    }

    // MARK: - Batch 321: Non-running app Action Arc availability & live transitions

    func test_updateActiveArcRunningState_transitionsAndPreservesSessionID() throws {
        let custom = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")
        let state = HaloState()
        var windowCallbackIDs: [Int] = []
        state.onSelectArcWindow = { id, _ in windowCallbackIDs.append(id) }
        state.phase = .hovering(2)

        let arc = ActiveArc(
            slotIndex: 2,
            bundleID: "com.test.app",
            appName: "Test",
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .custom(custom),
                .emptyCustom,
            ],
            appIsFullscreen: true,
            axGranted: true,
            isAppRunning: true
        )
        state.showArc(arc)
        let initialSessionID = try XCTUnwrap(state.activeArc?.sessionID)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 2)
        state.arcHoverWindowIndex = 1
        state.arcSelectedWindowIndex = 0
        state.arcHoverChip = 0 // builtin Quit

        // Mismatched bundleID or identical state is a no-op.
        state.updateActiveArcRunningState(false, forBundleID: "com.other.app")
        XCTAssertEqual(state.activeArc?.isAppRunning, true)
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        state.updateActiveArcRunningState(true, forBundleID: "com.test.app")
        XCTAssertEqual(state.activeArc?.sessionID, initialSessionID)

        // Running -> not running preserves sessionID, clears windows, fullscreen,
        // window hover/focus, and builtin chip hover.
        state.updateActiveArcRunningState(false, forBundleID: "com.test.app")
        let stopped = try XCTUnwrap(state.activeArc)
        XCTAssertEqual(stopped.sessionID, initialSessionID)
        XCTAssertFalse(stopped.isAppRunning)
        XCTAssertFalse(stopped.appIsFullscreen)
        XCTAssertEqual(stopped.windows, [])
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNil(state.arcHoverWindowIndex)
        XCTAssertNil(state.arcSelectedWindowIndex)
        XCTAssertFalse(stopped.isChipAvailable(at: 0))
        XCTAssertTrue(stopped.isChipAvailable(at: 3))
        XCTAssertTrue(stopped.isChipAvailable(at: 4))

        // Not running -> running restores availability while preserving sessionID & callback.
        state.arcHoverChip = 3
        state.updateActiveArcRunningState(true, forBundleID: "com.test.app")
        let restarted = try XCTUnwrap(state.activeArc)
        XCTAssertEqual(restarted.sessionID, initialSessionID)
        XCTAssertTrue(restarted.isAppRunning)
        XCTAssertEqual(state.arcHoverChip, 3)
        XCTAssertTrue(restarted.isChipAvailable(at: 0))
        restarted.onSelectWindow?(7, "com.test.app")
        XCTAssertEqual(windowCallbackIDs, [7])

        // Transitioning true -> false while hovering a custom chip keeps hover intact.
        state.arcHoverChip = 3
        state.updateActiveArcRunningState(false, forBundleID: "com.test.app")
        XCTAssertEqual(state.activeArc?.isAppRunning, false)
        XCTAssertEqual(state.arcHoverChip, 3)

        // Same for `.emptyCustom` (+ Add).
        state.updateActiveArcRunningState(true, forBundleID: "com.test.app")
        state.arcHoverChip = 4
        state.updateActiveArcRunningState(false, forBundleID: "com.test.app")
        XCTAssertEqual(state.activeArc?.isAppRunning, false)
        XCTAssertEqual(state.arcHoverChip, 4)
    }

    func test_reconcileAndFullscreenUpdate_preserveIsAppRunning() throws {
        let state = HaloState()
        state.slotCount = 4
        state.slots = makeSlots(["com.a", "com.b", "com.test.app", "com.d"])
        state.phase = .hovering(2)

        let stoppedArc = ActiveArc(
            slotIndex: 2,
            bundleID: "com.test.app",
            appName: "Test",
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: true,
            isAppRunning: false
        )
        state.showArc(stoppedArc)
        XCTAssertEqual(state.activeArc?.isAppRunning, false)

        // Slot shift preserves `isAppRunning == false`.
        state.slots = makeSlots(["com.test.app", "com.a", "com.b", "com.d"])
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.activeArc?.slotIndex, 0)
        XCTAssertEqual(state.activeArc?.isAppRunning, false)

        // Stale AX fullscreen & window results are ignored while `isAppRunning == false`.
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 2)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 2)
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 0)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 0)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])
        XCTAssertEqual(state.activeArc?.isAppRunning, false)

        // Live transition `true -> false` also rejects subsequent late AX fullscreen/window results.
        state.updateActiveArcRunningState(true, forBundleID: "com.test.app")
        XCTAssertEqual(state.activeArc?.isAppRunning, true)
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 0)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 0)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, twoWindows)
        XCTAssertEqual(state.activeArc?.isAppRunning, true)

        // Slot shift preserves `isAppRunning == true` too.
        state.slots = makeSlots(["com.a", "com.b", "com.d", "com.test.app"])
        state.reconcileSelectionAndArcAfterSlotUpdate()
        XCTAssertEqual(state.activeArc?.slotIndex, 3)
        XCTAssertEqual(state.activeArc?.isAppRunning, true)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.windows, twoWindows)

        // App quits -> clears AX-backed fields, and late AX completions cannot repopulate them.
        state.updateActiveArcRunningState(false, forBundleID: "com.test.app")
        XCTAssertEqual(state.activeArc?.isAppRunning, false)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])
        state.updateActiveArcFullscreen(true, forBundleID: "com.test.app", slotIndex: 3)
        state.updateActiveArcWindows(twoWindows, forBundleID: "com.test.app", slotIndex: 3)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, false)
        XCTAssertEqual(state.activeArc?.windows, [])
        XCTAssertEqual(state.activeArc?.isAppRunning, false)
    }

    func test_updateArcPointer_andRadialViewHandlers_ignoreUnavailableChipsAndAllowCustomChips() {
        let custom = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(3)

        var committedChips: [Int?] = []
        state.onCommit = {
            committedChips.append(state.arcHoverChip)
        }

        let stoppedArc = ActiveArc(
            slotIndex: 3,
            bundleID: "com.test.stopped",
            appName: "Stopped",
            chips: [
                .builtin(.quit),
                .builtin(.fullscreenToggle),
                .builtin(.hide),
                .custom(custom),
                .emptyCustom,
            ],
            appIsFullscreen: false,
            axGranted: false,
            isAppRunning: false
        )
        state.showArc(stoppedArc)

        // `updateArcPointer` ignores unavailable built-in chips 0..2 and allows 3..4.
        state.updateArcPointer(chip: 3, pointerMoved: true)
        XCTAssertEqual(state.arcHoverChip, 3)

        for builtinIdx in 0...2 {
            state.updateArcPointer(chip: builtinIdx, pointerMoved: true)
            XCTAssertNil(state.arcHoverChip, "Built-in chip \(builtinIdx) must not hover when app is not running")
        }

        state.updateArcPointer(chip: 4, pointerMoved: true)
        XCTAssertEqual(state.arcHoverChip, 4)

        // `RadialView.handleGestureChanged` maps unavailable chips to nil hover and keeps arc open.
        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in 1 },
            sectorIndex: { 3 }
        )
        XCTAssertNil(state.arcHoverChip)
        XCTAssertNotNil(state.activeArc)

        // `RadialView.handleGestureEnded` on unavailable chips does not commit or close arc.
        for builtinIdx in 0...2 {
            RadialView.handleGestureEnded(
                on: state,
                arcChipIndex: { _ in builtinIdx },
                sectorIndex: { 3 }
            )
        }
        XCTAssertTrue(committedChips.isEmpty)
        XCTAssertNotNil(state.activeArc)

        // `RadialView.handleSelectArcChip` directly also refuses unavailable chips.
        for builtinIdx in 0...2 {
            RadialView.handleSelectArcChip(builtinIdx, on: state)
        }
        XCTAssertTrue(committedChips.isEmpty)
        XCTAssertNil(state.arcHoverChip)

        // Custom chip (3) and `+ Add` (4) still hover and commit cleanly.
        RadialView.handleGestureChanged(
            on: state,
            arcChipIndex: { _ in 3 },
            sectorIndex: { 3 }
        )
        XCTAssertEqual(state.arcHoverChip, 3)

        RadialView.handleGestureEnded(
            on: state,
            arcChipIndex: { _ in 3 },
            sectorIndex: { 3 }
        )
        XCTAssertEqual(committedChips, [3])

        RadialView.handleSelectArcChip(4, on: state)
        XCTAssertEqual(committedChips, [3, 4])
    }
}

@MainActor
final class ActionArcGeometryTests: XCTestCase {
    private var savedHaloDiameter: CGFloat?

    override func setUp() async throws {
        try await super.setUp()
        savedHaloDiameter = AppPreferences.shared.haloDiameter
        AppPreferences.shared.haloDiameter = AppPreferences.defaultHaloDiameter
    }

    override func tearDown() async throws {
        if let savedHaloDiameter {
            AppPreferences.shared.haloDiameter = savedHaloDiameter
        }
        savedHaloDiameter = nil
        try await super.tearDown()
    }

    func test_chipCenters_landOnExpectedRadius() {
        // 4 chips, slot 0 (12 o'clock), N=8.
        for i in 0..<4 {
            let p = ActionArcGeometry.chipCenter(
                chipIndex: i,
                slotIndex: 0,
                sectorCount: 8,
                chipCount: 4
            )
            let r = (p.x * p.x + p.y * p.y).squareRoot()
            XCTAssertEqual(r, ActionArcGeometry.arcRadius, accuracy: 0.001)
        }
    }

    func test_chipHitTest_findsClosestChip_orNilOutside() {
        let center = ActionArcGeometry.chipCenter(
            chipIndex: 1, slotIndex: 0, sectorCount: 8, chipCount: 4
        )
        // Cursor timer feeds points in math y-up coords; chipCenter is
        // also y-up; no flip needed.
        XCTAssertEqual(
            ActionArcGeometry.chipIndex(
                forCenteredPoint: center,
                slotIndex: 0, sectorCount: 8, chipCount: 4
            ),
            1
        )
        // Way outside the wheel — nothing.
        XCTAssertNil(
            ActionArcGeometry.chipIndex(
                forCenteredPoint: CGPoint(x: 800, y: 800),
                slotIndex: 0, sectorCount: 8, chipCount: 4
            )
        )
        // Centre of wheel — no chip.
        XCTAssertNil(
            ActionArcGeometry.chipIndex(
                forCenteredPoint: .zero,
                slotIndex: 0, sectorCount: 8, chipCount: 4
            )
        )
    }

    // MARK: - 4–6 chip arcs (Action Arc 2.0)

    private static func chord(_ a: Double, _ b: Double, radius: CGFloat) -> CGFloat {
        2 * radius * CGFloat(sin(abs(a - b) / 2))
    }

    func test_arcSpan_nominalDegreesPerChipCount() {
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 4), 48)
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 5), 70)
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 6), 102)
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees(forChipCount: 1), 48)
        XCTAssertEqual(ActionArcGeometry.arcSpanDegrees, 48)
    }

    func test_arcSpan_keepsNominalOnDefaultWheel_widensOnSmallestWheel() {
        // Single-ring arc radius = haloDiameter / 2 * 0.84 + 80.
        let smallest: CGFloat = 280 / 2 * 0.84 + 80   // 197.6
        let standard: CGFloat = 380 / 2 * 0.84 + 80   // 239.6
        for count in 4...6 {
            XCTAssertEqual(
                ActionArcGeometry.arcSpanDegrees(forChipCount: count, radius: standard),
                ActionArcGeometry.arcSpanDegrees(forChipCount: count)
            )
        }
        // On the smallest 280pt wheel, 4–6 chip arcs widen to preserve both
        // chord spacing and vertical 3/9 o'clock label/badge clearance.
        XCTAssertGreaterThan(ActionArcGeometry.arcSpanDegrees(forChipCount: 4, radius: smallest), 48)
        XCTAssertGreaterThan(ActionArcGeometry.arcSpanDegrees(forChipCount: 5, radius: smallest), 70)
        XCTAssertGreaterThan(ActionArcGeometry.arcSpanDegrees(forChipCount: 6, radius: smallest), 102)
        XCTAssertGreaterThan(ActionArcGeometry.arcSpanDegrees(forChipCount: 6, radius: 180), 102)
    }

    func test_arcSpanAndChipAngle_edgeCountsAndRadiiStayConsistent() {
        // Non-positive radii fall back to nominal span without NaN/crash.
        for count in 1...6 {
            let zeroSpan = ActionArcGeometry.arcSpanDegrees(forChipCount: count, radius: 0)
            let negSpan = ActionArcGeometry.arcSpanDegrees(forChipCount: count, radius: -50)
            XCTAssertEqual(zeroSpan, ActionArcGeometry.arcSpanDegrees(forChipCount: count))
            XCTAssertEqual(negSpan, ActionArcGeometry.arcSpanDegrees(forChipCount: count))
        }

        // Across 2...6 chips and tight-to-wide radii (including ratio >= 1 clamp at r=100),
        // `arcSpanDegrees` matches the outer chip angle difference and angles stay strictly decreasing.
        let radii: [CGFloat] = [100, 180, 197.6, 220, 239.6, 300]
        for radius in radii {
            for count in 2...6 {
                let angles = (0..<count).map {
                    ActionArcGeometry.chipAngle(chipIndex: $0, chipCount: count, slotAngle: 0, radius: radius)
                }
                for i in 1..<count {
                    XCTAssertLessThan(angles[i], angles[i - 1],
                                      "angles must decrease monotonically for count=\(count) r=\(radius)")
                }
                let outerSpanDeg = (angles.first! - angles.last!) * 180 / .pi
                XCTAssertEqual(
                    outerSpanDeg,
                    ActionArcGeometry.arcSpanDegrees(forChipCount: count, radius: radius),
                    accuracy: 0.01,
                    "arcSpanDegrees drifted from chipAngle outer delta for count=\(count) r=\(radius)"
                )
            }
        }
    }

    func test_adjacentChips_neverCloserThanDiameterPlusGutter() {
        let radii: [CGFloat] = [197.6, 220, 239.6, 264.8, 320]
        for radius in radii {
            for count in 4...6 {
                let angles = (0..<count).map {
                    ActionArcGeometry.chipAngle(chipIndex: $0, chipCount: count, slotAngle: .pi / 2, radius: radius)
                }
                for i in 1..<count {
                    let distance = Self.chord(angles[i - 1], angles[i], radius: radius)
                    XCTAssertGreaterThan(
                        distance,
                        ActionArcGeometry.minChipSpacing,
                        "r=\(radius) count=\(count) pair=\(i)"
                    )
                }
                // Fan stays centred on the slot bearing.
                XCTAssertEqual((angles.first! + angles.last!) / 2, .pi / 2, accuracy: 1e-9)
            }
        }
    }

    func test_sixChipArc_atThreeOClock_clearsLabelPillAndNextDigitBadge() {
        // 3 o'clock (slotIndex == 2 on 8-slot wheel): chips stack vertically,
        // so chip i's bottom pill label sits directly above chip i+1's top-left
        // digit badge. Verify both 5-chip and 6-chip arcs keep >= 64pt vertical
        // centre-to-centre gap and zero label/digit-badge overlap.
        let chipD = ActionArcGeometry.chipDiameter
        let labelOffsetFromCenter = chipD / 2 + 11 // matches ActionArcView.chipForegroundItem
        let labelHalfHeight: CGFloat = 9           // 11pt semibold + 2pt vertical padding ≈ 18pt tall
        let labelHalfWidth: CGFloat = 59           // maxWidth 104 + 7pt horizontal padding each side
        let badgeOffset = chipD * 0.36
        let badgeRadius: CGFloat = 6.5             // 13×13pt digit badge

        for chipCount in [5, 6] {
            let centers = (0..<chipCount).map {
                ActionArcGeometry.chipCenter(
                    chipIndex: $0,
                    slotIndex: 2,
                    sectorCount: 8,
                    chipCount: chipCount
                )
            }
            for i in 0..<(chipCount - 1) {
                let upper = centers[i]
                let lower = centers[i + 1]
                let verticalGap = upper.y - lower.y
                let context = "chipCount=\(chipCount) pair=\(i)->\(i + 1)"
                XCTAssertGreaterThanOrEqual(verticalGap, 64, context)

                // y-up coordinates: upper chip's pill label bottom vs lower chip's digit badge top.
                let labelPill = CGRect(
                    x: upper.x - labelHalfWidth,
                    y: upper.y - (labelOffsetFromCenter + labelHalfHeight),
                    width: labelHalfWidth * 2,
                    height: labelHalfHeight * 2
                )
                let nextDigitBadge = CGRect(
                    x: lower.x - badgeOffset - badgeRadius,
                    y: lower.y + badgeOffset - badgeRadius,
                    width: badgeRadius * 2,
                    height: badgeRadius * 2
                )
                XCTAssertGreaterThan(labelPill.minY, nextDigitBadge.maxY, context)
                XCTAssertFalse(Self.rectsOverlap(labelPill, nextDigitBadge), context)
            }
        }
    }

    func test_compactAndLargeWheels_fiveAndSixChips_clearVerticalLabelsAndStayInCanvas() {
        let chipD = ActionArcGeometry.chipDiameter
        let labelOffsetFromCenter = chipD / 2 + 11 // 32pt below chip centre
        let labelHalfHeight: CGFloat = 10          // conservative 20pt tall pill (bottom 42pt below centre)
        let labelHalfWidth: CGFloat = 59           // maxWidth 104 + 7pt horizontal padding each side
        let badgeOffset = chipD * 0.36
        let badgeRadius: CGFloat = 6.5             // 13×13pt digit badge

        for diameter in [CGFloat(280), 320, 360, 380, 440] {
            AppPreferences.shared.haloDiameter = diameter
            let canvas = HaloUI.Geometry.totalDiameter
            let halfCanvas = canvas / 2
            let canvasRect = CGRect(x: -halfCanvas, y: -halfCanvas, width: canvas, height: canvas)

            // 3 o'clock (slot 2, 0°) and 9 o'clock (slot 6, 180°) on an 8-slot wheel.
            for slot in [2, 6] {
                for chipCount in [5, 6] {
                    let centers = (0..<chipCount).map {
                        ActionArcGeometry.chipCenter(
                            chipIndex: $0,
                            slotIndex: slot,
                            sectorCount: 8,
                            chipCount: chipCount
                        )
                    }
                    for i in 0..<(chipCount - 1) {
                        let a = centers[i]
                        let b = centers[i + 1]
                        let upper = a.y >= b.y ? a : b
                        let lower = a.y >= b.y ? b : a
                        let verticalGap = upper.y - lower.y
                        let context = "d=\(diameter) slot=\(slot) chipCount=\(chipCount) pair=\(i)->\(i + 1)"

                        XCTAssertGreaterThanOrEqual(verticalGap, 64, context)

                        let labelPill = CGRect(
                            x: upper.x - labelHalfWidth,
                            y: upper.y - (labelOffsetFromCenter + labelHalfHeight),
                            width: labelHalfWidth * 2,
                            height: labelHalfHeight * 2
                        )
                        let nextDigitBadge = CGRect(
                            x: lower.x - badgeOffset - badgeRadius,
                            y: lower.y + badgeOffset - badgeRadius,
                            width: badgeRadius * 2,
                            height: badgeRadius * 2
                        )
                        let nextDiscTop = lower.y + chipD / 2
                        XCTAssertGreaterThan(labelPill.minY, nextDigitBadge.maxY, context)
                        XCTAssertGreaterThan(labelPill.minY, nextDiscTop, context)
                        XCTAssertFalse(Self.rectsOverlap(labelPill, nextDigitBadge), context)
                    }
                }
            }

            // Every chip footprint across all 8 slots stays inside the panel canvas.
            for slot in 0..<8 {
                for chipCount in 4...6 {
                    for chip in 0..<chipCount {
                        let c = ActionArcGeometry.chipCenter(
                            chipIndex: chip,
                            slotIndex: slot,
                            sectorCount: 8,
                            chipCount: chipCount
                        )
                        let footprint = ArcWindowShelfLayout.chipFootprint(center: c)
                        let conservativeLabelBottom = c.y - (labelOffsetFromCenter + labelHalfHeight)
                        let context = "d=\(diameter) slot=\(slot) chipCount=\(chipCount) chip=\(chip)"
                        XCTAssertTrue(canvasRect.contains(footprint), context)
                        XCTAssertGreaterThanOrEqual(conservativeLabelBottom, canvasRect.minY, context)
                    }
                }
            }
        }
    }

    func test_liveChipCenters_hitTestRoundTripsForFourToSixChips() {
        let hitR = ActionArcGeometry.chipDiameter / 2 + ActionArcGeometry.hitPadding
        for diameter in [CGFloat(280), 380, 440] {
            AppPreferences.shared.haloDiameter = diameter
            for count in 4...6 {
                for slot in [0, 3, 7] {
                    let centers = (0..<count).map {
                        ActionArcGeometry.chipCenter(chipIndex: $0, slotIndex: slot, sectorCount: 8, chipCount: count)
                    }
                    for (idx, center) in centers.enumerated() {
                        let context = "d=\(diameter) count=\(count) slot=\(slot) chip=\(idx)"
                        let r = (center.x * center.x + center.y * center.y).squareRoot()
                        XCTAssertEqual(r, ActionArcGeometry.arcRadius, accuracy: 0.001, context)
                        XCTAssertEqual(
                            ActionArcGeometry.chipIndex(forCenteredPoint: center, slotIndex: slot, sectorCount: 8, chipCount: count),
                            idx,
                            context
                        )
                        if idx > 0 {
                            let prev = centers[idx - 1]
                            let distance = hypot(center.x - prev.x, center.y - prev.y)
                            XCTAssertGreaterThan(distance, ActionArcGeometry.minChipSpacing, context)
                            // A point stepped toward the next chip while staying inside
                            // `hitR` (40% on default/compact wheels, or `hitR - 1` when
                            // the 440pt 6-chip chord exceeds `2 * hitR`) still picks prev.
                            let fraction = min(0.4, (hitR - 1) / distance)
                            let nearPrev = CGPoint(
                                x: prev.x + (center.x - prev.x) * fraction,
                                y: prev.y + (center.y - prev.y) * fraction
                            )
                            XCTAssertEqual(
                                ActionArcGeometry.chipIndex(forCenteredPoint: nearPrev, slotIndex: slot, sectorCount: 8, chipCount: count),
                                idx - 1,
                                context
                            )
                        }
                    }
                    XCTAssertNil(
                        ActionArcGeometry.chipIndex(forCenteredPoint: .zero, slotIndex: slot, sectorCount: 8, chipCount: count),
                        "d=\(diameter) count=\(count) slot=\(slot)"
                    )
                }
            }
        }
    }

    // MARK: - Window capsule shelf

    private static func rectsOverlap(_ a: CGRect, _ b: CGRect) -> Bool {
        a.intersects(b) && !a.intersection(b).isEmpty
    }

    func test_windowShelf_clearsChipsLabelsDiscAndStaysInCanvas() {
        for diameter in [CGFloat(280), 380, 440] {
            AppPreferences.shared.haloDiameter = diameter
            for slotCount in [4, 6, 8, 12, 24, 36] {
                let layout = RadialGeometry.liveRingLayout(slotCount: slotCount)
                let half = layout.totalDiameter / 2
                for slot in 0..<slotCount {
                    for windowCount in 2...WindowSwitcher.maxDisplayedWindows {
                        let shelf = ArcWindowShelfLayout.resolve(
                            slotAngle: layout.bearingRadians(forSlot: slot),
                            windowCount: windowCount,
                            canvasDiameter: layout.totalDiameter
                        )
                        let rect = CGRect(
                            x: shelf.center.x - shelf.size.width / 2,
                            y: shelf.center.y - shelf.size.height / 2,
                            width: shelf.size.width,
                            height: shelf.size.height
                        )
                        let context = "d=\(diameter) slots=\(slotCount) slot=\(slot) windows=\(windowCount)"
                        XCTAssertTrue(
                            CGRect(x: -half, y: -half, width: 2 * half, height: 2 * half).contains(rect),
                            context
                        )
                        let inner = shelf.innerCorner
                        XCTAssertGreaterThan(
                            hypot(inner.x, inner.y),
                            layout.visibleOuterRadius + 8,
                            context
                        )
                        for chipCount in 4...6 {
                            for chip in 0..<chipCount {
                                let c = ActionArcGeometry.chipCenter(
                                    chipIndex: chip, slotIndex: slot, layout: layout, chipCount: chipCount
                                )
                                // Chip disc plus its pill label and digit badge (y-up).
                                let footprint = ArcWindowShelfLayout.chipFootprint(center: c)
                                XCTAssertFalse(Self.rectsOverlap(rect, footprint), "\(context) chips=\(chipCount) chip=\(chip)")
                            }
                        }
                    }
                }
            }
        }
    }

    func test_windowShelf_picksCornerOppositeSlot() {
        let top = ArcWindowShelfLayout.resolve(slotAngle: .pi / 2, windowCount: 3, canvasDiameter: 660)
        XCTAssertEqual(top.cornerY, -1)
        XCTAssertEqual(top.cornerX, 1)
        let bottom = ArcWindowShelfLayout.resolve(slotAngle: -.pi / 2, windowCount: 3, canvasDiameter: 660)
        XCTAssertEqual(bottom.cornerY, 1)
        let upperRight = ArcWindowShelfLayout.resolve(slotAngle: .pi / 4, windowCount: 2, canvasDiameter: 660)
        XCTAssertEqual(upperRight.cornerX, -1)
        XCTAssertEqual(upperRight.cornerY, -1)
        XCTAssertEqual(
            ArcWindowShelfLayout.stackHeight(windowCount: 5),
            5 * ArcWindowShelfLayout.capsuleHeight + 4 * ArcWindowShelfLayout.capsuleSpacing
        )
    }

    func test_fourChipArc_matchesClassicLayout() {
        // 4-chip arcs keep the 48° span so existing muscle memory holds.
        let r = ActionArcGeometry.arcRadius
        let first = ActionArcGeometry.chipCenter(chipIndex: 0, slotIndex: 0, sectorCount: 8, chipCount: 4)
        let expected = Double.pi / 2 + 24 * .pi / 180
        XCTAssertEqual(first.x, CGFloat(cos(expected)) * r, accuracy: 0.001)
        XCTAssertEqual(first.y, CGFloat(sin(expected)) * r, accuracy: 0.001)
    }

    func test_fourChipArc_atVerticalSlots_clearsLabelsAndStaysInCanvasAcrossWheelSizes() {
        let chipD = ActionArcGeometry.chipDiameter
        let labelOffsetFromCenter = chipD / 2 + 11 // 32pt below chip centre (unscaled outside hover scaleEffect)
        let labelHalfHeight: CGFloat = 9           // 11pt semibold + 2pt vertical padding ≈ 18pt tall
        let conservativeLabelHalfHeight: CGFloat = 10
        let labelHalfWidth: CGFloat = 59           // maxWidth 104 + 7pt horizontal padding each side
        let badgeOffset = chipD * 0.36
        let badgeRadius: CGFloat = 6.5             // 13×13pt digit badge
        let hoverScale: CGFloat = 1.06

        for diameter in [CGFloat(280), 320, 360, 380, 440] {
            AppPreferences.shared.haloDiameter = diameter
            let canvas = HaloUI.Geometry.totalDiameter
            let halfCanvas = canvas / 2
            let canvasRect = CGRect(x: -halfCanvas, y: -halfCanvas, width: canvas, height: canvas)

            // 3 o'clock (slot 2, 0°) and 9 o'clock (slot 6, 180°) on an 8-slot wheel.
            for slot in [2, 6] {
                let centers = (0..<4).map {
                    ActionArcGeometry.chipCenter(
                        chipIndex: $0,
                        slotIndex: slot,
                        sectorCount: 8,
                        chipCount: 4
                    )
                }
                for i in 0..<3 {
                    let a = centers[i]
                    let b = centers[i + 1]
                    let upper = a.y >= b.y ? a : b
                    let lower = a.y >= b.y ? b : a
                    let verticalGap = upper.y - lower.y
                    let context = "d=\(diameter) slot=\(slot) pair=\(i)->\(i + 1)"

                    XCTAssertGreaterThanOrEqual(
                        verticalGap,
                        ActionArcGeometry.minVerticalChipSpacing,
                        context
                    )

                    // Upper unscaled pill (hovered or idle) vs lower unhovered digit badge.
                    let conservativePill = CGRect(
                        x: upper.x - labelHalfWidth,
                        y: upper.y - (labelOffsetFromCenter + conservativeLabelHalfHeight),
                        width: labelHalfWidth * 2,
                        height: conservativeLabelHalfHeight * 2
                    )
                    let nextDigitBadge = CGRect(
                        x: lower.x - badgeOffset - badgeRadius,
                        y: lower.y + badgeOffset - badgeRadius,
                        width: badgeRadius * 2,
                        height: badgeRadius * 2
                    )
                    XCTAssertGreaterThan(conservativePill.minY, nextDigitBadge.maxY, context)
                    XCTAssertGreaterThan(conservativePill.minY, lower.y + chipD / 2, context)
                    XCTAssertFalse(Self.rectsOverlap(conservativePill, nextDigitBadge), context)

                    // Upper unscaled 18pt pill vs lower hovered (1.06×) digit badge.
                    let nominalPillBottom = upper.y - (labelOffsetFromCenter + labelHalfHeight)
                    let hoveredNextBadgeTop = lower.y + (badgeOffset + badgeRadius) * hoverScale
                    XCTAssertGreaterThan(nominalPillBottom, hoveredNextBadgeTop, context)
                }
            }

            // Every 4-chip footprint across all 8 slots stays inside the panel canvas.
            for slot in 0..<8 {
                for chip in 0..<4 {
                    let c = ActionArcGeometry.chipCenter(
                        chipIndex: chip,
                        slotIndex: slot,
                        sectorCount: 8,
                        chipCount: 4
                    )
                    let footprint = ArcWindowShelfLayout.chipFootprint(center: c)
                    let conservativeLabelBottom = c.y - (labelOffsetFromCenter + conservativeLabelHalfHeight)
                    let context = "d=\(diameter) slot=\(slot) chip=\(chip)"
                    XCTAssertTrue(canvasRect.contains(footprint), context)
                    XCTAssertGreaterThanOrEqual(conservativeLabelBottom, canvasRect.minY, context)
                }
            }
        }

        // Default 380pt wheel preserves the exact classic 48° uniform 4-chip span (+24°, +8°, -8°, -24°).
        AppPreferences.shared.haloDiameter = AppPreferences.defaultHaloDiameter
        let standardRadius = ActionArcGeometry.arcRadius
        XCTAssertEqual(
            ActionArcGeometry.arcSpanDegrees(forChipCount: 4, radius: standardRadius),
            48,
            accuracy: 1e-9
        )
        let expectedOffsetsDeg: [Double] = [24, 8, -8, -24]
        for (idx, expectedDeg) in expectedOffsetsDeg.enumerated() {
            let angle = ActionArcGeometry.chipAngle(
                chipIndex: idx,
                chipCount: 4,
                slotAngle: 0,
                radius: standardRadius
            )
            XCTAssertEqual(angle * 180 / .pi, expectedDeg, accuracy: 1e-9, "chip \(idx)")
        }
    }

    func test_forEachChipAngleOffset_visitsEveryIndexOnce_andMidpointTieBreaksToSmallerIndex() {
        let compactRadius: CGFloat = 197.6
        let defaultRadius: CGFloat = 239.6
        let slotAngle = Double.pi / 2

        for radius in [compactRadius, defaultRadius] {
            for count in 0...7 {
                var seen: [Int: Double] = [:]
                var visitCount = 0
                ActionArcGeometry.forEachChipAngleOffset(forChipCount: count, radius: radius) { idx, offset in
                    visitCount += 1
                    XCTAssertNil(seen[idx], "duplicate index \(idx) for count=\(count) r=\(radius)")
                    seen[idx] = offset
                }
                XCTAssertEqual(visitCount, count, "visitCount mismatch for count=\(count) r=\(radius)")
                XCTAssertEqual(Set(seen.keys), Set(0..<count), "index set mismatch for count=\(count) r=\(radius)")
                for idx in 0..<count {
                    let expectedAngle = ActionArcGeometry.chipAngle(
                        chipIndex: idx,
                        chipCount: count,
                        slotAngle: slotAngle,
                        radius: radius
                    )
                    XCTAssertEqual(
                        slotAngle + seen[idx]!,
                        expectedAngle,
                        accuracy: 1e-12,
                        "offset mismatch for idx=\(idx) count=\(count) r=\(radius)"
                    )
                }
                if count >= 2 {
                    for idx in 0..<(count - 1) {
                        XCTAssertGreaterThan(
                            seen[idx]!,
                            seen[idx + 1]!,
                            "offsets must decrease monotonically for idx=\(idx) count=\(count) r=\(radius)"
                        )
                    }
                    for idx in 0..<count {
                        XCTAssertEqual(
                            seen[idx]! + seen[count - 1 - idx]!,
                            0,
                            accuracy: 1e-12,
                            "offsets must be mirrored symmetrically for idx=\(idx) count=\(count) r=\(radius)"
                        )
                    }
                }
            }
        }

        // Compact wheel (280pt -> r = 197.6) with 6 chips uses non-uniform mirrored
        // iteration order ([2, 3, 1, 4, 0, 5]), so testing equidistant midpoints
        // exercises small-index tie-breaking in `closestChipIndex` even when the
        // larger index is visited before the smaller index.
        AppPreferences.shared.haloDiameter = 280
        XCTAssertEqual(ActionArcGeometry.arcRadius, compactRadius, accuracy: 1e-9)

        var compactSixOrder: [Int] = []
        ActionArcGeometry.forEachChipAngleOffset(forChipCount: 6, radius: compactRadius) { idx, _ in
            compactSixOrder.append(idx)
        }
        XCTAssertEqual(compactSixOrder, [2, 3, 1, 4, 0, 5])

        let hitR = ActionArcGeometry.chipDiameter / 2 + ActionArcGeometry.hitPadding
        let slot = 2 // 3 o'clock (slotAngle == 0): symmetric across y == 0
        let centers = (0..<6).map {
            ActionArcGeometry.chipCenter(chipIndex: $0, slotIndex: slot, sectorCount: 8, chipCount: 6)
        }

        // Pair (2, 3): symmetric across y == 0 at 3 o'clock (slotAngle == 0),
        // exact bitwise tie at (c2.x, 0). Index 2 is visited before 3; tie keeps 2.
        let mid23 = CGPoint(x: centers[2].x, y: 0)
        let d2To2 = (centers[2].x - mid23.x) * (centers[2].x - mid23.x)
            + (centers[2].y - mid23.y) * (centers[2].y - mid23.y)
        let d2To3 = (centers[3].x - mid23.x) * (centers[3].x - mid23.x)
            + (centers[3].y - mid23.y) * (centers[3].y - mid23.y)
        XCTAssertEqual(d2To2, d2To3)
        XCTAssertLessThanOrEqual(d2To2.squareRoot(), hitR)
        XCTAssertEqual(
            ActionArcGeometry.chipIndex(forCenteredPoint: mid23, slotIndex: slot, sectorCount: 8, chipCount: 6),
            2
        )

        // Pair (1, 2): index 2 is visited BEFORE index 1 in non-uniform order
        // ([2, 3, 1, 4, 0, 5]). Check every slot where the midpoint has an exact
        // bitwise squared-distance tie so the `d2 == current.d2 && i < current.idx`
        // branch must replace 2 with 1.
        var verifiedReverseOrderTies = 0
        for sectorCount in [8, 12] {
            for candidateSlot in 0..<sectorCount {
                let c1 = ActionArcGeometry.chipCenter(
                    chipIndex: 1,
                    slotIndex: candidateSlot,
                    sectorCount: sectorCount,
                    chipCount: 6
                )
                let c2 = ActionArcGeometry.chipCenter(
                    chipIndex: 2,
                    slotIndex: candidateSlot,
                    sectorCount: sectorCount,
                    chipCount: 6
                )
                let mid12 = CGPoint(x: (c1.x + c2.x) / 2, y: (c1.y + c2.y) / 2)
                let d1 = (c1.x - mid12.x) * (c1.x - mid12.x) + (c1.y - mid12.y) * (c1.y - mid12.y)
                let d2 = (c2.x - mid12.x) * (c2.x - mid12.x) + (c2.y - mid12.y) * (c2.y - mid12.y)
                guard d1 == d2, d1.squareRoot() <= hitR else { continue }
                verifiedReverseOrderTies += 1
                XCTAssertEqual(
                    ActionArcGeometry.chipIndex(
                        forCenteredPoint: mid12,
                        slotIndex: candidateSlot,
                        sectorCount: sectorCount,
                        chipCount: 6
                    ),
                    1,
                    "reverse-order tie-break failed for sectorCount=\(sectorCount) slot=\(candidateSlot)"
                )
            }
        }
        XCTAssertGreaterThan(verifiedReverseOrderTies, 0, "expected at least one exact (1, 2) midpoint tie")
    }

    func test_singleChipArc_centersExactlyOnSlotAngle_andFourChipPreservesClassic48DegSpan() {
        let radii: [CGFloat] = [197.6, 239.6, 300]
        let slotAngles: [Double] = [0, .pi / 2, -.pi / 2, .pi / 4, -.pi * 0.75]

        for radius in radii {
            // `forEachChipAngleOffset` emits a single (0, 0) offset for chipCount == 1.
            var visited: [(Int, Double)] = []
            ActionArcGeometry.forEachChipAngleOffset(forChipCount: 1, radius: radius) { idx, offset in
                visited.append((idx, offset))
            }
            XCTAssertEqual(visited.count, 1, "r=\(radius)")
            XCTAssertEqual(visited.first?.0, 0, "r=\(radius)")
            XCTAssertEqual(visited.first?.1 ?? .nan, 0, accuracy: 1e-12, "r=\(radius)")

            // `chipCount <= 0` emits zero offsets cleanly.
            for nonPositive in [0, -1, -4] {
                var emptyVisits = 0
                ActionArcGeometry.forEachChipAngleOffset(forChipCount: nonPositive, radius: radius) { _, _ in
                    emptyVisits += 1
                }
                XCTAssertEqual(emptyVisits, 0, "count=\(nonPositive) r=\(radius)")
            }

            // `chipAngle` returns exact `slotAngle` for chipCount == 1 (including out-of-range fallback) and <= 0.
            for slotAngle in slotAngles {
                XCTAssertEqual(
                    ActionArcGeometry.chipAngle(chipIndex: 0, chipCount: 1, slotAngle: slotAngle, radius: radius),
                    slotAngle,
                    accuracy: 1e-12,
                    "r=\(radius) slotAngle=\(slotAngle)"
                )
                XCTAssertEqual(
                    ActionArcGeometry.chipAngle(chipIndex: 2, chipCount: 1, slotAngle: slotAngle, radius: radius),
                    slotAngle,
                    accuracy: 1e-12,
                    "fallback chipIndex r=\(radius)"
                )
                XCTAssertEqual(
                    ActionArcGeometry.chipAngle(chipIndex: 0, chipCount: 0, slotAngle: slotAngle, radius: radius),
                    slotAngle,
                    accuracy: 1e-12,
                    "chipCount=0 r=\(radius)"
                )
            }
        }

        // Single-chip center and hit-test round-trip directly on the slot radial ray.
        let r = ActionArcGeometry.arcRadius
        let topCenter = ActionArcGeometry.chipCenter(chipIndex: 0, slotIndex: 0, sectorCount: 8, chipCount: 1)
        XCTAssertEqual(topCenter.x, 0, accuracy: 0.001)
        XCTAssertEqual(topCenter.y, r, accuracy: 0.001)
        XCTAssertEqual(
            ActionArcGeometry.chipIndex(forCenteredPoint: topCenter, slotIndex: 0, sectorCount: 8, chipCount: 1),
            0
        )

        // 4-chip arc at default 380pt wheel preserves exact 48° uniform spacing (+24°, +8°, -8°, -24°).
        AppPreferences.shared.haloDiameter = AppPreferences.defaultHaloDiameter
        let standardRadius = ActionArcGeometry.arcRadius
        let expectedDeg: [Double] = [24, 8, -8, -24]
        for (idx, deg) in expectedDeg.enumerated() {
            let angle = ActionArcGeometry.chipAngle(
                chipIndex: idx,
                chipCount: 4,
                slotAngle: 0,
                radius: standardRadius
            )
            XCTAssertEqual(angle * 180 / .pi, deg, accuracy: 1e-9, "4-chip idx=\(idx)")
        }
    }

    // MARK: - Non-finite & infinite-loop hardening

    func test_actionArcGeometry_sanitizesNonFiniteAndNonPositiveInputs() {
        let badRadii: [CGFloat] = [.nan, .infinity, -.infinity, 0, -1, -240]
        for radius in badRadii {
            for chipCount in [0, 1, 2, 4, 5, 6] {
                let span = ActionArcGeometry.arcSpanDegrees(forChipCount: chipCount, radius: radius)
                XCTAssertTrue(span.isFinite, "span not finite for count=\(chipCount) r=\(radius)")
                XCTAssertEqual(
                    span,
                    ActionArcGeometry.arcSpanDegrees(forChipCount: chipCount),
                    "expected nominal span for count=\(chipCount) r=\(radius)"
                )

                var visited = 0
                ActionArcGeometry.forEachChipAngleOffset(forChipCount: chipCount, radius: radius) { _, offset in
                    visited += 1
                    XCTAssertTrue(offset.isFinite, "offset not finite for count=\(chipCount) r=\(radius)")
                }
                XCTAssertEqual(visited, max(0, chipCount))

                let angleFiniteSlot = ActionArcGeometry.chipAngle(
                    chipIndex: 0,
                    chipCount: chipCount,
                    slotAngle: .pi / 2,
                    radius: radius
                )
                XCTAssertTrue(angleFiniteSlot.isFinite, "angle not finite for count=\(chipCount) r=\(radius)")
            }
        }

        // Non-finite slotAngle returns 0 cleanly without propagating NaN/Inf.
        for badAngle in [Double.nan, .infinity, -.infinity] {
            for chipCount in [0, 1, 4, 6] {
                XCTAssertEqual(
                    ActionArcGeometry.chipAngle(
                        chipIndex: 0,
                        chipCount: chipCount,
                        slotAngle: badAngle,
                        radius: 239.6
                    ),
                    0
                )
            }
        }

        // Non-positive chipCount returns .zero / nil.
        for badCount in [0, -1, -4] {
            XCTAssertEqual(
                ActionArcGeometry.chipCenter(chipIndex: 0, slotIndex: 0, sectorCount: 8, chipCount: badCount),
                .zero
            )
            XCTAssertNil(
                ActionArcGeometry.chipIndex(
                    forCenteredPoint: CGPoint(x: 0, y: ActionArcGeometry.arcRadius),
                    slotIndex: 0,
                    sectorCount: 8,
                    chipCount: badCount
                )
            )
        }

        // Non-finite hit-test points always return nil.
        let badPoints: [CGPoint] = [
            CGPoint(x: CGFloat.nan, y: 0),
            CGPoint(x: 0, y: CGFloat.nan),
            CGPoint(x: CGFloat.infinity, y: 0),
            CGPoint(x: 0, y: -CGFloat.infinity),
            CGPoint(x: CGFloat.nan, y: CGFloat.infinity),
        ]
        let multiLayout = RadialGeometry.liveRingLayout(slotCount: 18)
        for pt in badPoints {
            XCTAssertNil(
                ActionArcGeometry.chipIndex(forCenteredPoint: pt, slotIndex: 0, sectorCount: 8, chipCount: 4)
            )
            XCTAssertNil(
                ActionArcGeometry.chipIndex(forCenteredPoint: pt, slotIndex: 0, layout: multiLayout, chipCount: 4)
            )
        }

        // Malformed multi-ring layouts with non-finite or non-positive discDiameter fall back cleanly.
        for badDisc in [CGFloat.nan, .infinity, -.infinity, 0, -100] {
            let malformed = RadialRingLayout(
                slotCount: 18,
                rings: multiLayout.rings,
                deadzoneRadius: 56,
                visibleOuterRadius: 200,
                discDiameter: badDisc,
                totalDiameter: 660,
                ringGap: 8
            )
            let r = ActionArcGeometry.arcRadius(for: malformed)
            XCTAssertTrue(r.isFinite && r > 0, "arcRadius not finite for disc=\(badDisc)")
            XCTAssertEqual(r, ActionArcGeometry.arcRadius, accuracy: 0.001)

            let center = ActionArcGeometry.chipCenter(chipIndex: 0, slotIndex: 0, layout: malformed, chipCount: 4)
            XCTAssertTrue(center.x.isFinite && center.y.isFinite, "chipCenter not finite for disc=\(badDisc)")
        }
    }

    func test_windowShelf_sanitizesNonFiniteZeroNegativeAndHugeInputsWithoutHanging() {
        func assertShelfFinite(_ shelf: ArcWindowShelfLayout, _ message: String) {
            XCTAssertTrue(shelf.cornerX.isFinite && shelf.cornerY.isFinite, message)
            XCTAssertTrue(shelf.center.x.isFinite && shelf.center.y.isFinite, message)
            XCTAssertTrue(shelf.size.width.isFinite && shelf.size.height.isFinite, message)
            XCTAssertGreaterThan(shelf.size.width, 0, message)
            XCTAssertGreaterThan(shelf.size.height, 0, message)
            let frame = shelf.frame
            XCTAssertTrue(frame.origin.x.isFinite && frame.origin.y.isFinite, message)
            XCTAssertTrue(frame.size.width.isFinite && frame.size.height.isFinite, message)
            XCTAssertTrue(frame.maxX.isFinite && frame.maxY.isFinite, message)
            let inner = shelf.innerCorner
            XCTAssertTrue(inner.x.isFinite && inner.y.isFinite, message)
        }

        // Non-finite or non-positive canvasDiameter returns immediate zero-centered finite default.
        for badCanvas in [CGFloat.nan, .infinity, -.infinity, 0, -1, -660] {
            let shelf = ArcWindowShelfLayout.resolve(
                slotAngle: .pi / 2,
                windowCount: 3,
                canvasDiameter: badCanvas,
                visibleBounds: CGRect(x: -100, y: -100, width: 200, height: 200),
                discRadius: 150,
                chipCenters: [CGPoint(x: 0, y: 200)]
            )
            assertShelfFinite(shelf, "badCanvas=\(badCanvas)")
            XCTAssertEqual(shelf.center, .zero, "badCanvas=\(badCanvas)")
            XCTAssertEqual(shelf.size.width, ArcWindowShelfLayout.maxCapsuleWidth)
            XCTAssertEqual(shelf.size.height, ArcWindowShelfLayout.stackHeight(windowCount: 3))
        }

        // Non-finite slotAngle, discRadius, chipCenters, windowCount <= 0, and malformed visibleBounds.
        let badBounds: [CGRect?] = [
            nil,
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 400, height: 400),
            CGRect(x: 0, y: CGFloat.infinity, width: 400, height: 400),
            CGRect(x: -200, y: -200, width: CGFloat.infinity, height: 400),
            CGRect(x: -200, y: -200, width: 0, height: 400),
            CGRect(x: -200, y: -200, width: -100, height: 400),
            CGRect(x: CGFloat.greatestFiniteMagnitude, y: 0, width: 400, height: 400),
        ]
        let mixedChipCenters: [CGPoint] = [
            CGPoint(x: CGFloat.nan, y: 100),
            CGPoint(x: CGFloat.infinity, y: -CGFloat.infinity),
            CGPoint(x: 0, y: 240),
        ]
        for angle in [Double.nan, .infinity, -.infinity, 0] {
            for disc in [CGFloat.nan, .infinity, -.infinity, -50, 0] {
                for count in [-3, 0, 2] {
                    for vb in badBounds {
                        let shelf = ArcWindowShelfLayout.resolve(
                            slotAngle: angle,
                            windowCount: count,
                            canvasDiameter: 660,
                            visibleBounds: vb,
                            discRadius: disc,
                            chipCenters: mixedChipCenters
                        )
                        assertShelfFinite(shelf, "angle=\(angle) disc=\(disc) count=\(count) vb=\(String(describing: vb))")
                    }
                }
            }
        }

        // Huge finite canvas + huge discRadius forces the edge-sliding loops to execute
        // without clear corners and must still terminate immediately with a finite shelf.
        let start = ProcessInfo.processInfo.systemUptime
        for hugeCanvas in [CGFloat(1e12), CGFloat.greatestFiniteMagnitude] {
            let shelf = ArcWindowShelfLayout.resolve(
                slotAngle: 0,
                windowCount: 3,
                canvasDiameter: hugeCanvas,
                discRadius: hugeCanvas
            )
            assertShelfFinite(shelf, "hugeCanvas=\(hugeCanvas)")
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1.0)
    }

    // MARK: - Batch 188: Multi-ring canvasDiameter envelope propagation

    func test_resolvedCanvasDiameter_handlesNilLargerSmallerAndInvalidOverrides() {
        let base: CGFloat = 580

        XCTAssertEqual(
            ActionArcView.resolvedCanvasDiameter(override: nil, layoutTotalDiameter: base),
            base
        )
        XCTAssertEqual(
            ActionArcView.resolvedCanvasDiameter(override: 710, layoutTotalDiameter: base),
            710
        )
        XCTAssertEqual(
            ActionArcView.resolvedCanvasDiameter(override: 400, layoutTotalDiameter: base),
            base
        )
        XCTAssertEqual(
            ActionArcView.resolvedCanvasDiameter(override: base, layoutTotalDiameter: base),
            base
        )

        for invalid in [CGFloat(0), -1, -580, .nan, .infinity, -.infinity] {
            XCTAssertEqual(
                ActionArcView.resolvedCanvasDiameter(override: invalid, layoutTotalDiameter: base),
                base,
                "invalid override \(invalid) must fall back to layoutTotalDiameter"
            )
        }
    }

    func test_windowShelf_singleRingInMultiRingEnvelopeUsesFullVisiblePanelSpace() {
        // Single-ring 8-slot wheel with haloDiameter=300 has totalDiameter == 580pt,
        // running inside a multi-ring session panel envelope sized to 710pt.
        AppPreferences.shared.haloDiameter = 300
        let singleLayout = RadialGeometry.liveRingLayout(slotCount: 8)
        XCTAssertEqual(singleLayout.totalDiameter, 580, accuracy: 0.001)

        let envelopeDiameter = ActionArcView.resolvedCanvasDiameter(
            override: 710,
            layoutTotalDiameter: singleLayout.totalDiameter
        )
        XCTAssertEqual(envelopeDiameter, 710, accuracy: 0.001)

        // Slot 2 (3 o'clock, slotAngle = 0) with 6 chips on the right and 4 windows.
        // Screen edges clip the top, bottom, and right of the 710pt panel (SwiftUI y-down,
        // centre origin), leaving full-panel headroom on the left (-355pt) that the
        // 580pt single-ring diameter (-290pt) previously threw away.
        let slot = 2
        let chipCount = 6
        let windowCount = 4
        let visibleBoundsDown = CGRect(x: -355, y: -130, width: 575, height: 260)
        let visibleBoundsUp = CGRect(
            x: visibleBoundsDown.minX,
            y: -visibleBoundsDown.maxY,
            width: visibleBoundsDown.width,
            height: visibleBoundsDown.height
        )
        let slotAngle = singleLayout.bearingRadians(forSlot: slot)
        let chipCenters = (0..<chipCount).map {
            ActionArcGeometry.chipCenter(
                chipIndex: $0,
                slotIndex: slot,
                layout: singleLayout,
                chipCount: chipCount
            )
        }

        // Regression baseline: passing the un-enveloped 580pt layout diameter cannot fit
        // a full-width 200pt capsule beside the disc and is forced to narrow.
        let squeezedShelf = ArcWindowShelfLayout.resolve(
            slotAngle: slotAngle,
            windowCount: windowCount,
            canvasDiameter: singleLayout.totalDiameter,
            visibleBounds: visibleBoundsDown,
            discRadius: singleLayout.visibleOuterRadius,
            chipCenters: chipCenters
        )
        XCTAssertLessThan(squeezedShelf.size.width, ArcWindowShelfLayout.maxCapsuleWidth)

        // With the 710pt session envelope, the shelf fits a full-width 200pt capsule
        // cleanly inside visibleBounds with zero overlap against the disc and all chips.
        let envelopeShelf = ArcWindowShelfLayout.resolve(
            slotAngle: slotAngle,
            windowCount: windowCount,
            canvasDiameter: envelopeDiameter,
            visibleBounds: visibleBoundsDown,
            discRadius: singleLayout.visibleOuterRadius,
            chipCenters: chipCenters
        )
        XCTAssertEqual(envelopeShelf.size.width, ArcWindowShelfLayout.maxCapsuleWidth, accuracy: 0.001)

        let shelfFrame = envelopeShelf.frame
        XCTAssertTrue(
            visibleBoundsUp.contains(shelfFrame),
            "envelope shelf \(shelfFrame) must stay strictly inside visibleBounds \(visibleBoundsUp)"
        )

        // Exact nearest-point distance from shelf frame to wheel centre must clear disc + clearance.
        let nearestX = min(max(0, shelfFrame.minX), shelfFrame.maxX)
        let nearestY = min(max(0, shelfFrame.minY), shelfFrame.maxY)
        XCTAssertGreaterThan(
            hypot(nearestX, nearestY),
            singleLayout.visibleOuterRadius + ArcWindowShelfLayout.discClearance
        )

        for (idx, center) in chipCenters.enumerated() {
            let footprint = ArcWindowShelfLayout.chipFootprint(center: center)
            XCTAssertFalse(
                Self.rectsOverlap(shelfFrame, footprint),
                "envelope shelf must clear chip \(idx) footprint"
            )
        }
    }

    // MARK: - Batch 197: Stage 3 narrow safe-width clamping

    func test_windowShelf_clampsStage3WidthToNarrowSafeStripAndPreservesDegenerateFallback() {
        let canvasDiameter: CGFloat = 660
        let half = canvasDiameter / 2
        let canvasRect = CGRect(x: -half, y: -half, width: canvasDiameter, height: canvasDiameter)

        // 1. Narrow screen-edge strip where visibleBounds.width == 124 intersects the
        //    right panel edge to leave width 120, yielding safe.width == 100 (< 140).
        let clippedEdgeBoundsDown = CGRect(x: 210, y: -200, width: 124, height: 400)
        let clippedEdgeBoundsUp = CGRect(
            x: clippedEdgeBoundsDown.minX,
            y: -clippedEdgeBoundsDown.maxY,
            width: clippedEdgeBoundsDown.width,
            height: clippedEdgeBoundsDown.height
        )
        let expectedSafe100 = canvasRect
            .intersection(clippedEdgeBoundsUp)
            .insetBy(dx: ArcWindowShelfLayout.edgeMargin, dy: ArcWindowShelfLayout.edgeMargin)
        XCTAssertEqual(expectedSafe100.width, 100, accuracy: 0.001)

        let narrowShelf = ArcWindowShelfLayout.resolve(
            slotAngle: .pi / 2,
            windowCount: 3,
            canvasDiameter: canvasDiameter,
            visibleBounds: clippedEdgeBoundsDown,
            discRadius: 340
        )
        XCTAssertGreaterThan(narrowShelf.size.width, 0)
        XCTAssertLessThanOrEqual(narrowShelf.size.width, 100)
        XCTAssertEqual(narrowShelf.size.width, 100, accuracy: 0.001)
        XCTAssertTrue(
            expectedSafe100.insetBy(dx: -0.01, dy: -0.01).contains(narrowShelf.frame),
            "narrow shelf \(narrowShelf.frame) must stay strictly inside safe \(expectedSafe100)"
        )
        XCTAssertTrue(
            clippedEdgeBoundsUp.contains(narrowShelf.frame),
            "narrow shelf \(narrowShelf.frame) must stay strictly inside visibleBounds \(clippedEdgeBoundsUp)"
        )

        // 2. Narrow interior strip (visibleBounds.width == 124 -> safe.width == 104 < 140).
        let interiorStripDown = CGRect(x: -330, y: -200, width: 124, height: 400)
        let interiorStripUp = CGRect(
            x: interiorStripDown.minX,
            y: -interiorStripDown.maxY,
            width: interiorStripDown.width,
            height: interiorStripDown.height
        )
        let expectedSafe104 = canvasRect
            .intersection(interiorStripUp)
            .insetBy(dx: ArcWindowShelfLayout.edgeMargin, dy: ArcWindowShelfLayout.edgeMargin)
        XCTAssertEqual(expectedSafe104.width, 104, accuracy: 0.001)

        let stripShelf = ArcWindowShelfLayout.resolve(
            slotAngle: 0,
            windowCount: 2,
            canvasDiameter: canvasDiameter,
            visibleBounds: interiorStripDown,
            discRadius: 340
        )
        XCTAssertGreaterThan(stripShelf.size.width, 0)
        XCTAssertLessThanOrEqual(stripShelf.size.width, 104)
        XCTAssertEqual(stripShelf.size.width, 104, accuracy: 0.001)
        XCTAssertTrue(expectedSafe104.insetBy(dx: -0.01, dy: -0.01).contains(stripShelf.frame))
        XCTAssertTrue(interiorStripUp.contains(stripShelf.frame))

        // 3. Degenerate visible strip (width <= 2 * edgeMargin -> safe == .zero, safe.width == 0)
        //    still falls back to the minimum capsule width step (140) with finite positive dimensions.
        let degenerateBoundsDown = CGRect(x: 314, y: -200, width: 16, height: 400)
        let degenerateShelf = ArcWindowShelfLayout.resolve(
            slotAngle: .pi / 2,
            windowCount: 3,
            canvasDiameter: canvasDiameter,
            visibleBounds: degenerateBoundsDown,
            discRadius: 340
        )
        XCTAssertTrue(degenerateShelf.size.width.isFinite)
        XCTAssertTrue(degenerateShelf.size.height.isFinite)
        XCTAssertTrue(degenerateShelf.center.x.isFinite && degenerateShelf.center.y.isFinite)
        XCTAssertEqual(degenerateShelf.size.width, 140, accuracy: 0.001)
        XCTAssertEqual(degenerateShelf.size.height, ArcWindowShelfLayout.stackHeight(windowCount: 3), accuracy: 0.001)
    }
}
