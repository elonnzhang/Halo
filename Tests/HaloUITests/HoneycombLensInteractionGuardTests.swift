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

    private func waitUntil(
        timeoutSeconds: TimeInterval = 1.6,
        condition: @MainActor () -> Bool
    ) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if condition() { return true }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        return condition()
    }

    func test_centreOn_whilePinchingInBoundsAndOverscrolled_settlesPinchAndRestoresHover() async throws {
        let anchor = CGSize(width: 180, height: -90)
        let expectedMaxPercent = Int((HoneycombLensGeometry.maxZoom * 100).rounded())
        let expectedMinPercent = Int((HoneycombLensGeometry.minZoom * 100).rounded())

        // 1. In-bounds active pinch interrupted by animated centre(on:) on another cell.
        let inBoundsState = makeGridState()
        let inBoundsLens = inBoundsState.lens
        inBoundsLens.reduceMotionOverride = false
        inBoundsLens.magnify(by: 0.25, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(inBoundsLens.isPinching)
        XCTAssertTrue(inBoundsLens.isMoving)
        XCTAssertTrue(inBoundsState.isPointerSelectionPaused)
        XCTAssertEqual(inBoundsLens.zoomBadgePercent, 125)
        let tasksBeforeInBounds = inBoundsLens._activeTasksForTests
        XCTAssertEqual(tasksBeforeInBounds.count, 1)
        XCTAssertFalse(tasksBeforeInBounds[0].isCancelled)

        let targetID = "com.example.app8"
        let targetIndex = try XCTUnwrap(inBoundsLens.ids.firstIndex(of: targetID))
        let targetCell = inBoundsLens.cells[targetIndex]
        inBoundsLens.centre(on: targetID)

        XCTAssertFalse(inBoundsLens.isPinching, "centre(on:) must clear active pinch so hover never sticks")
        XCTAssertEqual(inBoundsLens.zoomAnchorOffset, .zero)
        XCTAssertEqual(inBoundsLens.zoom, 1.25, accuracy: 0.0001)
        XCTAssertEqual(inBoundsLens.rawPinchZoom, 1.25, accuracy: 0.0001)
        XCTAssertNil(inBoundsLens.zoomTarget)
        XCTAssertTrue(tasksBeforeInBounds[0].isCancelled, "settling pinch must cancel stale zoomBadgeTask")
        let tasksAfterInBounds = inBoundsLens._activeTasksForTests
        XCTAssertEqual(tasksAfterInBounds.count, 1)
        XCTAssertFalse(tasksAfterInBounds[0].isCancelled, "settling pinch must arm fresh auto-fade zoomBadgeTask")

        for _ in 0..<240 { _ = inBoundsLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(inBoundsLens.at.x, targetCell.x, accuracy: 0.01)
        XCTAssertEqual(inBoundsLens.at.y, targetCell.y, accuracy: 0.01)
        XCTAssertFalse(inBoundsLens.isMoving)
        XCTAssertFalse(inBoundsState.isPointerSelectionPaused, "hover selection must resume once glide settles")

        let inBoundsBadgeHid = try await waitUntil { inBoundsLens.zoomBadgePercent == nil }
        XCTAssertTrue(inBoundsBadgeHid, "zoom badge must auto-fade after centre(on:) settles in-bounds pinch")
        inBoundsLens.stop()

        // 2. In-bounds active pinch interrupted by centre(on:) when already on the target cell.
        let sameCellState = makeGridState()
        let sameCellLens = sameCellState.lens
        sameCellLens.reduceMotionOverride = false
        sameCellLens.magnify(by: 0.25, phase: .began, anchorOffset: .zero)
        XCTAssertTrue(sameCellLens.isPinching)
        XCTAssertTrue(sameCellState.isPointerSelectionPaused)

        sameCellLens.centre(on: "com.example.app0")
        XCTAssertFalse(sameCellLens.isPinching)
        XCTAssertFalse(sameCellLens.isMoving, "already-centred target must settle isMoving immediately")
        XCTAssertFalse(sameCellState.isPointerSelectionPaused)
        let sameCellBadgeHid = try await waitUntil { sameCellLens.zoomBadgePercent == nil }
        XCTAssertTrue(sameCellBadgeHid)
        sameCellLens.stop()

        // 3. Overscrolled rubber-band pinch (> maxZoom) interrupted by animated centre(on:).
        let overMaxState = makeGridState()
        let overMaxLens = overMaxState.lens
        overMaxLens.reduceMotionOverride = false
        overMaxLens.magnify(by: 1.5, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(overMaxLens.isPinching)
        XCTAssertTrue(overMaxLens.isZoomOverscrolled)
        XCTAssertGreaterThan(overMaxLens.zoom, HoneycombLensGeometry.maxZoom)

        let overMaxTargetID = "com.example.app12"
        let overMaxTargetCell = overMaxLens.cells[try XCTUnwrap(overMaxLens.ids.firstIndex(of: overMaxTargetID))]
        let bounds = HoneycombLensGeometry.bounds(of: overMaxLens.cells)
        overMaxLens.centre(on: overMaxTargetID)

        XCTAssertFalse(overMaxLens.isPinching)
        XCTAssertEqual(overMaxLens.zoomAnchorOffset, .zero)
        XCTAssertEqual(overMaxLens.zoomTarget ?? 0, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(overMaxLens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(overMaxLens.zoomBadgePercent, expectedMaxPercent)
        XCTAssertTrue(overMaxLens.needsDisplayTick)

        for _ in 0..<240 { _ = overMaxLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(overMaxLens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.005)
        XCTAssertGreaterThanOrEqual(overMaxLens.zoom, HoneycombLensGeometry.minZoom)
        XCTAssertLessThanOrEqual(overMaxLens.zoom, HoneycombLensGeometry.maxZoom + 0.001)
        XCTAssertFalse(overMaxLens.isZoomOverscrolled)
        XCTAssertEqual(overMaxLens.at.x, overMaxTargetCell.x, accuracy: 0.01)
        XCTAssertEqual(overMaxLens.at.y, overMaxTargetCell.y, accuracy: 0.01)
        XCTAssertEqual(HoneycombLensGeometry.clamp(overMaxLens.at, to: bounds), overMaxLens.at)
        XCTAssertFalse(overMaxLens.isPanOverscrolled)
        XCTAssertFalse(overMaxLens.isMoving)
        XCTAssertFalse(overMaxState.isPointerSelectionPaused)

        let overMaxBadgeHid = try await waitUntil { overMaxLens.zoomBadgePercent == nil }
        XCTAssertTrue(overMaxBadgeHid, "zoom badge must auto-fade after rubber-band pinch settles via centre(on:)")
        overMaxLens.stop()

        // 4. Overscrolled rubber-band pinch (< minZoom) on already-centred cell keeps display awake until zoom snaps back.
        let underMinState = makeGridState()
        let underMinLens = underMinState.lens
        underMinLens.reduceMotionOverride = false
        underMinLens.magnify(by: -0.8, phase: .began, anchorOffset: .zero)
        XCTAssertTrue(underMinLens.isPinching)
        XCTAssertTrue(underMinLens.isZoomOverscrolled)
        XCTAssertLessThan(underMinLens.zoom, HoneycombLensGeometry.minZoom)

        underMinLens.centre(on: "com.example.app0")
        XCTAssertFalse(underMinLens.isPinching)
        XCTAssertEqual(underMinLens.zoomTarget ?? 0, HoneycombLensGeometry.minZoom, accuracy: 0.0001)
        XCTAssertEqual(underMinLens.zoomBadgePercent, expectedMinPercent)
        XCTAssertTrue(underMinLens.needsDisplayTick, "zoom snap-back must remain active even when pan target is already at rest")

        for _ in 0..<240 { _ = underMinLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(underMinLens.zoom, HoneycombLensGeometry.minZoom, accuracy: 0.005)
        XCTAssertFalse(underMinLens.isZoomOverscrolled)
        XCTAssertFalse(underMinLens.isMoving)
        XCTAssertFalse(underMinState.isPointerSelectionPaused)
        underMinLens.stop()
    }

    func test_centreOn_whilePinchingWithReduceMotion_snapsZoomAndPanWithinBoundsSynchronously() async throws {
        let anchor = CGSize(width: 220, height: 140)
        let expectedMaxPercent = Int((HoneycombLensGeometry.maxZoom * 100).rounded())

        let state = makeGridState()
        let lens = state.lens
        lens.reduceMotionOverride = true
        lens.magnify(by: 1.5, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(lens.isPinching)
        XCTAssertTrue(lens.isZoomOverscrolled)
        XCTAssertGreaterThan(lens.zoom, HoneycombLensGeometry.maxZoom)
        XCTAssertTrue(state.isPointerSelectionPaused)

        let targetID = "com.example.app14"
        let targetCell = lens.cells[try XCTUnwrap(lens.ids.firstIndex(of: targetID))]
        let bounds = HoneycombLensGeometry.bounds(of: lens.cells)
        let badgeTasksBefore = lens._activeTasksForTests
        XCTAssertEqual(badgeTasksBefore.count, 1)

        lens.centre(on: targetID)

        XCTAssertFalse(lens.isPinching)
        XCTAssertEqual(lens.zoomAnchorOffset, .zero)
        XCTAssertEqual(lens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(lens.rawPinchZoom, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertNil(lens.zoomTarget)
        XCTAssertFalse(lens.isZoomOverscrolled)
        XCTAssertEqual(lens.at.x, targetCell.x, accuracy: 0.0001)
        XCTAssertEqual(lens.at.y, targetCell.y, accuracy: 0.0001)
        XCTAssertEqual(HoneycombLensGeometry.clamp(lens.at, to: bounds), lens.at)
        XCTAssertFalse(lens.isPanOverscrolled)
        XCTAssertFalse(lens.isMoving)
        XCTAssertFalse(lens.hasActiveAnimation)
        XCTAssertFalse(lens.needsDisplayTick)
        XCTAssertFalse(state.isPointerSelectionPaused)
        XCTAssertEqual(lens.zoomBadgePercent, expectedMaxPercent)
        XCTAssertTrue(badgeTasksBefore[0].isCancelled, "Reduce Motion centre(on:) must re-arm zoom badge auto-fade")
        XCTAssertEqual(lens._activeTasksForTests.count, 1)
        XCTAssertFalse(lens._activeTasksForTests[0].isCancelled)

        let badgeHid = try await waitUntil { lens.zoomBadgePercent == nil }
        XCTAssertTrue(badgeHid, "zoom badge must auto-fade under Reduce Motion after centre(on:) settles pinch")
        lens.stop()
    }
}
