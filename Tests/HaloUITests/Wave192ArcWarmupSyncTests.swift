import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class Wave192ArcWarmupSyncTests: XCTestCase {
    private func makeCustomAction() -> HaloAction {
        HaloAction(
            id: UUID(),
            label: "Docs",
            kind: .openURL,
            payload: "https://example.com",
            sfSymbol: "globe"
        )
    }

    private func makeWindows() -> [AppWindowSummary] {
        [
            AppWindowSummary(id: 201, title: "Main Window", isMinimized: false),
            AppWindowSummary(id: 202, title: "Inspector", isMinimized: false),
            AppWindowSummary(id: 203, title: "Notes", isMinimized: true),
        ]
    }

    func test_applyWarmupSlotUpdates_updatesOpenArcAppNameWhilePreservingSessionWindowsCallbackAndSelection() {
        let state = HaloState()
        state.slotCount = 4
        state.phase = .hovering(1)

        let initialColor = IdentityColor(lightness: 0.55, chroma: 0.08, hue: 40)
        let warmedColor = IdentityColor(lightness: 0.72, chroma: 0.16, hue: 215)
        let bundleID = "com.test.warmup.editor"

        state.slots = [
            HaloSlot(
                id: 0,
                app: AppRef(bundleID: "com.test.finder", name: "Finder"),
                identityColor: initialColor,
                runState: .running
            ),
            HaloSlot(
                id: 1,
                app: AppRef(bundleID: bundleID, name: bundleID),
                identityColor: initialColor,
                runState: .running
            ),
            HaloSlot.emptySlot(id: 2, fallback: initialColor),
            HaloSlot.emptySlot(id: 3, fallback: initialColor),
        ]

        @MainActor
        final class SelectionRecorder {
            var calls: [(Int, String)] = []
        }

        let chips: [ArcChip] = [
            .builtin(.quit),
            .builtin(.fullscreenToggle),
            .builtin(.hide),
            .custom(makeCustomAction()),
        ]
        let windows = makeWindows()
        let recorder = SelectionRecorder()
        state.onSelectArcWindow = { windowID, selectedBundleID in
            recorder.calls.append((windowID, selectedBundleID))
        }

        var initialArc = ActiveArc(
            slotIndex: 1,
            bundleID: bundleID,
            appName: bundleID,
            chips: chips,
            appIsFullscreen: true,
            axGranted: true,
            isAppRunning: true
        )
        initialArc.windows = windows
        state.showArc(initialArc)
        state.arcSelectedWindowIndex = 1

        guard let originalSessionID = state.activeArc?.sessionID else {
            return XCTFail("Expected activeArc to be open")
        }

        let changed = state.applyWarmupSlotUpdates(
            colorUpdates: [1: warmedColor],
            nameUpdates: [1: "Warmup Editor"]
        )

        XCTAssertTrue(changed)
        XCTAssertEqual(state.slots[1].identityColor, warmedColor)
        XCTAssertEqual(state.slots[1].app, AppRef(bundleID: bundleID, name: "Warmup Editor"))

        XCTAssertEqual(state.activeArc?.appName, "Warmup Editor")
        XCTAssertEqual(state.activeArc?.slotIndex, 1)
        XCTAssertEqual(state.activeArc?.bundleID, bundleID)
        XCTAssertEqual(state.activeArc?.sessionID, originalSessionID)
        XCTAssertEqual(state.activeArc?.chips, chips)
        XCTAssertEqual(state.activeArc?.appIsFullscreen, true)
        XCTAssertEqual(state.activeArc?.axGranted, true)
        XCTAssertEqual(state.activeArc?.isAppRunning, true)
        XCTAssertEqual(state.activeArc?.windows, windows)
        XCTAssertEqual(state.arcSelectedWindowIndex, 1)

        state.activeArc?.onSelectWindow?(202, bundleID)
        XCTAssertEqual(recorder.calls.count, 1)
        XCTAssertEqual(recorder.calls.first?.0, 202)
        XCTAssertEqual(recorder.calls.first?.1, bundleID)
    }

    func test_applyWarmupSlotUpdates_colorOnlyUpdateLeavesActiveArcUntouched() {
        let state = HaloState()
        state.slotCount = 4
        state.phase = .hovering(1)

        let initialColor = IdentityColor(lightness: 0.55, chroma: 0.08, hue: 40)
        let warmedColor = IdentityColor(lightness: 0.70, chroma: 0.14, hue: 145)
        let bundleID = "com.test.coloronly"

        // Give the slot a different name than the open arc so that if
        // reconcileSelectionAndArcAfterSlotUpdate() were erroneously invoked
        // on a color-only update, activeArc.appName would mutate.
        state.slots = [
            HaloSlot(
                id: 0,
                app: AppRef(bundleID: "com.test.other", name: "Other"),
                identityColor: initialColor,
                runState: .running
            ),
            HaloSlot(
                id: 1,
                app: AppRef(bundleID: bundleID, name: "Slot Name"),
                identityColor: initialColor,
                runState: .running
            ),
        ]

        var arc = ActiveArc(
            slotIndex: 1,
            bundleID: bundleID,
            appName: "Arc Initial Name",
            chips: [.builtin(.quit), .builtin(.hide)],
            appIsFullscreen: false,
            axGranted: true,
            isAppRunning: true
        )
        arc.windows = makeWindows()
        state.showArc(arc)
        state.arcHoverChip = 0

        let beforeArc = state.activeArc
        let changed = state.applyWarmupSlotUpdates(
            colorUpdates: [1: warmedColor],
            nameUpdates: [:]
        )

        XCTAssertTrue(changed)
        XCTAssertEqual(state.slots[1].identityColor, warmedColor)
        XCTAssertEqual(state.activeArc, beforeArc)
        XCTAssertEqual(state.activeArc?.appName, "Arc Initial Name")
        XCTAssertEqual(state.arcHoverChip, 0)
    }

    func test_applyWarmupSlotUpdates_noOpReturnsFalse() {
        let state = HaloState()
        state.slotCount = 4
        state.phase = .hovering(0)

        let color = IdentityColor(lightness: 0.62, chroma: 0.12, hue: 180)
        let app = AppRef(bundleID: "com.test.noop", name: "NoOp")
        state.slots = [
            HaloSlot(id: 0, app: app, identityColor: color, runState: .running),
        ]

        XCTAssertFalse(state.applyWarmupSlotUpdates(colorUpdates: [:], nameUpdates: [:]))
        XCTAssertFalse(
            state.applyWarmupSlotUpdates(
                colorUpdates: [0: color],
                nameUpdates: [0: "NoOp"]
            )
        )
        XCTAssertEqual(state.slots[0].identityColor, color)
        XCTAssertEqual(state.slots[0].app, app)
    }

    func test_applyWarmupSlotUpdates_handlesMissingAndEmptySlotsSafely() {
        let state = HaloState()
        state.slotCount = 4
        state.phase = .idle

        let fallback = IdentityColor(lightness: 0.50, chroma: 0.05, hue: 20)
        let patchedColor = IdentityColor(lightness: 0.68, chroma: 0.15, hue: 300)
        state.slots = [
            HaloSlot.emptySlot(id: 0, fallback: fallback),
            HaloSlot(
                id: 1,
                app: AppRef(bundleID: "com.test.app", name: "App"),
                identityColor: fallback,
                runState: .launchable
            ),
        ]

        // Name update for an empty slot (app == nil) and unknown slot IDs are ignored.
        XCTAssertFalse(
            state.applyWarmupSlotUpdates(
                colorUpdates: [-1: patchedColor, 99: patchedColor],
                nameUpdates: [0: "Ghost App", 42: "Missing Slot"]
            )
        )
        XCTAssertNil(state.slots[0].app)
        XCTAssertEqual(state.slots[0].identityColor, fallback)
        XCTAssertEqual(state.slots[1].app?.name, "App")

        // Color update for an empty slot still applies cleanly without creating an app.
        XCTAssertTrue(
            state.applyWarmupSlotUpdates(
                colorUpdates: [0: patchedColor],
                nameUpdates: [0: "Ghost App"]
            )
        )
        XCTAssertNil(state.slots[0].app)
        XCTAssertEqual(state.slots[0].identityColor, patchedColor)
    }

    func test_applyWarmupSlotUpdates_nameUpdateForDifferentSlotPreservesOpenArc() {
        let state = HaloState()
        state.slotCount = 4
        state.phase = .hovering(1)

        let color = IdentityColor(lightness: 0.60, chroma: 0.10, hue: 90)
        state.slots = [
            HaloSlot(
                id: 0,
                app: AppRef(bundleID: "com.test.zero", name: "com.test.zero"),
                identityColor: color,
                runState: .running
            ),
            HaloSlot(
                id: 1,
                app: AppRef(bundleID: "com.test.one", name: "Slot One"),
                identityColor: color,
                runState: .running
            ),
        ]

        var arc = ActiveArc(
            slotIndex: 1,
            bundleID: "com.test.one",
            appName: "Slot One",
            chips: [.builtin(.quit), .builtin(.hide)],
            appIsFullscreen: false,
            axGranted: true,
            isAppRunning: true
        )
        arc.windows = makeWindows()
        state.showArc(arc)
        state.arcSelectedWindowIndex = 0
        let sessionID = state.activeArc?.sessionID

        XCTAssertTrue(
            state.applyWarmupSlotUpdates(
                colorUpdates: [:],
                nameUpdates: [0: "Slot Zero"]
            )
        )

        XCTAssertEqual(state.slots[0].app?.name, "Slot Zero")
        XCTAssertEqual(state.activeArc?.sessionID, sessionID)
        XCTAssertEqual(state.activeArc?.appName, "Slot One")
        XCTAssertEqual(state.activeArc?.windows, makeWindows())
        XCTAssertEqual(state.arcSelectedWindowIndex, 0)
    }
}
