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
}
