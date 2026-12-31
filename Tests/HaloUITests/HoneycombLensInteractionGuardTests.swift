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
        XCTAssertFalse(gridState.lens.isDragging, "Inactive drag end must clear drag state")
        XCTAssertFalse(gridState.lens.isMoving, "Inactive drag end must leave lens idle")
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

    func test_secondaryClickCatcher_ignoreControlClickPolicy() throws {
        typealias Catcher = SecondaryClickCatcher.CatcherView

        // ⌃+left-click: secondary when ignoreControlClick == false, normal left-click when true.
        XCTAssertTrue(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: [.control], ignoreControlClick: false))
        XCTAssertFalse(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: [.control], ignoreControlClick: true))
        XCTAssertTrue(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: [.control, .capsLock], ignoreControlClick: false))
        XCTAssertFalse(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: [.control, .capsLock], ignoreControlClick: true))

        // Real right-mouse events ALWAYS remain secondary clicks regardless of ignoreControlClick or ⌃.
        for type: NSEvent.EventType in [.rightMouseDown, .rightMouseUp, .rightMouseDragged] {
            for flags: NSEvent.ModifierFlags in [[], [.control], [.control, .command], [.shift]] {
                XCTAssertTrue(Catcher.isSecondaryClick(type: type, modifierFlags: flags, ignoreControlClick: false))
                XCTAssertTrue(Catcher.isSecondaryClick(type: type, modifierFlags: flags, ignoreControlClick: true))
            }
        }

        // Multi-modifier chords and unmodified left clicks are never secondary clicks in either mode.
        for flags: NSEvent.ModifierFlags in [[], [.control, .command], [.control, .shift], [.control, .option]] {
            XCTAssertFalse(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: flags, ignoreControlClick: false))
            XCTAssertFalse(Catcher.isSecondaryClick(type: .leftMouseDown, modifierFlags: flags, ignoreControlClick: true))
        }

        // Non-click / release events remain false when ignoreControlClick == true.
        for otherType: NSEvent.EventType in [.leftMouseUp, .leftMouseDragged, .mouseMoved, .otherMouseDown] {
            XCTAssertFalse(Catcher.isSecondaryClick(type: otherType, modifierFlags: [.control], ignoreControlClick: true))
        }

        // NSEvent overload propagates ignoreControlClick.
        let ctrlLeft = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [.control],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let ctrlRight = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [.control],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        XCTAssertTrue(Catcher.isSecondaryClick(ctrlLeft, ignoreControlClick: false))
        XCTAssertFalse(Catcher.isSecondaryClick(ctrlLeft, ignoreControlClick: true))
        XCTAssertTrue(Catcher.isSecondaryClick(ctrlRight, ignoreControlClick: true))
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

    // MARK: - Drag interruption & cancellation cleanup (F3)

    func test_scrollInterruptingActiveDrag_clearsIsDraggingAndRestoresHoverAndArrowNavigation() {
        let gridState = makeGridState()
        let lens = gridState.lens
        lens.reduceMotionOverride = false
        let center = viewportCenter

        lens.drag(to: center)
        lens.drag(to: CGPoint(x: center.x + 60, y: center.y))
        XCTAssertTrue(lens.isDragging)
        XCTAssertTrue(lens.isMoving)
        XCTAssertTrue(gridState.isPointerSelectionPaused)

        // Resting fingers (.mayBegin with zero delta) and idle .cancelled must not abort an active drag.
        lens.scroll(by: .zero, phase: .mayBegin)
        XCTAssertTrue(lens.isDragging)
        lens.scroll(by: .zero, phase: .cancelled)
        XCTAssertTrue(lens.isDragging)

        // A real trackpad scroll interrupting the drag clears drag state and hands control to scroll.
        lens.scroll(by: CGSize(width: 24, height: 0), phase: [], momentumPhase: .ended)
        XCTAssertFalse(lens.isDragging, "scroll interrupting active drag must clear isDragging")
        XCTAssertFalse(lens.isMoving)
        XCTAssertFalse(gridState.isPointerSelectionPaused)

        // Hover selection resumes immediately.
        var hitMetrics = lens.metrics
        hitMetrics.topInset = topSafeInset
        let app0Center = HoneycombLensGeometry.place(
            cell: lens.cells[0],
            at: lens.at,
            viewSize: viewSize,
            metrics: hitMetrics,
            zoom: lens.zoom,
            centre: center
        ).center
        gridState.hoverSelect(at: app0Center, viewSize: viewSize, topSafeInset: topSafeInset)
        XCTAssertEqual(
            gridState.hoveredBundleID,
            "com.example.app0",
            "hover selection must resume once drag is cleared by scroll"
        )

        // Arrow navigation (`centre(on:)`) is no longer blocked by `guard !isDragging`.
        let targetID = "com.example.app8"
        let targetIndex = lens.ids.firstIndex(of: targetID)!
        let targetCell = lens.cells[targetIndex]
        lens.centre(on: targetID)
        for _ in 0..<240 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, targetCell.x, accuracy: 0.01)
        XCTAssertEqual(lens.at.y, targetCell.y, accuracy: 0.01)
        lens.stop()
    }

    func test_magnifyInterruptingActiveDrag_clearsIsDraggingAndRestoresHoverAndArrowNavigation() {
        let gridState = makeGridState()
        let lens = gridState.lens
        lens.reduceMotionOverride = false
        let center = viewportCenter

        // 1. Pinch starting with `.began` interrupts active drag.
        lens.drag(to: center)
        lens.drag(to: CGPoint(x: center.x + 50, y: center.y))
        XCTAssertTrue(lens.isDragging)
        XCTAssertTrue(gridState.isPointerSelectionPaused)

        // Spurious `.ended` without an active pinch must not disturb an active drag.
        lens.magnify(by: 0, phase: .ended, anchorOffset: .zero)
        XCTAssertTrue(lens.isDragging)

        lens.magnify(by: 0.2, phase: .began, anchorOffset: .zero)
        XCTAssertFalse(lens.isDragging, "magnify(.began) interrupting active drag must clear isDragging")
        XCTAssertTrue(lens.isPinching)

        lens.magnify(by: 0, phase: .ended, anchorOffset: .zero)
        XCTAssertFalse(lens.isPinching)
        XCTAssertFalse(lens.isDragging)
        XCTAssertFalse(lens.isMoving)
        XCTAssertFalse(gridState.isPointerSelectionPaused)

        var hitMetrics = lens.metrics
        hitMetrics.topInset = topSafeInset
        let app0Center = HoneycombLensGeometry.place(
            cell: lens.cells[0],
            at: lens.at,
            viewSize: viewSize,
            metrics: hitMetrics,
            zoom: lens.zoom,
            centre: center
        ).center
        gridState.hoverSelect(at: app0Center, viewSize: viewSize, topSafeInset: topSafeInset)
        XCTAssertEqual(gridState.hoveredBundleID, "com.example.app0")

        let targetID = "com.example.app5"
        let targetCell = lens.cells[lens.ids.firstIndex(of: targetID)!]
        lens.centre(on: targetID)
        for _ in 0..<240 { _ = lens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(lens.at.x, targetCell.x, accuracy: 0.01)
        XCTAssertEqual(lens.at.y, targetCell.y, accuracy: 0.01)

        // 2. Pinch starting directly with `.changed` (no prior `.began`) also interrupts active drag.
        lens.drag(to: center)
        lens.drag(to: CGPoint(x: center.x + 30, y: center.y))
        XCTAssertTrue(lens.isDragging)
        lens.magnify(by: 0.1, phase: .changed, anchorOffset: .zero)
        XCTAssertFalse(lens.isDragging, "magnify(.changed) starting a pinch must clear isDragging")
        XCTAssertTrue(lens.isPinching)
        lens.magnify(by: 0, phase: .cancelled, anchorOffset: .zero)
        XCTAssertFalse(lens.isMoving)
        lens.stop()
    }

    func test_cancelDrag_clearsDragWithoutInertiaOrCommit_andSnapsBackOnlyWhenUnowned() {
        let center = viewportCenter

        // 1. In-bounds high-velocity drag cancelled: clears drag state with zero inertia glide and no tap commit.
        let inBoundsState = makeGridState()
        let inBoundsLens = inBoundsState.lens
        inBoundsLens.reduceMotionOverride = false
        inBoundsLens.drag(to: center)
        inBoundsLens.drag(to: CGPoint(x: center.x + 80, y: center.y))
        let atBeforeCancel = inBoundsLens.at
        XCTAssertTrue(inBoundsLens.isDragging)

        inBoundsLens.cancelDrag()
        XCTAssertFalse(inBoundsLens.isDragging)
        XCTAssertFalse(inBoundsLens.isMoving)
        XCTAssertFalse(inBoundsLens.needsDisplayTick, "cancelDrag inside bounds must not start inertia glide")
        XCTAssertNil(inBoundsLens.panTarget)
        XCTAssertEqual(inBoundsLens.at, atBeforeCancel)
        XCTAssertFalse(inBoundsLens.endDrag(), "subsequent endDrag after cancelDrag must never report a tap commit")

        // Calling cancelDrag again while idle is a safe no-op.
        inBoundsLens.cancelDrag()
        XCTAssertFalse(inBoundsLens.needsDisplayTick)
        inBoundsLens.stop()

        // 2. Overscrolled drag cancelled (normal motion): arms boundary snap-back without inertia coasting.
        let overscrolledState = makeGridState()
        let overscrolledLens = overscrolledState.lens
        overscrolledLens.reduceMotionOverride = false
        let bounds = HoneycombLensGeometry.bounds(of: overscrolledLens.cells)
        overscrolledLens.drag(to: center)
        overscrolledLens.drag(to: CGPoint(x: center.x + 600, y: center.y))
        XCTAssertTrue(overscrolledLens.isDragging)
        XCTAssertTrue(overscrolledLens.isPanOverscrolled)

        overscrolledLens.cancelDrag()
        XCTAssertFalse(overscrolledLens.isDragging)
        XCTAssertNotNil(overscrolledLens.panTarget, "overscrolled cancelDrag must arm boundary snap-back")
        XCTAssertTrue(overscrolledLens.needsDisplayTick)
        for _ in 0..<240 { _ = overscrolledLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(HoneycombLensGeometry.clamp(overscrolledLens.at, to: bounds), overscrolledLens.at)
        XCTAssertFalse(overscrolledLens.isPanOverscrolled)
        XCTAssertFalse(overscrolledLens.isMoving)
        overscrolledLens.stop()

        // 3. Overscrolled drag cancelled under Reduce Motion: snaps back synchronously with zero animation tick.
        let rmState = makeGridState()
        let rmLens = rmState.lens
        rmLens.reduceMotionOverride = true
        let rmBounds = HoneycombLensGeometry.bounds(of: rmLens.cells)
        rmLens.drag(to: center)
        rmLens.drag(to: CGPoint(x: center.x + 600, y: center.y))
        XCTAssertTrue(rmLens.isPanOverscrolled)

        rmLens.cancelDrag()
        XCTAssertFalse(rmLens.isDragging)
        XCTAssertFalse(rmLens.isPanOverscrolled)
        XCTAssertFalse(rmLens.needsDisplayTick)
        XCTAssertNil(rmLens.panTarget)
        XCTAssertEqual(HoneycombLensGeometry.clamp(rmLens.at, to: rmBounds), rmLens.at)
        rmLens.stop()

        // 4. Overscrolled drag cancelled while zoom spring owns bounds settlement: clears drag without arming panTarget.
        let springOwnedState = makeGridState()
        let springOwnedLens = springOwnedState.lens
        springOwnedLens.reduceMotionOverride = false
        springOwnedLens.drag(to: center)
        springOwnedLens.drag(to: CGPoint(x: center.x + 600, y: center.y))
        XCTAssertTrue(springOwnedLens.isDragging)
        XCTAssertTrue(springOwnedLens.isPanOverscrolled)
        springOwnedLens._setZoomTargetForTests(1.25)

        springOwnedLens.cancelDrag()
        XCTAssertFalse(springOwnedLens.isDragging)
        XCTAssertNil(springOwnedLens.panTarget, "cancelDrag must not arm snap-back while zoomTarget is active")
        springOwnedLens.stop()
    }

    func test_handleDragEnded_whileInactiveOrCommitting_clearsIsDraggingWithoutCoastOrCommit() {
        let gridState = makeGridState()
        let lens = gridState.lens
        lens.reduceMotionOverride = false
        let center = viewportCenter
        var commitCount = 0

        // Case 1: Active drag becomes inactive (`active == false`) before `.onEnded` fires (tap distance).
        HoneycombLensView.handleDragChanged(to: center, gridState: gridState, active: true)
        XCTAssertTrue(lens.isDragging)
        HoneycombLensView.handleDragEnded(
            at: center,
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: false,
            onCommit: { commitCount += 1 }
        )
        XCTAssertFalse(lens.isDragging)
        XCTAssertFalse(lens.isMoving)
        XCTAssertFalse(lens.needsDisplayTick)
        XCTAssertEqual(commitCount, 0)

        // Case 2: Active drag is interrupted by a keyboard commit (`committingBundleID != nil`) before `.onEnded`.
        HoneycombLensView.handleDragChanged(to: center, gridState: gridState, active: true)
        HoneycombLensView.handleDragChanged(
            to: CGPoint(x: center.x + 90, y: center.y),
            gridState: gridState,
            active: true
        )
        XCTAssertTrue(lens.isDragging)
        gridState.committingBundleID = "com.example.app1"

        HoneycombLensView.handleDragEnded(
            at: CGPoint(x: center.x + 90, y: center.y),
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: true,
            onCommit: { commitCount += 1 }
        )
        XCTAssertFalse(lens.isDragging, "committing drag end must clear drag state")
        XCTAssertFalse(lens.isMoving)
        XCTAssertFalse(lens.needsDisplayTick, "committing drag end must not trigger inertia coasting")
        XCTAssertEqual(commitCount, 0)
        lens.stop()
    }

    func test_dragEndedContextMenuAndLaunch_rejectStaleLensOrFilteredOutHitID() {
        let gridState = makeGridState(appCount: 5)
        let center = viewportCenter
        var commitCount = 0
        var contextRequests: [String] = []
        gridState.onContextMenuRequest = { app, _ in
            contextRequests.append(app.bundleID)
        }

        // Before search, lens is synced and app0 sits at viewportCenter.
        XCTAssertTrue(gridState.isLensSyncedWithFilteredApps)
        XCTAssertEqual(
            gridState.lens.hitTest(viewPoint: center, viewSize: viewSize, topSafeInset: topSafeInset),
            "com.example.app0"
        )

        // Narrow search to "App 3" WITHOUT running lens.sync yet — lens.ids still holds app0..app4
        // and lens.hitTest(center) still returns the stale "com.example.app0".
        gridState.searchQuery = "App 3"
        gridState.selectedBundleID = "com.example.app3"
        XCTAssertEqual(gridState.filteredApps.map(\.bundleID), ["com.example.app3"])
        XCTAssertFalse(gridState.isLensSyncedWithFilteredApps)
        XCTAssertEqual(
            gridState.lens.hitTest(viewPoint: center, viewSize: viewSize, topSafeInset: topSafeInset),
            "com.example.app0"
        )

        // 1. Tap / drag-end over stale app0 must NOT launch app0 or overwrite selectedBundleID.
        HoneycombLensView.handleDragChanged(to: center, gridState: gridState, active: true)
        HoneycombLensView.handleDragEnded(
            at: center,
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: true,
            onCommit: { commitCount += 1 }
        )
        XCTAssertFalse(gridState.lens.isDragging, "drag end must still settle drag state")
        XCTAssertEqual(commitCount, 0)
        XCTAssertEqual(gridState.selectedBundleID, "com.example.app3")

        // 2. Context menu over stale app0 must NOT open a menu or overwrite selectedBundleID.
        HoneycombLensView.handleContextMenu(
            at: center,
            screenPoint: CGPoint(x: 720, y: 450),
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: true
        )
        XCTAssertTrue(contextRequests.isEmpty)
        XCTAssertEqual(gridState.selectedBundleID, "com.example.app3")

        // 3. Direct handleLaunch for a filtered-out bundle ID is also rejected.
        HoneycombLensView.handleLaunch(
            "com.example.app0",
            gridState: gridState,
            active: true,
            onCommit: { commitCount += 1 }
        )
        XCTAssertEqual(commitCount, 0)
        XCTAssertEqual(gridState.selectedBundleID, "com.example.app3")

        // 4. Once lens syncs to the filtered list, tap-to-launch and context menu for app3 succeed.
        gridState.lens.sync(ids: gridState.filteredApps.map(\.bundleID), metrics: .scaled(1))
        XCTAssertTrue(gridState.isLensSyncedWithFilteredApps)

        HoneycombLensView.handleContextMenu(
            at: center,
            screenPoint: CGPoint(x: 720, y: 450),
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: true
        )
        XCTAssertEqual(contextRequests, ["com.example.app3"])

        HoneycombLensView.handleDragChanged(to: center, gridState: gridState, active: true)
        HoneycombLensView.handleDragEnded(
            at: center,
            viewSize: viewSize,
            topSafeInset: topSafeInset,
            gridState: gridState,
            active: true,
            onCommit: { commitCount += 1 }
        )
        XCTAssertEqual(commitCount, 1)
        XCTAssertEqual(gridState.selectedBundleID, "com.example.app3")
    }

    // MARK: - Magnify zero-delta filtering & pinch idle watchdog (F4)

    func test_magnify_zeroDeltaMayBeginAndStationaryOrEmptyWhenNotPinching_areNoOpsAndPreserveActiveMotion() {
        // Pure helper matrix.
        XCTAssertTrue(HoneycombLensModel.shouldIgnoreMagnify(delta: 0, phase: .mayBegin, isPinching: false))
        XCTAssertTrue(HoneycombLensModel.shouldIgnoreMagnify(delta: 0, phase: .mayBegin, isPinching: true))
        XCTAssertTrue(HoneycombLensModel.shouldIgnoreMagnify(delta: 0, phase: .stationary, isPinching: false))
        XCTAssertTrue(HoneycombLensModel.shouldIgnoreMagnify(delta: 0, phase: [], isPinching: false))
        XCTAssertFalse(HoneycombLensModel.shouldIgnoreMagnify(delta: 0, phase: .stationary, isPinching: true))
        XCTAssertFalse(HoneycombLensModel.shouldIgnoreMagnify(delta: 0, phase: [], isPinching: true))
        XCTAssertTrue(HoneycombLensModel.shouldIgnoreMagnify(delta: 0, phase: .ended, isPinching: false))
        XCTAssertTrue(HoneycombLensModel.shouldIgnoreMagnify(delta: 0, phase: .cancelled, isPinching: false))
        XCTAssertFalse(HoneycombLensModel.shouldIgnoreMagnify(delta: 0, phase: .began, isPinching: false))
        XCTAssertFalse(HoneycombLensModel.shouldIgnoreMagnify(delta: 0.15, phase: .changed, isPinching: false))

        let gridState = makeGridState()
        let lens = gridState.lens
        lens.reduceMotionOverride = false
        let center = viewportCenter

        // 1. Idle lens: zero-delta .mayBegin, .stationary, [], .ended, .cancelled are complete no-ops.
        let idleRev = lens.inputRevision
        for phase: NSEvent.Phase in [.mayBegin, .stationary, [], .ended, .cancelled] {
            lens.magnify(by: 0, phase: phase, anchorOffset: CGSize(width: 80, height: -40))
            XCTAssertFalse(lens.isPinching, "phase \(phase.rawValue) with delta 0 must not start pinch")
            XCTAssertFalse(lens.isMoving, "phase \(phase.rawValue) with delta 0 must not mark lens moving")
            XCTAssertNil(lens.zoomBadgePercent)
            XCTAssertTrue(lens._activeTasksForTests.isEmpty)
            XCTAssertEqual(lens.inputRevision, idleRev)
        }

        // 2. Active glide (`panTarget != nil`): must not be cancelled by zero-delta .mayBegin/.stationary/[].
        lens.centre(on: "com.example.app12")
        let activePanTarget = lens.panTarget
        XCTAssertNotNil(activePanTarget)
        for phase: NSEvent.Phase in [.mayBegin, .stationary, [], .ended, .cancelled] {
            lens.magnify(by: 0, phase: phase, anchorOffset: .zero)
            XCTAssertFalse(lens.isPinching)
            XCTAssertEqual(lens.panTarget, activePanTarget, "phase \(phase.rawValue) must not kill active pan/glide")
        }
        lens.stop()

        // 3. Active drag: must not be cancelled by zero-delta .mayBegin/.stationary/[].
        lens.drag(to: center)
        lens.drag(to: CGPoint(x: center.x + 60, y: center.y + 10))
        XCTAssertTrue(lens.isDragging)
        for phase: NSEvent.Phase in [.mayBegin, .stationary, [], .ended, .cancelled] {
            lens.magnify(by: 0, phase: phase, anchorOffset: .zero)
            XCTAssertFalse(lens.isPinching)
            XCTAssertTrue(lens.isDragging, "phase \(phase.rawValue) must not cancel active drag")
        }
        lens.cancelDrag()

        // 4. Trailing zero-delta .stationary / [] after zoomBy cleared an active pinch must NOT re-enter pinching.
        lens.magnify(by: 0.2, phase: .began, anchorOffset: .zero)
        XCTAssertTrue(lens.isPinching)
        lens.zoomBy(factor: 1.15, anchorOffset: .zero)
        XCTAssertFalse(lens.isPinching)
        let targetAfterZoomBy = lens.zoomTarget
        XCTAssertNotNil(targetAfterZoomBy)
        for phase: NSEvent.Phase in [.mayBegin, .stationary, [], .ended, .cancelled] {
            lens.magnify(by: 0, phase: phase, anchorOffset: .zero)
            XCTAssertFalse(lens.isPinching, "trailing phase \(phase.rawValue) after zoomBy must not re-enter pinch")
            XCTAssertEqual(lens.zoomTarget, targetAfterZoomBy)
        }
        lens.stop()
    }

    func test_magnify_droppedEnded_pinchIdleWatchdogSettlesPinchOverscrollBadgeAndCleansTasks() async throws {
        let anchor = CGSize(width: 200, height: -100)
        let expectedMaxPercent = Int((HoneycombLensGeometry.maxZoom * 100).rounded())

        // 1. In-bounds active pinch with dropped `.ended`: settles isPinching/isMoving and fades badge.
        let inBoundsState = makeGridState()
        let inBoundsLens = inBoundsState.lens
        inBoundsLens.reduceMotionOverride = false
        inBoundsLens.pinchIdleTimeoutNanoseconds = 40_000_000

        inBoundsLens.magnify(by: 0.25, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(inBoundsLens.isPinching)
        XCTAssertTrue(inBoundsLens.isMoving)
        XCTAssertTrue(inBoundsState.isPointerSelectionPaused)
        XCTAssertEqual(inBoundsLens.zoomBadgePercent, 125)
        XCTAssertEqual(inBoundsLens._activeTasksForTests.count, 1)

        let settledInBounds = try await waitUntil(timeoutSeconds: 1.0) { !inBoundsLens.isPinching }
        XCTAssertTrue(settledInBounds, "pinchIdleTask must settle sticky pinch after timeout")
        XCTAssertFalse(inBoundsLens.isMoving)
        XCTAssertFalse(inBoundsState.isPointerSelectionPaused, "hover selection must resume after watchdog settles pinch")

        let inBoundsBadgeHid = try await waitUntil(timeoutSeconds: 1.6) { inBoundsLens.zoomBadgePercent == nil }
        XCTAssertTrue(inBoundsBadgeHid, "zoom badge must fade out after watchdog settles pinch")
        XCTAssertTrue(inBoundsLens._activeTasksForTests.isEmpty, "no tasks should remain after pinch settles and badge fades")
        inBoundsLens.stop()

        // 2. Overscrolled rubber-band zoom + pan with dropped `.ended` (normal motion):
        //    watchdog settles pinch, arms zoomTarget clamp, snaps pan back to bounds, and fades badge.
        let overState = makeGridState()
        let overLens = overState.lens
        overLens.reduceMotionOverride = false
        overLens.pinchIdleTimeoutNanoseconds = 40_000_000
        let overBounds = HoneycombLensGeometry.bounds(of: overLens.cells)

        overLens.magnify(by: 1.5, phase: .began, anchorOffset: anchor)
        XCTAssertTrue(overLens.isPinching)
        XCTAssertTrue(overLens.isZoomOverscrolled)
        XCTAssertGreaterThan(overLens.zoom, HoneycombLensGeometry.maxZoom)

        let settledOver = try await waitUntil(timeoutSeconds: 1.0) { !overLens.isPinching }
        XCTAssertTrue(settledOver)
        XCTAssertEqual(overLens.zoomTarget ?? 0, HoneycombLensGeometry.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(overLens.zoomBadgePercent, expectedMaxPercent)
        XCTAssertTrue(overLens.needsDisplayTick)

        for _ in 0..<240 { _ = overLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(overLens.zoom, HoneycombLensGeometry.maxZoom, accuracy: 0.005)
        XCTAssertEqual(HoneycombLensGeometry.clamp(overLens.at, to: overBounds), overLens.at)
        XCTAssertFalse(overLens.isZoomOverscrolled)
        XCTAssertFalse(overLens.isPanOverscrolled)
        XCTAssertFalse(overLens.isMoving)

        let overBadgeHid = try await waitUntil(timeoutSeconds: 1.6) { overLens.zoomBadgePercent == nil }
        XCTAssertTrue(overBadgeHid)
        overLens.stop()
        XCTAssertTrue(overLens._activeTasksForTests.isEmpty)

        // 3. In-bounds zoom with out-of-bounds pan (zoomTarget == nil) + dropped `.ended`:
        //    watchdog snaps pan back into bounds cleanly.
        let panOutState = makeGridState()
        let panOutLens = panOutState.lens
        panOutLens.reduceMotionOverride = false
        panOutLens.pinchIdleTimeoutNanoseconds = 40_000_000
        let panOutBounds = HoneycombLensGeometry.bounds(of: panOutLens.cells)

        // Push `at` past bounds via scroll, then start an in-bounds anchored pinch whose `.ended` drops.
        panOutLens.scroll(by: CGSize(width: -3000, height: 0), phase: .changed)
        XCTAssertTrue(panOutLens.isPanOverscrolled)
        panOutLens.magnify(by: 0.2, phase: .began, anchorOffset: .zero)
        XCTAssertTrue(panOutLens.isPinching)
        XCTAssertNil(panOutLens.zoomTarget)

        let settledPanOut = try await waitUntil(timeoutSeconds: 1.0) { !panOutLens.isPinching }
        XCTAssertTrue(settledPanOut)
        XCTAssertNotNil(panOutLens.panTarget, "watchdog must arm boundary snap-back when zoomTarget is nil")
        for _ in 0..<240 { _ = panOutLens.advance(dt: 1.0 / 60.0) }
        XCTAssertEqual(HoneycombLensGeometry.clamp(panOutLens.at, to: panOutBounds), panOutLens.at)
        XCTAssertFalse(panOutLens.isPanOverscrolled)
        XCTAssertFalse(panOutLens.isMoving)
        panOutLens.stop()
        XCTAssertTrue(panOutLens._activeTasksForTests.isEmpty)

        // 4. Task cleanup on `stop()` and `deinit`.
        let stopState = makeGridState()
        let stopLens = stopState.lens
        stopLens.pinchIdleTimeoutNanoseconds = 5_000_000_000
        stopLens.magnify(by: 0.2, phase: .began, anchorOffset: .zero)
        let stopTasks = stopLens._activeTasksForTests
        XCTAssertEqual(stopTasks.count, 1)
        stopLens.stop()
        XCTAssertTrue(stopTasks[0].isCancelled)
        XCTAssertTrue(stopLens._activeTasksForTests.isEmpty)

        weak var weakLens: HoneycombLensModel?
        var deinitTasks: [Task<Void, Never>] = []
        do {
            let tmpState = makeGridState()
            let tmpLens = tmpState.lens
            weakLens = tmpLens
            tmpLens.pinchIdleTimeoutNanoseconds = 5_000_000_000
            tmpLens.magnify(by: 0.2, phase: .began, anchorOffset: .zero)
            deinitTasks = tmpLens._activeTasksForTests
            XCTAssertEqual(deinitTasks.count, 1)
            XCTAssertFalse(deinitTasks[0].isCancelled)
        }
        XCTAssertNil(weakLens)
        XCTAssertTrue(deinitTasks.allSatisfy(\.isCancelled), "deinit must cancel pinchIdleTask")
        for task in deinitTasks { await task.value }
    }

    func test_magnify_continuousChangedEventsResetPinchIdleWatchdog() async throws {
        let gridState = makeGridState()
        let lens = gridState.lens
        lens.reduceMotionOverride = false
        lens.pinchIdleTimeoutNanoseconds = 160_000_000

        lens.magnify(by: 0.08, phase: .began, anchorOffset: .zero)
        XCTAssertTrue(lens.isPinching)

        // Keep sending `.changed` and active `.stationary` ticks faster than the 160ms watchdog
        // for > 200ms total so the watchdog is repeatedly reset and never prematurely settles.
        for step in 0..<6 {
            try await Task.sleep(nanoseconds: 35_000_000)
            XCTAssertTrue(lens.isPinching, "active pinch must not settle prematurely at step \(step)")
            if step == 2 {
                lens.magnify(by: 0, phase: .stationary, anchorOffset: .zero)
            } else {
                lens.magnify(by: 0.04, phase: .changed, anchorOffset: .zero)
            }
            XCTAssertTrue(lens.isPinching)
        }

        // Once events stop arriving, the watchdog settles the pinch cleanly.
        let settled = try await waitUntil(timeoutSeconds: 1.0) { !lens.isPinching }
        XCTAssertTrue(settled, "watchdog must settle pinch once event stream stops")
        XCTAssertFalse(lens.isMoving)
        lens.stop()
        XCTAssertTrue(lens._activeTasksForTests.isEmpty)
    }

    // MARK: - Canvas Render Snapshot Reflow-Lag Bridge (Wave 158 F1)

    func test_resolveRenderSnapshot_synchronizedFastPathMatchesDisplayCells() {
        let gridState = makeGridState(appCount: 5)
        let metrics = HoneycombLensGeometry.Metrics.scaled(1)
        let customCells: [CGPoint] = [
            CGPoint(x: 10, y: 20),
            CGPoint(x: 110, y: 25),
            CGPoint(x: -90, y: 40),
            CGPoint(x: 45, y: -80),
            CGPoint(x: -55, y: -60),
        ]
        let apps = gridState.filteredApps
        let lensIDs = apps.map(\.bundleID)

        var lookupCalled = false
        let snapshot = HoneycombLensView.resolveRenderSnapshot(
            filteredApps: apps,
            lensIDs: lensIDs,
            displayCells: customCells,
            appLookup: { _ in
                lookupCalled = true
                return nil
            },
            selectedBundleID: apps[2].bundleID,
            metrics: metrics
        )

        XCTAssertFalse(lookupCalled, "Synchronized Tier 1 fast path must not hit appLookup")
        XCTAssertNil(snapshot.cameraOverride)
        XCTAssertEqual(snapshot.items.count, apps.count)
        for i in apps.indices {
            XCTAssertEqual(snapshot.items[i].app, apps[i])
            XCTAssertEqual(snapshot.items[i].cell, customCells[i])
        }
    }

    func test_resolveRenderSnapshot_countMismatchFallsBackToPreviousLensIDsWithoutBlankFrame() {
        let gridState = makeGridState(appCount: 6)
        let metrics = HoneycombLensGeometry.Metrics.scaled(1)
        // Lens is synced to all 6 apps before search narrows filteredApps down to 2 apps.
        let previousIDs = gridState.lens.ids
        let previousCells = gridState.lens.displayCells
        XCTAssertEqual(previousIDs.count, 6)
        XCTAssertEqual(previousCells.count, 6)

        // Simulate 1-frame reflow lag: filteredApps changes count (6 -> 2) before lens.sync runs.
        let narrowedApps = [gridState.apps[1], gridState.apps[4]]
        let snapshot = HoneycombLensView.resolveRenderSnapshot(
            filteredApps: narrowedApps,
            lensIDs: previousIDs,
            displayCells: previousCells,
            appLookup: { gridState.app(forBundleID: $0) },
            selectedBundleID: narrowedApps[0].bundleID,
            metrics: metrics
        )

        XCTAssertNil(snapshot.cameraOverride, "Tier 2 bridge must keep lens.at steady until syncModel starts glide")
        XCTAssertEqual(snapshot.items.count, 6, "Count mismatch must bridge previous frame's icons instead of flashing blank")
        for i in previousIDs.indices {
            XCTAssertEqual(snapshot.items[i].app.bundleID, previousIDs[i])
            XCTAssertEqual(snapshot.items[i].cell, previousCells[i])
        }

        // Also verify reverse count mismatch (2 -> 6, e.g. clearing search with ⌘⌫ or toggling ⌘L).
        let smallIDs = ["com.example.app1", "com.example.app4"]
        let smallCells = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]
        let expandSnapshot = HoneycombLensView.resolveRenderSnapshot(
            filteredApps: gridState.apps,
            lensIDs: smallIDs,
            displayCells: smallCells,
            appLookup: { gridState.app(forBundleID: $0) },
            selectedBundleID: "com.example.app0",
            metrics: metrics
        )
        XCTAssertNil(expandSnapshot.cameraOverride)
        XCTAssertEqual(expandSnapshot.items.map(\.app.bundleID), smallIDs)
        XCTAssertEqual(expandSnapshot.items.map(\.cell), smallCells)
    }

    func test_resolveRenderSnapshot_sameCountDifferentOrderAvoidsWrongAppAtWrongCell() {
        let gridState = makeGridState(appCount: 5)
        let metrics = HoneycombLensGeometry.Metrics.scaled(1)

        // Case A: Same count (3 == 3), different members ("ca" -> "co").
        let oldIDs = ["com.example.app0", "com.example.app1", "com.example.app2"]
        let oldCells = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: -100, y: 0)]
        let newSameCountDifferentMembers = [gridState.apps[2], gridState.apps[3], gridState.apps[4]]

        let diffMembersSnapshot = HoneycombLensView.resolveRenderSnapshot(
            filteredApps: newSameCountDifferentMembers,
            lensIDs: oldIDs,
            displayCells: oldCells,
            appLookup: { gridState.app(forBundleID: $0) },
            selectedBundleID: "com.example.app2",
            metrics: metrics
        )
        XCTAssertNil(diffMembersSnapshot.cameraOverride)
        XCTAssertEqual(
            diffMembersSnapshot.items.map(\.app.bundleID),
            oldIDs,
            "Same-count member change must draw previous frame's apps at their matching cells, never new apps at stale cells"
        )
        XCTAssertEqual(diffMembersSnapshot.items.map(\.cell), oldCells)

        // Case B: Same count (3 == 3), same members but reordered.
        let reorderedApps = [gridState.apps[2], gridState.apps[0], gridState.apps[1]]
        let reorderedSnapshot = HoneycombLensView.resolveRenderSnapshot(
            filteredApps: reorderedApps,
            lensIDs: oldIDs,
            displayCells: oldCells,
            appLookup: { gridState.app(forBundleID: $0) },
            selectedBundleID: "com.example.app2",
            metrics: metrics
        )
        XCTAssertNil(reorderedSnapshot.cameraOverride)
        XCTAssertEqual(
            reorderedSnapshot.items.map(\.app.bundleID),
            oldIDs,
            "Same-count reordering must preserve previous (id, cell) pairing during 1-frame reflow lag"
        )
        XCTAssertEqual(reorderedSnapshot.items.map(\.cell), oldCells)
    }

    func test_resolveRenderSnapshot_emptyDisplayCellsComputesFallbackCellsCenteredOnSelection() {
        let gridState = makeGridState(appCount: 7)
        let metrics = HoneycombLensGeometry.Metrics.scaled(1)
        let apps = gridState.apps
        let expectedCells = HoneycombLensGeometry.cells(
            count: apps.count,
            spacing: metrics.spacing,
            stretch: metrics.stretch
        )

        // Cold mount or 0 -> N recovery: empty lensIDs & displayCells, selected peripheral app #4.
        let selectedTarget = apps[4].bundleID
        let snapshot = HoneycombLensView.resolveRenderSnapshot(
            filteredApps: apps,
            lensIDs: [],
            displayCells: [],
            appLookup: { gridState.app(forBundleID: $0) },
            selectedBundleID: selectedTarget,
            metrics: metrics
        )

        XCTAssertEqual(snapshot.items.map(\.app), apps)
        XCTAssertEqual(snapshot.items.map(\.cell), expectedCells)
        XCTAssertEqual(snapshot.cameraOverride, expectedCells[4])

        // When selectedBundleID is nil or absent from filteredApps, cameraOverride centers on index 0.
        let fallbackToOriginSnapshot = HoneycombLensView.resolveRenderSnapshot(
            filteredApps: apps,
            lensIDs: [],
            displayCells: [],
            appLookup: { gridState.app(forBundleID: $0) },
            selectedBundleID: "com.example.missing",
            metrics: metrics
        )
        XCTAssertEqual(fallbackToOriginSnapshot.items.map(\.app), apps)
        XCTAssertEqual(fallbackToOriginSnapshot.items.map(\.cell), expectedCells)
        XCTAssertEqual(fallbackToOriginSnapshot.cameraOverride, expectedCells[0])

        // Also falls through cleanly to Tier 3 when stale lensIDs resolve to zero apps (empty bridge).
        let emptyBridgeSnapshot = HoneycombLensView.resolveRenderSnapshot(
            filteredApps: apps,
            lensIDs: ["com.example.removed0", "com.example.removed1"],
            displayCells: [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 20)],
            appLookup: { _ in nil },
            selectedBundleID: apps[2].bundleID,
            metrics: metrics
        )
        XCTAssertEqual(emptyBridgeSnapshot.items.map(\.app), apps)
        XCTAssertEqual(emptyBridgeSnapshot.items.map(\.cell), expectedCells)
        XCTAssertEqual(emptyBridgeSnapshot.cameraOverride, expectedCells[2])
    }

    func test_resolveRenderSnapshot_emptyFilteredAppsReturnsEmpty() {
        let gridState = makeGridState(appCount: 4)
        let metrics = HoneycombLensGeometry.Metrics.scaled(1)

        // Even when lens still holds previous frame's IDs and displayCells, empty filteredApps returns empty
        // so the empty-search placeholder is never occluded by stale icons.
        let snapshot = HoneycombLensView.resolveRenderSnapshot(
            filteredApps: [],
            lensIDs: gridState.lens.ids,
            displayCells: gridState.lens.displayCells,
            appLookup: { gridState.app(forBundleID: $0) },
            selectedBundleID: nil,
            metrics: metrics
        )

        XCTAssertTrue(snapshot.items.isEmpty)
        XCTAssertNil(snapshot.cameraOverride)
    }
}
