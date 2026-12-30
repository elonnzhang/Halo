import AppKit
import XCTest
@testable import HaloCore
@testable import HaloUI

@MainActor
final class HaloWindowDismissTests: XCTestCase {
    private final class SpyWindow: NSWindow {
        var orderFrontCalls = 0
        var orderBackCalls = 0

        override func orderFront(_ sender: Any?) {
            orderFrontCalls += 1
        }

        override func orderBack(_ sender: Any?) {
            orderBackCalls += 1
        }
    }

    private func makeSpyWindow() -> SpyWindow {
        SpyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 180),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
    }

    private func ensureHeadlessAppKit() {
        let app = NSApplication.shared
        if app.activationPolicy() == .regular {
            app.setActivationPolicy(.accessory)
        }
    }

    func test_hiddenWindowRestoreAction_mapsCancelToOrderFrontAndCommitToOrderBack() {
        XCTAssertEqual(HaloWindow.hiddenWindowRestoreAction(restoreToFront: true), .orderFront)
        XCTAssertEqual(HaloWindow.hiddenWindowRestoreAction(restoreToFront: false), .orderBack)
    }

    func test_restoreHiddenWindows_dispatchesExpectedActionInOrder() {
        let w1 = makeSpyWindow()
        let w2 = makeSpyWindow()

        var cancelEvents: [(ObjectIdentifier, HaloWindow.HiddenWindowRestoreAction)] = []
        HaloWindow.restoreHiddenWindows([w1, w2], restoreToFront: true) { win, action in
            cancelEvents.append((ObjectIdentifier(win), action))
        }
        XCTAssertEqual(cancelEvents.map(\.0), [ObjectIdentifier(w1), ObjectIdentifier(w2)])
        XCTAssertEqual(cancelEvents.map(\.1), [.orderFront, .orderFront])

        var commitEvents: [(ObjectIdentifier, HaloWindow.HiddenWindowRestoreAction)] = []
        HaloWindow.restoreHiddenWindows([w1, w2], restoreToFront: false) { win, action in
            commitEvents.append((ObjectIdentifier(win), action))
        }
        XCTAssertEqual(commitEvents.map(\.0), [ObjectIdentifier(w1), ObjectIdentifier(w2)])
        XCTAssertEqual(commitEvents.map(\.1), [.orderBack, .orderBack])
    }

    func test_haloWindowDismiss_cancelOrdersFront_andCommitOrdersBackWithoutOrphaning() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let window = HaloWindow(state: state)

        // Commit path (restorePreviousFront: false) orders hidden windows back so they
        // remain reachable in Mission Control / Cmd+` without stealing focus.
        let settingsWin = makeSpyWindow()
        let studioWin = makeSpyWindow()
        window.mergeHiddenForSummon([settingsWin, studioWin, settingsWin])
        XCTAssertEqual(window.hiddenForSummon.count, 2)

        window.dismiss(animated: false, restorePreviousFront: false)
        XCTAssertTrue(window.hiddenForSummon.isEmpty)
        XCTAssertEqual(settingsWin.orderBackCalls, 1)
        XCTAssertEqual(settingsWin.orderFrontCalls, 0)
        XCTAssertEqual(studioWin.orderBackCalls, 1)
        XCTAssertEqual(studioWin.orderFrontCalls, 0)

        // Cancel path (restorePreviousFront: true) orders hidden windows to the front.
        let practiceWin = makeSpyWindow()
        window.mergeHiddenForSummon([practiceWin])
        window.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertTrue(window.hiddenForSummon.isEmpty)
        XCTAssertEqual(practiceWin.orderFrontCalls, 1)
        XCTAssertEqual(practiceWin.orderBackCalls, 0)
    }

    func test_haloGridWindowDismiss_cancelOrdersFront_andCommitOrdersBackWithoutOrphaning() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let gridWindow = HaloGridWindow(state: state)

        // Commit path (restoreHiddenWindows: false) orders hidden windows back.
        let settingsWin = makeSpyWindow()
        let studioWin = makeSpyWindow()
        gridWindow.mergeHiddenForSummon([settingsWin, studioWin, settingsWin])
        XCTAssertEqual(gridWindow.hiddenForSummon.count, 2)

        gridWindow.dismiss(animated: false, restoreHiddenWindows: false)
        XCTAssertTrue(gridWindow.hiddenForSummon.isEmpty)
        XCTAssertEqual(settingsWin.orderBackCalls, 1)
        XCTAssertEqual(settingsWin.orderFrontCalls, 0)
        XCTAssertEqual(studioWin.orderBackCalls, 1)
        XCTAssertEqual(studioWin.orderFrontCalls, 0)

        // Cancel path (restoreHiddenWindows: true) orders hidden windows to the front.
        let practiceWin = makeSpyWindow()
        gridWindow.mergeHiddenForSummon([practiceWin])
        gridWindow.dismiss(animated: false, restoreHiddenWindows: true)
        XCTAssertTrue(gridWindow.hiddenForSummon.isEmpty)
        XCTAssertEqual(practiceWin.orderFrontCalls, 1)
        XCTAssertEqual(practiceWin.orderBackCalls, 0)
    }

    func test_takeHiddenForSummon_handoffToGridPreventsDoubleRestoreOnWheelDismiss() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let wheel = HaloWindow(state: state)
        let grid = HaloGridWindow(state: state)

        let settingsWin = makeSpyWindow()
        let studioWin = makeSpyWindow()
        wheel.mergeHiddenForSummon([settingsWin])

        // Simulate Wheel → ALL handoff: draining wheel's hidden list transfers
        // ownership to HaloGridWindow and deduplicates against any existing entry.
        let transferred = wheel.takeHiddenForSummon()
        XCTAssertEqual(transferred.count, 1)
        XCTAssertTrue(transferred[0] === settingsWin)
        XCTAssertTrue(wheel.hiddenForSummon.isEmpty)

        grid.mergeHiddenForSummon(transferred)
        grid.mergeHiddenForSummon([settingsWin, studioWin])
        XCTAssertEqual(grid.hiddenForSummon.count, 2)
        XCTAssertTrue(grid.hiddenForSummon[0] === settingsWin)
        XCTAssertTrue(grid.hiddenForSummon[1] === studioWin)

        // Dismissing the wheel after handoff must NOT touch transferred windows.
        wheel.dismiss(animated: false, restorePreviousFront: false)
        XCTAssertEqual(settingsWin.orderBackCalls, 0)
        XCTAssertEqual(settingsWin.orderFrontCalls, 0)
        XCTAssertEqual(studioWin.orderBackCalls, 0)
        XCTAssertEqual(studioWin.orderFrontCalls, 0)

        // Committing from ALL restores each transferred window exactly once via orderBack.
        grid.dismiss(animated: false, restoreHiddenWindows: false)
        XCTAssertTrue(grid.hiddenForSummon.isEmpty)
        XCTAssertEqual(settingsWin.orderBackCalls, 1)
        XCTAssertEqual(settingsWin.orderFrontCalls, 0)
        XCTAssertEqual(studioWin.orderBackCalls, 1)
        XCTAssertEqual(studioWin.orderFrontCalls, 0)
    }

    func test_bidirectionalHiddenWindowHandoff_wheelToGridToWheel_avoidsPrematureOrderBackAndRestoresOnce() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let wheel = HaloWindow(state: state)
        let grid = HaloGridWindow(state: state)

        // Cancel path after Wheel → ALL → Wheel round-trip:
        let settingsWin = makeSpyWindow()
        let studioWin = makeSpyWindow()
        wheel.mergeHiddenForSummon([settingsWin])

        // 1. enter() (Wheel → ALL)
        grid.mergeHiddenForSummon(wheel.takeHiddenForSummon())
        grid.mergeHiddenForSummon([studioWin])
        XCTAssertTrue(wheel.hiddenForSummon.isEmpty)
        XCTAssertEqual(grid.hiddenForSummon.count, 2)

        // 2. leave() (ALL → Wheel): hand back before gridWindow.dismiss so zero
        // premature orderBack fires while the Wheel stays open.
        wheel.mergeHiddenForSummon(grid.takeHiddenForSummon())
        grid.dismiss(animated: false, restoreHiddenWindows: false)
        XCTAssertTrue(grid.hiddenForSummon.isEmpty)
        XCTAssertEqual(wheel.hiddenForSummon.count, 2)
        XCTAssertEqual(settingsWin.orderBackCalls, 0)
        XCTAssertEqual(settingsWin.orderFrontCalls, 0)
        XCTAssertEqual(studioWin.orderBackCalls, 0)
        XCTAssertEqual(studioWin.orderFrontCalls, 0)

        // 3. Subsequent Esc cancel on the Wheel restores both windows to front once.
        wheel.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertTrue(wheel.hiddenForSummon.isEmpty)
        XCTAssertEqual(settingsWin.orderFrontCalls, 1)
        XCTAssertEqual(settingsWin.orderBackCalls, 0)
        XCTAssertEqual(studioWin.orderFrontCalls, 1)
        XCTAssertEqual(studioWin.orderBackCalls, 0)

        // Commit path after Wheel → ALL → Wheel round-trip:
        let practiceWin = makeSpyWindow()
        wheel.mergeHiddenForSummon([practiceWin])
        grid.mergeHiddenForSummon(wheel.takeHiddenForSummon())
        wheel.mergeHiddenForSummon(grid.takeHiddenForSummon())
        grid.dismiss(animated: false, restoreHiddenWindows: false)
        XCTAssertEqual(practiceWin.orderBackCalls, 0)
        XCTAssertEqual(practiceWin.orderFrontCalls, 0)

        wheel.dismiss(animated: false, restorePreviousFront: false)
        XCTAssertTrue(wheel.hiddenForSummon.isEmpty)
        XCTAssertEqual(practiceWin.orderBackCalls, 1)
        XCTAssertEqual(practiceWin.orderFrontCalls, 0)
    }

    func test_dismissForWheelResummon_handoffPreventsFlashAndDeduplicatesOnResummon() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let wheel = HaloWindow(state: state)
        let grid = HaloGridWindow(state: state)

        let settingsWin = makeSpyWindow()
        let practiceWin = makeSpyWindow()
        wheel.mergeHiddenForSummon([settingsWin])

        // Wheel → ALL
        grid.mergeHiddenForSummon(wheel.takeHiddenForSummon())
        XCTAssertTrue(wheel.hiddenForSummon.isEmpty)

        // dismissForWheelResummon(): hand back to Wheel before dismissing ALL.
        wheel.mergeHiddenForSummon(grid.takeHiddenForSummon())
        grid.dismiss(animated: false, restoreHiddenWindows: false)
        XCTAssertTrue(grid.hiddenForSummon.isEmpty)
        XCTAssertEqual(settingsWin.orderBackCalls, 0)
        XCTAssertEqual(settingsWin.orderFrontCalls, 0)

        // Simulated wheel.summon() merging another newly visible window + duplicate.
        wheel.mergeHiddenForSummon([settingsWin, practiceWin])
        XCTAssertEqual(wheel.hiddenForSummon.count, 2)

        // Final commit on Wheel restores each window via orderBack exactly once.
        wheel.dismiss(animated: false, restorePreviousFront: false)
        XCTAssertTrue(wheel.hiddenForSummon.isEmpty)
        XCTAssertEqual(settingsWin.orderBackCalls, 1)
        XCTAssertEqual(settingsWin.orderFrontCalls, 0)
        XCTAssertEqual(practiceWin.orderBackCalls, 1)
        XCTAssertEqual(practiceWin.orderFrontCalls, 0)
    }

    func test_gridCancelAfterWheelHandoff_restoresHiddenWindowsToFrontExactlyOnce() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let wheel = HaloWindow(state: state)
        let grid = HaloGridWindow(state: state)

        let settingsWin = makeSpyWindow()
        let studioWin = makeSpyWindow()
        wheel.mergeHiddenForSummon([settingsWin, studioWin])

        // enter() transfers ownership to grid.
        grid.mergeHiddenForSummon(wheel.takeHiddenForSummon())
        XCTAssertTrue(wheel.hiddenForSummon.isEmpty)
        XCTAssertEqual(grid.hiddenForSummon.count, 2)

        // cancel() dismisses grid with restoreHiddenWindows: true, then dismisses wheel
        // with restorePreviousFront: true — each window must orderFront once and never orderBack.
        grid.dismiss(animated: false, restoreHiddenWindows: true)
        wheel.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertTrue(grid.hiddenForSummon.isEmpty)
        XCTAssertTrue(wheel.hiddenForSummon.isEmpty)
        XCTAssertEqual(settingsWin.orderFrontCalls, 1)
        XCTAssertEqual(settingsWin.orderBackCalls, 0)
        XCTAssertEqual(studioWin.orderFrontCalls, 1)
        XCTAssertEqual(studioWin.orderBackCalls, 0)
    }

    // MARK: - Fallback previousFrontApp restoration on commit/launch failure

    private final class SpyRunningApplication: NSRunningApplication, @unchecked Sendable {
        var simulatedTerminated = false
        var simulatedActivateResult = true
        var activateCalls = 0

        override var isTerminated: Bool { simulatedTerminated }

        override func activate(options: NSApplication.ActivationOptions = []) -> Bool {
            activateCalls += 1
            return simulatedActivateResult
        }
    }

    func test_shouldRestoreFallbackFrontApp_enforcesAllGuards() {
        XCTAssertTrue(
            HaloWindow.shouldRestoreFallbackFrontApp(
                isLauncherHidden: true,
                isGridMode: false,
                targetTerminated: false,
                requireHaloActive: false,
                haloIsActive: false
            )
        )
        XCTAssertTrue(
            HaloWindow.shouldRestoreFallbackFrontApp(
                isLauncherHidden: true,
                isGridMode: false,
                targetTerminated: false,
                requireHaloActive: true,
                haloIsActive: true
            )
        )
        // Must not restore if launcher re-summoned (not hidden).
        XCTAssertFalse(
            HaloWindow.shouldRestoreFallbackFrontApp(
                isLauncherHidden: false,
                isGridMode: false,
                targetTerminated: false,
                requireHaloActive: false,
                haloIsActive: true
            )
        )
        // Must not restore over active ALL grid.
        XCTAssertFalse(
            HaloWindow.shouldRestoreFallbackFrontApp(
                isLauncherHidden: true,
                isGridMode: true,
                targetTerminated: false,
                requireHaloActive: false,
                haloIsActive: true
            )
        )
        // Must not restore a terminated target app.
        XCTAssertFalse(
            HaloWindow.shouldRestoreFallbackFrontApp(
                isLauncherHidden: true,
                isGridMode: false,
                targetTerminated: true,
                requireHaloActive: false,
                haloIsActive: true
            )
        )
        // Async failure paths (e.g. AX window raise) must not steal focus if user switched elsewhere.
        XCTAssertFalse(
            HaloWindow.shouldRestoreFallbackFrontApp(
                isLauncherHidden: true,
                isGridMode: false,
                targetTerminated: false,
                requireHaloActive: true,
                haloIsActive: false
            )
        )
        // Must not restore when a Halo secondary window (Settings / Studio / Practice / PinPicker / Welcome)
        // is visible, regardless of `requireHaloActive`.
        XCTAssertFalse(
            HaloWindow.shouldRestoreFallbackFrontApp(
                isLauncherHidden: true,
                isGridMode: false,
                targetTerminated: false,
                requireHaloActive: true,
                haloIsActive: true,
                hasVisibleSecondaryWindow: true
            )
        )
        XCTAssertFalse(
            HaloWindow.shouldRestoreFallbackFrontApp(
                isLauncherHidden: true,
                isGridMode: false,
                targetTerminated: false,
                requireHaloActive: false,
                haloIsActive: false,
                hasVisibleSecondaryWindow: true
            )
        )
        // Explicit `hasVisibleSecondaryWindow: false` preserves restoration behavior.
        XCTAssertTrue(
            HaloWindow.shouldRestoreFallbackFrontApp(
                isLauncherHidden: true,
                isGridMode: false,
                targetTerminated: false,
                requireHaloActive: true,
                haloIsActive: true,
                hasVisibleSecondaryWindow: false
            )
        )
        XCTAssertTrue(
            HaloWindow.shouldRestoreFallbackFrontApp(
                isLauncherHidden: true,
                isGridMode: false,
                targetTerminated: false,
                requireHaloActive: false,
                haloIsActive: false,
                hasVisibleSecondaryWindow: false
            )
        )
    }

    func test_dismiss_returnsCapturedPreviousFrontAppOnlyWhenDeferredAndVisible() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let window = HaloWindow(state: state)

        // Commit path (restorePreviousFront: false) returns captured app and clears storage.
        let spyCommit = SpyRunningApplication()
        state.phase = .committing(0)
        window.previousFrontApp = spyCommit
        let fallback = window.dismiss(animated: false, restorePreviousFront: false)
        XCTAssertTrue(fallback === spyCommit)
        XCTAssertNil(window.previousFrontApp)
        XCTAssertEqual(spyCommit.activateCalls, 0)

        // A second dismiss while already hidden returns nil.
        XCTAssertNil(window.dismiss(animated: false, restorePreviousFront: false))

        // Cancel path (restorePreviousFront: true) activates immediately and returns nil.
        let spyCancel = SpyRunningApplication()
        state.phase = .idle
        window.previousFrontApp = spyCancel
        let cancelFallback = window.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertNil(cancelFallback)
        XCTAssertNil(window.previousFrontApp)
        XCTAssertEqual(spyCancel.activateCalls, 1)

        // Dismiss while already hidden clears any stale previousFrontApp and returns nil.
        let spyStale = SpyRunningApplication()
        state.phase = .hidden
        window.previousFrontApp = spyStale
        XCTAssertNil(window.dismiss(animated: false, restorePreviousFront: false))
        XCTAssertNil(window.previousFrontApp)
        XCTAssertEqual(spyStale.activateCalls, 0)
    }

    func test_restoreFallbackFrontApp_activatesOnlyWhenGuardsPass() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let window = HaloWindow(state: state)
        let spy = SpyRunningApplication()

        // Hidden, non-grid, live target → restores.
        state.phase = .hidden
        state.isGridMode = false
        window.restoreFallbackFrontApp(spy)
        XCTAssertEqual(spy.activateCalls, 1)

        // Terminated target → skipped.
        spy.simulatedTerminated = true
        window.restoreFallbackFrontApp(spy)
        XCTAssertEqual(spy.activateCalls, 1)
        spy.simulatedTerminated = false

        // Launcher visible → skipped.
        state.phase = .idle
        window.restoreFallbackFrontApp(spy)
        XCTAssertEqual(spy.activateCalls, 1)
        state.phase = .hidden

        // Grid active (via parameter or state) → skipped.
        window.restoreFallbackFrontApp(spy, isGridMode: true)
        XCTAssertEqual(spy.activateCalls, 1)
        state.isGridMode = true
        window.restoreFallbackFrontApp(spy)
        XCTAssertEqual(spy.activateCalls, 1)
        state.isGridMode = false

        // Nil app → safe no-op.
        window.restoreFallbackFrontApp(nil)
        XCTAssertEqual(spy.activateCalls, 1)

        // Visible Halo secondary window → skipped so fallback focus restoration
        // never shoves Settings / Studio / Practice / PinPicker / Welcome behind another app.
        let secondaryWindow = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 220, height: 140),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        secondaryWindow.isReleasedWhenClosed = false
        defer {
            secondaryWindow.orderOut(nil)
            secondaryWindow.close()
        }
        secondaryWindow.orderBack(nil)
        XCTAssertTrue(secondaryWindow.isVisible)
        window.restoreFallbackFrontApp(spy)
        XCTAssertEqual(spy.activateCalls, 1)

        // Closing the secondary window allows fallback restoration again.
        secondaryWindow.orderOut(nil)
        XCTAssertFalse(secondaryWindow.isVisible)
        window.restoreFallbackFrontApp(spy)
        XCTAssertEqual(spy.activateCalls, 2)
    }

    // MARK: - visibleCanvasBounds non-finite & valid math guards

    func test_visibleCanvasBounds_rejectsNullInfiniteNonFiniteAndNonPositiveInputs() {
        let validScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let validPanel = CGRect(x: -100, y: 200, width: 600, height: 600)

        let invalidRects: [CGRect] = [
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: 0, width: 500, height: 500),
            CGRect(x: 0, y: CGFloat.nan, width: 500, height: 500),
            CGRect(x: 0, y: 0, width: CGFloat.nan, height: 500),
            CGRect(x: 0, y: 0, width: 500, height: CGFloat.nan),
            CGRect(x: CGFloat.infinity, y: 0, width: 500, height: 500),
            CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 500),
            CGRect(x: 0, y: 0, width: 0, height: 500),
            CGRect(x: 0, y: 0, width: 500, height: 0),
            CGRect(x: 0, y: 0, width: -10, height: 500),
            CGRect(x: 0, y: 0, width: 500, height: -10),
        ]
        for badRect in invalidRects {
            XCTAssertNil(
                HaloWindow.visibleCanvasBounds(
                    visibleFrame: badRect,
                    panelFrame: validPanel,
                    wheelScale: 1,
                    canvasDiameter: 600
                ),
                "expected nil for bad visibleFrame \(badRect)"
            )
            XCTAssertNil(
                HaloWindow.visibleCanvasBounds(
                    visibleFrame: validScreen,
                    panelFrame: badRect,
                    wheelScale: 1,
                    canvasDiameter: 600
                ),
                "expected nil for bad panelFrame \(badRect)"
            )
        }

        let invalidScalars: [CGFloat] = [0, -0.5, -100, .nan, .infinity, -.infinity]
        for badScale in invalidScalars {
            XCTAssertNil(
                HaloWindow.visibleCanvasBounds(
                    visibleFrame: validScreen,
                    panelFrame: validPanel,
                    wheelScale: badScale,
                    canvasDiameter: 600
                ),
                "expected nil for bad wheelScale \(badScale)"
            )
        }
        for badDiameter in invalidScalars {
            XCTAssertNil(
                HaloWindow.visibleCanvasBounds(
                    visibleFrame: validScreen,
                    panelFrame: validPanel,
                    wheelScale: 1,
                    canvasDiameter: badDiameter
                ),
                "expected nil for bad canvasDiameter \(badDiameter)"
            )
        }
    }

    func test_visibleCanvasBounds_preservesExactMathOnValidInputs() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

        // Entire canvas inside visibleFrame → nil.
        let centeredPanel = CGRect(x: 420, y: 150, width: 600, height: 600)
        XCTAssertNil(
            HaloWindow.visibleCanvasBounds(
                visibleFrame: screen,
                panelFrame: centeredPanel,
                wheelScale: 1,
                canvasDiameter: 600
            )
        )

        // Entire canvas outside visibleFrame → nil.
        let offscreenPanel = CGRect(x: 2000, y: 2000, width: 600, height: 600)
        XCTAssertNil(
            HaloWindow.visibleCanvasBounds(
                visibleFrame: screen,
                panelFrame: offscreenPanel,
                wheelScale: 1,
                canvasDiameter: 600
            )
        )

        // Clipped on left and top edges with scale = 2.0:
        // panel mid = (200, 700), canvas = [-300, 300] x [-300, 300]
        // minX = (0 - 200) / 2 = -100, maxX = (1440 - 200) / 2 = 620 -> clamped to [-100, 300] (width 400)
        // minY = (700 - 900) / 2 = -100, maxY = (700 - 0) / 2 = 350 -> clamped to [-100, 300] (height 400)
        let clippedPanel = CGRect(x: -400, y: 100, width: 1200, height: 1200)
        let bounds = try XCTUnwrap(
            HaloWindow.visibleCanvasBounds(
                visibleFrame: screen,
                panelFrame: clippedPanel,
                wheelScale: 2,
                canvasDiameter: 600
            )
        )
        XCTAssertEqual(bounds.origin.x, -100, accuracy: 0.001)
        XCTAssertEqual(bounds.origin.y, -100, accuracy: 0.001)
        XCTAssertEqual(bounds.size.width, 400, accuracy: 0.001)
        XCTAssertEqual(bounds.size.height, 400, accuracy: 0.001)
    }

    // MARK: - macOS 13 summon window filter (F3)

    private final class StubSheetWindow: NSWindow {
        var stubSheetParent: NSWindow?
        override var sheetParent: NSWindow? { stubSheetParent }
    }

    func test_windowsToHideForSummon_includesOnlyVisibleNormalTitledTopLevelWindows() {
        ensureHeadlessAppKit()
        let offscreen = NSRect(x: -10000, y: -10000, width: 220, height: 140)

        let normalWindow = NSWindow(
            contentRect: offscreen,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let secondNormalWindow = NSWindow(
            contentRect: offscreen,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let hiddenWindow = NSWindow(
            contentRect: offscreen,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let panelWindow = NSPanel(
            contentRect: offscreen,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let statusBarWindow = NSWindow(
            contentRect: offscreen,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        statusBarWindow.level = .statusBar

        let borderlessNormalWindow = NSWindow(
            contentRect: offscreen,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let floatingWindow = NSWindow(
            contentRect: offscreen,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        floatingWindow.level = .floating

        let childWindow = NSWindow(
            contentRect: offscreen,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let sheetWindow = StubSheetWindow(
            contentRect: offscreen,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        sheetWindow.stubSheetParent = normalWindow

        let allWindows: [NSWindow] = [
            normalWindow,
            hiddenWindow,
            panelWindow,
            statusBarWindow,
            borderlessNormalWindow,
            floatingWindow,
            childWindow,
            sheetWindow,
            secondNormalWindow
        ]
        for win in allWindows {
            win.isReleasedWhenClosed = false
        }
        defer {
            normalWindow.removeChildWindow(childWindow)
            sheetWindow.stubSheetParent = nil
            for win in allWindows {
                win.orderOut(nil)
                win.close()
            }
        }

        normalWindow.orderBack(nil)
        secondNormalWindow.orderBack(nil)
        panelWindow.orderBack(nil)
        statusBarWindow.orderBack(nil)
        borderlessNormalWindow.orderBack(nil)
        floatingWindow.orderBack(nil)
        normalWindow.addChildWindow(childWindow, ordered: .above)
        childWindow.orderBack(nil)
        sheetWindow.orderBack(nil)

        XCTAssertTrue(normalWindow.isVisible)
        XCTAssertTrue(secondNormalWindow.isVisible)
        XCTAssertFalse(hiddenWindow.isVisible)
        XCTAssertTrue(panelWindow.isVisible)
        XCTAssertTrue(statusBarWindow.isVisible)
        XCTAssertTrue(borderlessNormalWindow.isVisible)
        XCTAssertTrue(floatingWindow.isVisible)
        XCTAssertTrue(childWindow.isVisible)
        XCTAssertTrue(childWindow.parent === normalWindow)
        XCTAssertTrue(sheetWindow.isVisible)
        XCTAssertTrue(sheetWindow.sheetParent === normalWindow)

        let filtered = HaloWindow.windowsToHideForSummon(from: allWindows)
        XCTAssertEqual(filtered.count, 2)
        XCTAssertTrue(filtered[0] === normalWindow)
        XCTAssertTrue(filtered[1] === secondNormalWindow)
    }

    // MARK: - Ripple lifecycle & non-lazy teardown (F3)

    func test_cancelRipple_doesNotLazilyAllocateRipplePanel() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let window = HaloWindow(state: state)

        XCTAssertFalse(window.hasAllocatedRipplePanel)
        XCTAssertFalse(window.hasActiveRippleDismissTask)

        window.cancelRipple()
        XCTAssertFalse(window.hasAllocatedRipplePanel, "cancelRipple must not lazily instantiate ripplePanel")
        XCTAssertFalse(window.hasActiveRippleDismissTask)

        window.dismiss(animated: false)
        XCTAssertFalse(window.hasAllocatedRipplePanel, "non-animated dismiss must not lazily instantiate ripplePanel")
        XCTAssertFalse(window.hasActiveRippleDismissTask)
    }

    func test_dismissNonAnimated_immediatelyOrdersOutActiveRippleAndCancelsTask() {
        ensureHeadlessAppKit()
        let state = HaloState()
        state.artwork.theme.ripple = true
        let window = HaloWindow(state: state)
        window.reduceMotionOverride = false
        window.reduceTransparencyOverride = false
        addTeardownBlock { window.dismiss(animated: false) }

        let color = IdentityColor(lightness: 0.62, chroma: 0.20, hue: 220)
        window.fireRipple(color: color)
        XCTAssertTrue(window.hasAllocatedRipplePanel)
        XCTAssertTrue(window.ripplePanel.isVisible)
        XCTAssertTrue(window.hasActiveRippleDismissTask)

        window.dismiss(animated: false)
        XCTAssertFalse(window.ripplePanel.isVisible, "dismiss(animated: false) must immediately order out active ripple")
        XCTAssertFalse(window.hasActiveRippleDismissTask, "dismiss(animated: false) must cancel rippleDismissTask")
    }

    func test_summon_clearsActiveRipple() throws {
        ensureHeadlessAppKit()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            throw XCTSkip("No screen available for HaloWindow.summon test")
        }
        let priorVirtualPointer = ProcessInfo.processInfo.environment["HALO_VIRTUAL_POINTER"]
        setenv("HALO_VIRTUAL_POINTER", "1", 1)
        defer {
            if let priorVirtualPointer {
                setenv("HALO_VIRTUAL_POINTER", priorVirtualPointer, 1)
            } else {
                unsetenv("HALO_VIRTUAL_POINTER")
            }
        }

        let state = HaloState()
        state.artwork.theme.ripple = true
        let window = HaloWindow(state: state)
        window.reduceMotionOverride = false
        window.reduceTransparencyOverride = false
        addTeardownBlock { window.dismiss(animated: false) }

        let color = IdentityColor(lightness: 0.62, chroma: 0.20, hue: 220)
        window.fireRipple(color: color)
        XCTAssertTrue(window.ripplePanel.isVisible)
        XCTAssertTrue(window.hasActiveRippleDismissTask)

        let anchor = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        window.summon(at: anchor)
        XCTAssertFalse(window.ripplePanel.isVisible, "summon must immediately clear any active ripple")
        XCTAssertFalse(window.hasActiveRippleDismissTask, "summon must cancel any pending rippleDismissTask")
    }

    func test_fireRipple_staysVisibleAcrossAnimatedDismiss_andReusesSinglePanel() {
        ensureHeadlessAppKit()
        let state = HaloState()
        state.artwork.theme.ripple = true
        state.phase = .committing(0)
        let window = HaloWindow(state: state)
        window.reduceMotionOverride = false
        window.reduceTransparencyOverride = false
        addTeardownBlock { window.dismiss(animated: false) }

        let color = IdentityColor(lightness: 0.62, chroma: 0.20, hue: 24)
        window.fireRipple(color: color)
        let firstPanel = window.ripplePanel
        XCTAssertTrue(firstPanel.isVisible)
        XCTAssertTrue(window.hasActiveRippleDismissTask)

        // Normal commit path calls dismiss(animated: true) right after fireRipple;
        // the ripple must stay visible and its dismiss task must remain armed.
        window.dismiss(animated: true, restorePreviousFront: false)
        XCTAssertTrue(firstPanel.isVisible, "dismiss(animated: true) must preserve an active commit ripple")
        XCTAssertTrue(window.hasActiveRippleDismissTask, "dismiss(animated: true) must not cancel rippleDismissTask")

        // A second fireRipple reuses the exact same ripplePanel instance.
        window.fireRipple(color: IdentityColor(lightness: 0.62, chroma: 0.20, hue: 240))
        XCTAssertTrue(window.ripplePanel === firstPanel, "subsequent ripples must reuse one ripple panel")
        XCTAssertTrue(firstPanel.isVisible)
        XCTAssertTrue(window.hasActiveRippleDismissTask)

        // Non-animated teardown cleans it up deterministically.
        window.dismiss(animated: false)
        XCTAssertFalse(firstPanel.isVisible)
        XCTAssertFalse(window.hasActiveRippleDismissTask)
    }

    // MARK: - Activation yield when fallback frontmost app cannot be restored (F4)

    func test_shouldYieldActivationAfterRestoreFallback_exhaustiveTruthTable() {
        var checkedCount = 0
        var trueCount = 0
        for isLauncherHidden in [false, true] {
            for isGridMode in [false, true] {
                for haloIsActive in [false, true] {
                    for hasVisibleSecondaryWindow in [false, true] {
                        for didActivateTarget in [false, true] {
                            checkedCount += 1
                            let expected = isLauncherHidden
                                && !isGridMode
                                && haloIsActive
                                && !hasVisibleSecondaryWindow
                                && !didActivateTarget
                            if expected { trueCount += 1 }
                            XCTAssertEqual(
                                HaloWindow.shouldYieldActivationAfterRestoreFallback(
                                    isLauncherHidden: isLauncherHidden,
                                    isGridMode: isGridMode,
                                    haloIsActive: haloIsActive,
                                    hasVisibleSecondaryWindow: hasVisibleSecondaryWindow,
                                    didActivateTarget: didActivateTarget
                                ),
                                expected,
                                "mismatch for hidden=\(isLauncherHidden) grid=\(isGridMode) active=\(haloIsActive) secondary=\(hasVisibleSecondaryWindow) activated=\(didActivateTarget)"
                            )
                        }
                    }
                }
            }
        }
        XCTAssertEqual(checkedCount, 32)
        XCTAssertEqual(trueCount, 1)
    }

    func test_dismissRestorePreviousFront_yieldsActivationOnlyWhenFallbackUnavailableAndGuardsPass() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let window = HaloWindow(state: state)
        window.isHaloActiveOverride = true
        var yieldCount = 0
        window.yieldActivation = { yieldCount += 1 }

        // 1. Nil previousFrontApp on cancel yields activation.
        state.phase = .idle
        state.isGridMode = false
        window.previousFrontApp = nil
        window.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertEqual(yieldCount, 1)

        // 2. Terminated previousFrontApp on cancel skips activate() and yields activation.
        let terminatedApp = SpyRunningApplication()
        terminatedApp.simulatedTerminated = true
        state.phase = .idle
        window.previousFrontApp = terminatedApp
        window.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertEqual(terminatedApp.activateCalls, 0)
        XCTAssertEqual(yieldCount, 2)

        // 3. Target refusing activation (`activate() == false`) yields activation.
        let refusingApp = SpyRunningApplication()
        refusingApp.simulatedActivateResult = false
        state.phase = .idle
        window.previousFrontApp = refusingApp
        window.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertEqual(refusingApp.activateCalls, 1)
        XCTAssertEqual(yieldCount, 3)

        // 4. Live target activating cleanly does NOT yield.
        let liveApp = SpyRunningApplication()
        state.phase = .idle
        window.previousFrontApp = liveApp
        window.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertEqual(liveApp.activateCalls, 1)
        XCTAssertEqual(yieldCount, 3)

        // 5. GridModeController.cancel() sets `state.phase = .hidden` BEFORE calling
        // `wheel.dismiss(animated: false, restorePreviousFront: true)`: must still yield
        // when the pre-summon app was quit via ⌘Q in ALL.
        let quitInAllApp = SpyRunningApplication()
        quitInAllApp.simulatedTerminated = true
        state.phase = .hidden
        state.isGridMode = false
        window.previousFrontApp = quitInAllApp
        window.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertEqual(quitInAllApp.activateCalls, 0)
        XCTAssertEqual(yieldCount, 4)

        // 6. Commit path (`restorePreviousFront: false`) never yields activation.
        state.phase = .committing(0)
        window.previousFrontApp = nil
        window.dismiss(animated: false, restorePreviousFront: false)
        XCTAssertEqual(yieldCount, 4)

        // 7. Inactive Halo (`isHaloActiveOverride == false`) never yields.
        window.isHaloActiveOverride = false
        state.phase = .idle
        window.previousFrontApp = nil
        window.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertEqual(yieldCount, 4)
        window.isHaloActiveOverride = true

        // 8. Active ALL grid (`state.isGridMode == true`) never yields.
        state.phase = .idle
        state.isGridMode = true
        window.previousFrontApp = nil
        window.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertEqual(yieldCount, 4)
        state.isGridMode = false

        // 9. Visible Halo secondary window suppresses yield; closing it re-enables yield.
        let secondaryWindow = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 220, height: 140),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        secondaryWindow.isReleasedWhenClosed = false
        defer {
            secondaryWindow.orderOut(nil)
            secondaryWindow.close()
        }
        secondaryWindow.orderBack(nil)
        XCTAssertTrue(secondaryWindow.isVisible)

        state.phase = .idle
        window.previousFrontApp = nil
        window.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertEqual(yieldCount, 4)

        secondaryWindow.orderOut(nil)
        XCTAssertFalse(secondaryWindow.isVisible)
        state.phase = .idle
        window.previousFrontApp = nil
        window.dismiss(animated: false, restorePreviousFront: true)
        XCTAssertEqual(yieldCount, 5)
    }

    func test_restoreFallbackFrontApp_yieldsActivationOnNilTerminatedOrFailedActivateAndRespectsGuards() {
        ensureHeadlessAppKit()
        let state = HaloState()
        let window = HaloWindow(state: state)
        window.isHaloActiveOverride = true
        var yieldCount = 0
        window.yieldActivation = { yieldCount += 1 }
        state.phase = .hidden
        state.isGridMode = false

        // 1. Nil fallback yields when Halo is active and hidden with no secondary window.
        window.restoreFallbackFrontApp(nil, requireHaloActive: true)
        XCTAssertEqual(yieldCount, 1)

        // 2. Terminated fallback skips activate() and yields.
        let terminatedApp = SpyRunningApplication()
        terminatedApp.simulatedTerminated = true
        window.restoreFallbackFrontApp(terminatedApp, requireHaloActive: true)
        XCTAssertEqual(terminatedApp.activateCalls, 0)
        XCTAssertEqual(yieldCount, 2)

        // 3. Fallback whose activate() returns false yields.
        let refusingApp = SpyRunningApplication()
        refusingApp.simulatedActivateResult = false
        window.restoreFallbackFrontApp(refusingApp, requireHaloActive: true)
        XCTAssertEqual(refusingApp.activateCalls, 1)
        XCTAssertEqual(yieldCount, 3)

        // 4. Fallback whose activate() succeeds does NOT yield.
        let liveApp = SpyRunningApplication()
        window.restoreFallbackFrontApp(liveApp, requireHaloActive: true)
        XCTAssertEqual(liveApp.activateCalls, 1)
        XCTAssertEqual(yieldCount, 3)

        // 5. Launcher visible suppresses both activate and yield.
        state.phase = .idle
        window.restoreFallbackFrontApp(nil, requireHaloActive: true)
        window.restoreFallbackFrontApp(refusingApp, requireHaloActive: true)
        XCTAssertEqual(refusingApp.activateCalls, 1)
        XCTAssertEqual(yieldCount, 3)
        state.phase = .hidden

        // 6. Active grid mode (parameter or state) suppresses both activate and yield.
        window.restoreFallbackFrontApp(nil, isGridMode: true, requireHaloActive: true)
        state.isGridMode = true
        window.restoreFallbackFrontApp(nil, requireHaloActive: true)
        XCTAssertEqual(yieldCount, 3)
        state.isGridMode = false

        // 7. Halo inactive suppresses yield (and suppresses activate when requireHaloActive is true).
        window.isHaloActiveOverride = false
        window.restoreFallbackFrontApp(nil, requireHaloActive: false)
        window.restoreFallbackFrontApp(terminatedApp, requireHaloActive: false)
        window.restoreFallbackFrontApp(refusingApp, requireHaloActive: true)
        XCTAssertEqual(refusingApp.activateCalls, 1)
        XCTAssertEqual(yieldCount, 3)
        window.restoreFallbackFrontApp(refusingApp, requireHaloActive: false)
        XCTAssertEqual(refusingApp.activateCalls, 2)
        XCTAssertEqual(yieldCount, 3)
        window.isHaloActiveOverride = true

        // 8. Visible secondary window suppresses yield; closing it re-enables yield.
        let secondaryWindow = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 220, height: 140),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        secondaryWindow.isReleasedWhenClosed = false
        defer {
            secondaryWindow.orderOut(nil)
            secondaryWindow.close()
        }
        secondaryWindow.orderBack(nil)
        XCTAssertTrue(secondaryWindow.isVisible)

        window.restoreFallbackFrontApp(nil, requireHaloActive: true)
        window.restoreFallbackFrontApp(terminatedApp, requireHaloActive: true)
        window.restoreFallbackFrontApp(refusingApp, requireHaloActive: true)
        XCTAssertEqual(refusingApp.activateCalls, 2)
        XCTAssertEqual(yieldCount, 3)

        secondaryWindow.orderOut(nil)
        XCTAssertFalse(secondaryWindow.isVisible)
        window.restoreFallbackFrontApp(nil, requireHaloActive: true)
        XCTAssertEqual(yieldCount, 4)
    }
}
