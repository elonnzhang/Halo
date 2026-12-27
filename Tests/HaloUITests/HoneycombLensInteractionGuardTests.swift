import AppKit
import XCTest
import CoreGraphics
import Foundation
@testable import HaloUI

@MainActor
final class HoneycombLensInteractionGuardTests: XCTestCase {
    private let viewSize = CGSize(width: 1440, height: 900)
    private let topSafeInset: CGFloat = 86

    private var viewportCenter: CGPoint {
        CGPoint(
            x: viewSize.width / 2,
            y: topSafeInset + (viewSize.height - topSafeInset) / 2
        )
    }

    private func makeGridState(appCount: Int = 19) -> GridState {
        let gridState = GridState()
        gridState.apps = (0..<appCount).map { i in
            GridState.GridApp(
                bundleID: "com.example.app\(i)",
                name: "App \(i)",
                url: URL(fileURLWithPath: "/Applications/App\(i).app")
            )
        }
        gridState.lens.sync(ids: gridState.filteredApps.map(\.bundleID), metrics: .scaled(1))
        return gridState
    }

    func test_lensCanHandleInteraction_truthTable() {
        XCTAssertTrue(HoneycombLensView.canHandleInteraction(active: true, committingBundleID: nil))
        XCTAssertFalse(HoneycombLensView.canHandleInteraction(active: false, committingBundleID: nil))
        XCTAssertFalse(HoneycombLensView.canHandleInteraction(active: true, committingBundleID: "com.example.app0"))
        XCTAssertFalse(HoneycombLensView.canHandleInteraction(active: false, committingBundleID: "com.example.app0"))
    }

    func test_chromeCanHandleInteraction_truthTable() {
        XCTAssertTrue(HoneycombGridView.canHandleChromeInteraction(isGridMode: true, committingBundleID: nil))
        XCTAssertFalse(HoneycombGridView.canHandleChromeInteraction(isGridMode: false, committingBundleID: nil))
        XCTAssertFalse(HoneycombGridView.canHandleChromeInteraction(isGridMode: true, committingBundleID: "com.example.app0"))
        XCTAssertFalse(HoneycombGridView.canHandleChromeInteraction(isGridMode: false, committingBundleID: "com.example.app0"))
    }

    func test_dragChangedAndEnded_blockedWhenInactiveOrCommitting_preventingCoastAndLaunch() {
        let gridState = makeGridState()
        let center = viewportCenter
        var commitCount = 0

        // Inactive (`active == false`): drag changed and ended are both no-ops.
        let initialAt = gridState.lens.at
        let initialRev = gridState.lens.inputRevision
        HoneycombLensView.handleDragChanged(to: center, gridState: gridState, active: false)
        HoneycombLensView.handleDragChanged(
            to: CGPoint(x: center.x + 120, y: center.y + 40),
            gridState: gridState,
            active: false
        )
        XCTAssertFalse(gridState.lens.isDragging)
        XCTAssertEqual(gridState.lens.at, initialAt)
        XCTAssertEqual(gridState.lens.inputRevision, initialRev)

        HoneycombLensView.handleDragEnded(
            at: center,
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: false,
            onCommit: { commitCount += 1 }
        )
        XCTAssertFalse(gridState.lens.needsDisplayTick)
        XCTAssertEqual(commitCount, 0)

        // Trailing `onEnded` after a live drag was interrupted by dismiss (`active == false`)
        // must never invoke `endDrag()` / restart coasting physics or launch.
        HoneycombLensView.handleDragChanged(to: center, gridState: gridState, active: true)
        HoneycombLensView.handleDragChanged(
            to: CGPoint(x: center.x + 140, y: center.y),
            gridState: gridState,
            active: true
        )
        XCTAssertTrue(gridState.lens.isDragging)
        XCTAssertFalse(gridState.lens.needsDisplayTick)

        HoneycombLensView.handleDragEnded(
            at: CGPoint(x: center.x + 140, y: center.y),
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: false,
            onCommit: { commitCount += 1 }
        )
        XCTAssertFalse(gridState.lens.needsDisplayTick, "Inactive drag end must not restart coasting physics")
        XCTAssertEqual(commitCount, 0)

        // Committing (`committingBundleID != nil`): drag changed and ended are both blocked.
        gridState.lens.stop()
        gridState.committingBundleID = "com.example.app1"
        let atBeforeCommitDrag = gridState.lens.at
        HoneycombLensView.handleDragChanged(to: center, gridState: gridState, active: true)
        HoneycombLensView.handleDragChanged(
            to: CGPoint(x: center.x + 80, y: center.y),
            gridState: gridState,
            active: true
        )
        XCTAssertFalse(gridState.lens.isDragging)
        XCTAssertEqual(gridState.lens.at, atBeforeCommitDrag)

        HoneycombLensView.handleDragEnded(
            at: center,
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: true,
            onCommit: { commitCount += 1 }
        )
        XCTAssertFalse(gridState.lens.needsDisplayTick)
        XCTAssertEqual(commitCount, 0)
    }

    func test_dragTap_launchesHitAppWhenActiveAndNotCommitting() {
        let gridState = makeGridState()
        let center = viewportCenter
        var commitCount = 0
        gridState.selectedBundleID = "com.example.app5"

        HoneycombLensView.handleDragChanged(to: center, gridState: gridState, active: true)
        HoneycombLensView.handleDragEnded(
            at: center,
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: true,
            onCommit: { commitCount += 1 }
        )

        XCTAssertEqual(gridState.selectedBundleID, "com.example.app0")
        XCTAssertEqual(commitCount, 1)
    }

    func test_launch_blockedWhenInactiveOrCommitting_allowedWhenActive() {
        let gridState = makeGridState()
        gridState.selectedBundleID = "com.example.app2"
        var commitCount = 0

        HoneycombLensView.handleLaunch(
            "com.example.app0",
            gridState: gridState,
            active: false,
            onCommit: { commitCount += 1 }
        )
        XCTAssertEqual(gridState.selectedBundleID, "com.example.app2")
        XCTAssertEqual(commitCount, 0)

        gridState.committingBundleID = "com.example.app2"
        HoneycombLensView.handleLaunch(
            "com.example.app0",
            gridState: gridState,
            active: true,
            onCommit: { commitCount += 1 }
        )
        XCTAssertEqual(gridState.selectedBundleID, "com.example.app2")
        XCTAssertEqual(commitCount, 0)

        gridState.committingBundleID = nil
        HoneycombLensView.handleLaunch(
            "com.example.app0",
            gridState: gridState,
            active: true,
            onCommit: { commitCount += 1 }
        )
        XCTAssertEqual(gridState.selectedBundleID, "com.example.app0")
        XCTAssertEqual(commitCount, 1)
    }

    func test_contextMenu_blockedWhenInactiveCommittingOrOpen_allowedWhenActive() {
        let gridState = makeGridState()
        let center = viewportCenter
        let screenPoint = CGPoint(x: 720, y: 450)
        gridState.selectedBundleID = "com.example.app3"
        var requested: [(bundleID: String, point: CGPoint)] = []
        gridState.onContextMenuRequest = { app, point in
            requested.append((app.bundleID, point))
        }

        // Inactive -> blocked
        HoneycombLensView.handleContextMenu(
            at: center,
            screenPoint: screenPoint,
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: false
        )
        XCTAssertTrue(requested.isEmpty)
        XCTAssertEqual(gridState.selectedBundleID, "com.example.app3")

        // Committing -> blocked
        gridState.committingBundleID = "com.example.app3"
        HoneycombLensView.handleContextMenu(
            at: center,
            screenPoint: screenPoint,
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: true
        )
        XCTAssertTrue(requested.isEmpty)
        XCTAssertEqual(gridState.selectedBundleID, "com.example.app3")

        // Already open -> blocked
        gridState.committingBundleID = nil
        gridState.isContextMenuOpen = true
        HoneycombLensView.handleContextMenu(
            at: center,
            screenPoint: screenPoint,
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: true
        )
        XCTAssertTrue(requested.isEmpty)

        // Active & idle -> allowed
        gridState.isContextMenuOpen = false
        HoneycombLensView.handleContextMenu(
            at: center,
            screenPoint: screenPoint,
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: true
        )
        XCTAssertEqual(requested.count, 1)
        XCTAssertEqual(requested.first?.bundleID, "com.example.app0")
        XCTAssertEqual(requested.first?.point, screenPoint)
        XCTAssertEqual(gridState.selectedBundleID, "com.example.app0")
    }

    func test_accessibilityActivate_blockedWhenInactiveOrCommitting_allowedWhenActive() {
        let gridState = makeGridState()
        var commitCount = 0

        HoneycombLensView.handleAccessibilityActivate(
            gridState: gridState,
            active: false,
            onCommit: { commitCount += 1 }
        )
        XCTAssertEqual(commitCount, 0)

        gridState.committingBundleID = "com.example.app0"
        HoneycombLensView.handleAccessibilityActivate(
            gridState: gridState,
            active: true,
            onCommit: { commitCount += 1 }
        )
        XCTAssertEqual(commitCount, 0)

        gridState.committingBundleID = nil
        HoneycombLensView.handleAccessibilityActivate(
            gridState: gridState,
            active: true,
            onCommit: { commitCount += 1 }
        )
        XCTAssertEqual(commitCount, 1)
    }

    func test_secondaryClickCatcher_matchesStandaloneControlPolicy() {
        typealias Catcher = SecondaryClickCatcher.CatcherView

        // Right-mouse events always count as secondary clicks.
        for type: NSEvent.EventType in [.rightMouseDown, .rightMouseUp, .rightMouseDragged] {
            XCTAssertTrue(Catcher.isSecondaryClick(type: type, modifierFlags: []))
            XCTAssertTrue(Catcher.isSecondaryClick(type: type, modifierFlags: [.command, .shift]))
        }

        // Plain ⌃+left-click (including with Caps Lock active) counts as a secondary click.
        XCTAssertTrue(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: .control))
        XCTAssertTrue(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: [.control, .capsLock]))

        // Modified ⌃ chords (⌘⌃, ⌥⌃, ⇧⌃, ⌘⌥⌃, ⌘⇧⌃, ⌥⇧⌃, ⌘⌥⇧⌃) must NOT trigger context menus.
        let rejectedChords: [NSEvent.ModifierFlags] = [
            [],
            .command,
            .option,
            .shift,
            [.command, .control],
            [.option, .control],
            [.shift, .control],
            [.command, .option, .control],
            [.command, .shift, .control],
            [.option, .shift, .control],
            [.command, .option, .shift, .control],
            [.command, .control, .capsLock],
        ]
        for flags in rejectedChords {
            XCTAssertFalse(
                Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: flags),
                "leftMouseDown with flags \(flags.rawValue) must not be treated as secondary click"
            )
        }

        // Non-click / release events are never secondary clicks even with ⌃ held.
        for otherType: NSEvent.EventType in [.leftMouseUp, .leftMouseDragged, .mouseMoved, .otherMouseDown] {
            XCTAssertFalse(Catcher.isSecondaryClick(type: otherType, modifierFlags: .control))
        }
    }
}
