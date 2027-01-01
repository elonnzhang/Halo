import AppKit
import Foundation
import SwiftUI

/// High-frequency VSync-driven physics & animation model for the ALL watchOS
/// Launchpad honeycomb.
///
/// Performance design:
/// - Hot per-frame state (`at`, `zoom`, `displayCells`, `entryProgress`,
///   `commitProgress`, `hoverBlend`) is intentionally non-`@Published` so
///   120 Hz `TimelineView(.animation)` frames step physics and draw the Metal
///   `Canvas` with **zero SwiftUI view-tree diffing** and **zero `Task.sleep`
///   jitter**.
/// - `needsDisplayTick` wakes `TimelineView` whenever physics or visual
///   transitions are running, and pauses it completely (0% CPU) at rest.
/// - `inputRevision` bumps only on direct input/sync events so discrete
///   interactions render immediately even before VSync engages.
@MainActor
public final class HoneycombLensModel: ObservableObject {
    /// Two-finger trackpad pan responsiveness multiplier (>1 feels airy and
    /// effortless across 140+ apps on large Mac displays).
    public static let trackpadPanGain: CGFloat = 1.28

    // MARK: - Live simulation state (read directly by Metal Canvas at 120 Hz)

    /// World-space honeycomb coordinate currently drawn at the viewport center.
    public private(set) var at: CGPoint = .zero
    /// Continuous Digital Crown zoom scale (1.0 = canonical watchOS size).
    public private(set) var zoom: CGFloat = 1.0
    /// Target hexagonal lattice slot centers, indexed like `ids`.
    public private(set) var cells: [CGPoint] = []
    /// Smoothly animated per-cell world positions (glides on search reflow).
    public private(set) var displayCells: [CGPoint] = []
    public private(set) var ids: [String] = []
    public private(set) var metrics = HoneycombLensGeometry.Metrics.scaled(1)

    /// Entry radial bloom progress in `0...1`.
    public private(set) var entryProgress: CGFloat = 1
    /// Commit zoom-to-launch scatter progress in `0...1`.
    public private(set) var commitProgress: CGFloat = 0
    /// Smoothly blended hover intensity per bundle ID (`0...1`) for silky
    /// lift and neighbor repulsion inside `Canvas`.
    public private(set) var hoverBlend: CGFloat = 0
    public private(set) var lastHoveredID: String?

    // MARK: - Low-frequency published signals (isolated to Canvas / ZoomBadge)

    /// Drives `TimelineView(.animation(paused: !needsDisplayTick))`.
    @Published public private(set) var needsDisplayTick: Bool = false
    /// Bumped on direct user gestures (`scroll`, `drag`, `magnify`, `sync`)
    /// so `Canvas` redraws immediately on the current turn.
    @Published public private(set) var inputRevision: UInt64 = 0
    /// Non-nil briefly while/after zooming away from 100% (observed only by
    /// the tiny isolated `ZoomBadgeOverlay`).
    @Published public private(set) var zoomBadgePercent: Int?

    public var showZoomBadge: Bool { zoomBadgePercent != nil }

    private var bounds: CGRect = .zero
    private weak var state: GridState?

    // MARK: - Internal physics state

    private var panVelocity: CGPoint = .zero
    internal private(set) var panTarget: CGPoint?
    private var isCoasting: Bool = false

    internal private(set) var zoomTarget: CGFloat?
    private var zoomVelocity: CGFloat = 0
    internal private(set) var zoomAnchorOffset: CGSize = .zero
    internal private(set) var isPinching: Bool = false
    internal private(set) var rawPinchZoom: CGFloat = 1.0

    private var isReflowingCells: Bool = false
    private var isEntryAnimating: Bool = false
    private var entryElapsed: TimeInterval = 0
    internal static let entryDuration: TimeInterval = 0.34
    private var isCommitAnimating: Bool = false
    private var commitElapsed: TimeInterval = 0
    internal static let commitDuration: TimeInterval = 0.22

    /// Test hook mirroring `HaloWindow.reduceMotionOverride` and
    /// `StudioBackdropPanel.reduceMotionOverride` so unit tests can exercise
    /// Reduce Motion paths deterministically regardless of host settings.
    internal var reduceMotionOverride: Bool?

    /// Maximum per-step integration delta (41.7 ms ≈ 24 fps floor) so display
    /// hiccups or wake-from-sleep timestamp jumps never overshoot physics.
    private static let maxStepDt: CGFloat = 1.0 / 24.0

    private var lastDisplayDate: TimeInterval?
    private var pauseScheduled: Bool = false
    nonisolated(unsafe) private var pauseTask: Task<Void, Never>?
    nonisolated(unsafe) private var scrollIdleTask: Task<Void, Never>?
    nonisolated(unsafe) private var pinchIdleTask: Task<Void, Never>?
    nonisolated(unsafe) private var zoomBadgeTask: Task<Void, Never>?
    internal private(set) var isScrollingActive: Bool = false
    /// Idle watchdog duration for active trackpad pinches so a dropped
    /// `.ended`/`.cancelled` event cannot strand `isPinching == true`.
    internal var pinchIdleTimeoutNanoseconds: UInt64 = 240_000_000

    private var dragLast: CGPoint?
    private var dragTravel: CGFloat = 0
    private var dragVelocity: CGPoint = .zero
    private var lastDragTime: TimeInterval = 0

    /// Edge-triggered haptic state: true while the live pan sits in the
    /// rubber-band overscroll zone / while the live zoom sits past the soft
    /// min or max limit. `boundaryBump()` fires only on the false → true
    /// edge, so holding at the boundary never buzzes continuously.
    internal private(set) var isPanOverscrolled = false
    internal private(set) var isZoomOverscrolled = false

    public var isDragging: Bool { dragLast != nil }

    /// True while the honeycomb is actively panning, coasting, gliding,
    /// scrolling, or pinching; hover selection pauses so icons sliding under
    /// a stationary cursor don't jitter or steal selection.
    public var isMoving: Bool {
        dragLast != nil
            || isPinching
            || isScrollingActive
            || isCoasting
            || panTarget != nil
            || zoomTarget != nil
    }

    /// True while any physics or visual animation needs the VSync loop.
    public var hasActiveAnimation: Bool {
        isCoasting
            || panTarget != nil
            || zoomTarget != nil
            || isReflowingCells
            || isEntryAnimating
            || isCommitAnimating
            || abs(desiredHoverBlend - hoverBlend) > 0.004
    }

    /// The app currently closest to the viewport center.
    public var centredID: String? {
        guard cells.count == ids.count else { return nil }
        return HoneycombLensGeometry.nearest(in: cells, to: at).map { ids[$0] }
    }

    init(state: GridState) { self.state = state }

    deinit {
        pauseTask?.cancel()
        scrollIdleTask?.cancel()
        pinchIdleTask?.cancel()
        zoomBadgeTask?.cancel()
    }

    /// Test seam returning currently live task handles so unit tests can assert
    /// `deinit` cancels every scheduled timer/task deterministically.
    internal var _activeTasksForTests: [Task<Void, Never>] {
        [pauseTask, scrollIdleTask, pinchIdleTask, zoomBadgeTask].compactMap { $0 }
    }

    /// Test seam to inject edge-case `zoomTarget` values (such as non-finite or
    /// out-of-range targets) when verifying empty-sync settling safety.
    internal func _setZoomTargetForTests(_ target: CGFloat?) {
        zoomTarget = target
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var reduceMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    private var desiredHoverBlend: CGFloat {
        (state?.hoveredBundleID != nil && !isMoving) ? 1 : 0
    }

    // MARK: - Sync & reflow

    /// Synchronize cell coordinates when the filtered app list or layout
    /// metrics change. On search filtering (`animated: true`), existing icons
    /// smoothly glide from their previous world position into their new
    /// hexagonal slot instead of popping.
    public func sync(ids: [String], metrics rawMetrics: HoneycombLensGeometry.Metrics, animated: Bool = false) {
        let metrics = Self.sanitized(rawMetrics)
        let idsChanged = ids != self.ids
        let layoutChanged = ids.count != self.ids.count
            || abs(metrics.iconSize - self.metrics.iconSize) > 0.01
            || abs(metrics.spacing - self.metrics.spacing) > 0.01
            || abs(metrics.stretch.width - self.metrics.stretch.width) > 0.001
            || abs(metrics.stretch.height - self.metrics.stretch.height) > 0.001
            || abs(metrics.maxTilt - self.metrics.maxTilt) > 0.01
            || abs(metrics.rimFade - self.metrics.rimFade) > 0.001
            || abs(metrics.topInset - self.metrics.topInset) > 0.5

        let oldPosByID: [String: CGPoint]
        if animated && !reduceMotion && !self.ids.isEmpty && self.displayCells.count == self.ids.count {
            var map: [String: CGPoint] = [:]
            map.reserveCapacity(self.ids.count)
            for i in self.ids.indices {
                map[self.ids[i]] = self.displayCells[i]
            }
            oldPosByID = map
        } else {
            oldPosByID = [:]
        }

        self.ids = ids
        self.metrics = metrics
        guard idsChanged || layoutChanged else { return }

        let nextCells = HoneycombLensGeometry.cells(
            count: ids.count,
            spacing: metrics.spacing,
            stretch: metrics.stretch
        )
        let nextBounds = HoneycombLensGeometry.bounds(of: nextCells)

        cells = nextCells
        bounds = nextBounds

        if animated && !reduceMotion && !oldPosByID.isEmpty {
            displayCells = ids.enumerated().map { idx, id in
                oldPosByID[id] ?? nextCells[idx]
            }
            isReflowingCells = true
        } else {
            displayCells = nextCells
            isReflowingCells = false
        }

        guard !ids.isEmpty else {
            let pendingZoomTarget = zoomTarget
            stop()
            if let target = pendingZoomTarget, target.isFinite {
                let settled = min(max(target, HoneycombLensGeometry.minZoom), HoneycombLensGeometry.maxZoom)
                zoom = settled
                rawPinchZoom = settled
            }
            at = .zero
            isPanOverscrolled = false
            isZoomOverscrolled = false
            bumpInput()
            return
        }

        if idsChanged {
            clearDragState()
            cancelActiveScrollIdle()
            zoomAnchorOffset = .zero
            settlePinchIfNeeded()
            if reduceMotion, let pendingZoom = zoomTarget {
                let settled: CGFloat
                if pendingZoom.isFinite {
                    settled = min(max(pendingZoom, HoneycombLensGeometry.minZoom), HoneycombLensGeometry.maxZoom)
                } else if zoom.isFinite {
                    settled = min(max(zoom, HoneycombLensGeometry.minZoom), HoneycombLensGeometry.maxZoom)
                } else {
                    settled = 1.0
                }
                zoomTarget = nil
                zoomVelocity = 0
                zoom = settled
                rawPinchZoom = settled
                noteZoomOverscrollIfNeeded()
            }
            let targetIndex = state?.selectedBundleID.flatMap { ids.firstIndex(of: $0) } ?? 0
            let targetPoint = nextCells[targetIndex]
            if state?.selectedBundleID != ids[targetIndex] {
                state?.selectedBundleID = ids[targetIndex]
            }
            if animated && !reduceMotion && hypot(at.x - targetPoint.x, at.y - targetPoint.y) > 0.5 {
                glide(to: targetPoint)
            } else {
                cancelPanMotion()
                at = targetPoint
            }
        } else if !isDragging {
            at = HoneycombLensGeometry.clamp(at, to: nextBounds)
            if let target = panTarget {
                let clampedTarget = HoneycombLensGeometry.clamp(target, to: nextBounds)
                if hypot(at.x - clampedTarget.x, at.y - clampedTarget.y) < 0.25
                    && hypot(panVelocity.x, panVelocity.y) < 2 {
                    at = clampedTarget
                    cancelPanMotion()
                } else {
                    panTarget = clampedTarget
                }
            }
        }
        notePanOverscrollIfNeeded()

        if isReflowingCells {
            wakeDisplay()
        } else {
            pauseDisplayIfIdle()
        }
        bumpInput()
    }

    // MARK: - Entry bloom, commit scatter, and hover wake

    public func startEntryBloom(reduceMotion: Bool) {
        let shouldReduce = reduceMotionOverride ?? reduceMotion
        isCommitAnimating = false
        commitProgress = 0
        commitElapsed = 0
        if shouldReduce {
            isEntryAnimating = false
            entryProgress = 1
            entryElapsed = 0
            pauseDisplayIfIdle()
            bumpInput()
            return
        }
        entryProgress = 0
        entryElapsed = 0
        isEntryAnimating = true
        wakeDisplay()
        bumpInput()
    }

    public func startCommitAnimation(reduceMotion: Bool) {
        let shouldReduce = reduceMotionOverride ?? reduceMotion
        if shouldReduce {
            isEntryAnimating = false
            entryProgress = 1
            entryElapsed = 0
            isCommitAnimating = false
            commitProgress = 1
            commitElapsed = 0
            pauseDisplayIfIdle()
            bumpInput()
            return
        }
        commitProgress = 0
        commitElapsed = 0
        isCommitAnimating = true
        wakeDisplay()
        bumpInput()
    }

    public func notifyHoverChanged() {
        let target = desiredHoverBlend
        if let id = state?.hoveredBundleID {
            lastHoveredID = id
        } else if reduceMotion || hoverBlend == 0 {
            lastHoveredID = nil
        }
        if reduceMotion {
            hoverBlend = target
            if hoverBlend == 0 { lastHoveredID = nil }
            pauseDisplayIfIdle()
        } else if abs(target - hoverBlend) > 0.004 {
            wakeDisplay()
        } else {
            hoverBlend = target
            if hoverBlend == 0 { lastHoveredID = nil }
            pauseDisplayIfIdle()
        }
        bumpInput()
    }

    // MARK: - Allocation-free hit testing

    /// Hit-test a SwiftUI view-coordinate point directly against rendered
    /// honeycomb placements with zero heap allocation.
    public func hitTest(viewPoint: CGPoint, viewSize: CGSize, topSafeInset: CGFloat) -> String? {
        guard !ids.isEmpty,
              displayCells.count == ids.count,
              viewSize.width.isFinite, viewSize.height.isFinite,
              viewSize.width > 0, viewSize.height > 0,
              viewPoint.x.isFinite, viewPoint.y.isFinite,
              topSafeInset.isFinite
        else {
            return nil
        }
        let safeInset = max(0, topSafeInset)
        // Points above the top safe inset belong to the floating chrome band
        // (ProfileTabBar / search pill / running filter pill); zoomed or panned
        // honeycomb icons whose hit circles intrude upward must never hijack
        // hover, clicks, or context menus there.
        guard safeInset < viewSize.height, viewPoint.y >= safeInset else { return nil }
        let effectiveHeight = max(1, viewSize.height - safeInset)
        let centre = CGPoint(x: viewSize.width / 2, y: safeInset + effectiveHeight / 2)
        var hitMetrics = metrics
        hitMetrics.topInset = safeInset

        var best: (index: Int, distance: CGFloat)?
        for i in displayCells.indices {
            let p = HoneycombLensGeometry.place(
                cell: displayCells[i],
                at: at,
                viewSize: viewSize,
                metrics: hitMetrics,
                zoom: zoom,
                centre: centre
            )
            guard p.opacity > 0.15 else { continue }
            let d = hypot(viewPoint.x - p.center.x, viewPoint.y - p.center.y)
            if d <= p.size * 0.54, best == nil || d < best!.distance {
                best = (i, d)
            }
        }
        return best.map { ids[$0.index] }
    }

    // MARK: - Programmatic navigation

    public func centre(on bundleID: String) {
        guard !isDragging,
              let index = ids.firstIndex(of: bundleID),
              index < cells.count
        else { return }
        glide(to: cells[index])
    }

    private func glide(to target: CGPoint) {
        guard target.x.isFinite, target.y.isFinite else { return }
        cancelActiveScrollIdle()
        zoomAnchorOffset = .zero
        settlePinchIfNeeded()
        let clampedTarget = cells.isEmpty ? target : HoneycombLensGeometry.clamp(target, to: bounds)
        if reduceMotion {
            if let pendingZoom = zoomTarget {
                let settled: CGFloat
                if pendingZoom.isFinite {
                    settled = min(max(pendingZoom, HoneycombLensGeometry.minZoom), HoneycombLensGeometry.maxZoom)
                } else if zoom.isFinite {
                    settled = min(max(zoom, HoneycombLensGeometry.minZoom), HoneycombLensGeometry.maxZoom)
                } else {
                    settled = 1.0
                }
                zoomTarget = nil
                zoomVelocity = 0
                zoom = settled
                rawPinchZoom = settled
                noteZoomOverscrollIfNeeded()
            }
            cancelPanMotion()
            at = clampedTarget
            notePanOverscrollIfNeeded()
            pauseDisplayIfIdle()
            bumpInput()
            return
        }
        if hypot(at.x - clampedTarget.x, at.y - clampedTarget.y) < 0.25 && hypot(panVelocity.x, panVelocity.y) < 2 {
            cancelPanMotion()
            at = clampedTarget
            notePanOverscrollIfNeeded()
            pauseDisplayIfIdle()
            bumpInput()
            return
        }
        isCoasting = false
        panTarget = clampedTarget
        wakeDisplay()
    }

    // MARK: - Direct drag + free inertia

    public func drag(to location: CGPoint) {
        guard !cells.isEmpty, location.x.isFinite, location.y.isFinite else { return }
        let time = now
        guard let last = dragLast else {
            cancelPanMotion()
            cancelActiveScrollIdle()
            zoomAnchorOffset = .zero
            settlePinchIfNeeded()
            state?.hoveredBundleID = nil
            dragLast = location
            dragTravel = 0
            dragVelocity = .zero
            lastDragTime = time
            return
        }
        let dx = location.x - last.x
        let dy = location.y - last.y
        dragLast = location
        dragTravel += hypot(dx, dy)

        let invZoom = 1 / max(zoom, 0.1)
        let worldDelta = CGSize(width: -dx * invZoom, height: -dy * invZoom)
        at = HoneycombLensGeometry.pan(at, by: worldDelta, within: bounds)
        notePanOverscrollIfNeeded()

        let dt = CGFloat(time - lastDragTime)
        if dt > 0.0005 {
            let vx = worldDelta.width / dt
            let vy = worldDelta.height / dt
            if vx.isFinite && vy.isFinite {
                let blend: CGFloat = 0.65
                dragVelocity = CGPoint(
                    x: blend * vx + (1 - blend) * dragVelocity.x,
                    y: blend * vy + (1 - blend) * dragVelocity.y
                )
            }
        }
        lastDragTime = time
        bumpInput()
    }

    @discardableResult
    public func endDrag() -> Bool {
        defer {
            clearDragState()
        }
        guard dragLast != nil else { return false }
        if dragTravel < HoneycombLensGeometry.tapSlop {
            snapBackIfOutOfBounds()
            return true
        }
        if reduceMotion {
            cancelPanMotion()
            at = HoneycombLensGeometry.clamp(at, to: bounds)
            notePanOverscrollIfNeeded()
            pauseDisplayIfIdle()
            bumpInput()
            return false
        }
        let stale = (now - lastDragTime) > 0.08
        let speed = hypot(dragVelocity.x, dragVelocity.y)
        if !stale && speed.isFinite && speed > 16 {
            let maxSpeed: CGFloat = 3800 / max(zoom, 0.45)
            let scale = speed > maxSpeed ? maxSpeed / speed : 1
            panVelocity = CGPoint(x: dragVelocity.x * scale, y: dragVelocity.y * scale)
            panTarget = nil
            isCoasting = true
            wakeDisplay()
        } else {
            snapBackIfOutOfBounds()
        }
        return false
    }

    /// Clears an active drag without applying inertia coasting or firing a tap
    /// commit (for example when SwiftUI cancels `DragGesture` without invoking
    /// `.onEnded`, or when a trailing `.onEnded` arrives while interaction is
    /// disabled). Snaps back to bounds only when no other gesture or spring
    /// owns viewport motion.
    public func cancelDrag() {
        guard dragLast != nil else { return }
        clearDragState()
        if !cells.isEmpty && !isScrollingActive && !isPinching && panTarget == nil && zoomTarget == nil {
            snapBackIfOutOfBounds()
        }
    }

    // MARK: - Trackpad 2-finger pan scroll

    public func scroll(
        by delta: CGSize,
        phase: NSEvent.Phase = [],
        momentumPhase: NSEvent.Phase = []
    ) {
        guard !cells.isEmpty, delta.width.isFinite, delta.height.isFinite else { return }
        if delta.width == 0, delta.height == 0,
           phase == .mayBegin || (phase == .cancelled && !isScrollingActive && momentumPhase.isEmpty) {
            return
        }

        clearDragState()
        cancelPanMotion()
        zoomAnchorOffset = .zero
        settlePinchIfNeeded()
        if state?.hoveredBundleID != nil {
            state?.hoveredBundleID = nil
        }

        let gain = Self.trackpadPanGain / max(zoom, 0.1)
        let worldDelta = CGSize(width: -delta.width * gain, height: -delta.height * gain)
        let inMomentum = !momentumPhase.isEmpty && momentumPhase != .ended && momentumPhase != .cancelled

        if worldDelta.width != 0 || worldDelta.height != 0 {
            if inMomentum {
                let clamped = HoneycombLensGeometry.clamp(at, to: bounds)
                if clamped != at {
                    at = HoneycombLensGeometry.pan(
                        at,
                        by: CGSize(width: worldDelta.width * 0.25, height: worldDelta.height * 0.25),
                        within: bounds
                    )
                } else {
                    at = HoneycombLensGeometry.pan(at, by: worldDelta, within: bounds)
                }
            } else {
                at = HoneycombLensGeometry.pan(at, by: worldDelta, within: bounds)
            }
            notePanOverscrollIfNeeded()
            bumpInput()
        }

        if momentumPhase == .ended || momentumPhase == .cancelled {
            cancelActiveScrollIdle()
            snapBackIfOutOfBounds()
            return
        }

        let idleDelayNs: UInt64 = (phase == .ended || phase == .cancelled)
            ? 55_000_000
            : 140_000_000

        isScrollingActive = true
        scrollIdleTask?.cancel()
        scrollIdleTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: idleDelayNs) }
            catch { return }
            guard !Task.isCancelled, let self else { return }
            self.isScrollingActive = false
            self.scrollIdleTask = nil
            self.snapBackIfOutOfBounds()
        }
    }

    // MARK: - Digital Crown Continuous Zoom (Pinch + Scroll Wheel + Keyboard)

    internal static func shouldIgnoreMagnify(
        delta: CGFloat,
        phase: NSEvent.Phase,
        isPinching: Bool
    ) -> Bool {
        if delta == 0 {
            if phase == .mayBegin {
                return true
            }
            if !isPinching && (phase == .stationary || phase.isEmpty) {
                return true
            }
        }
        if !isPinching && (phase == .ended || phase == .cancelled) {
            return true
        }
        return false
    }

    public func magnify(
        by delta: CGFloat,
        phase: NSEvent.Phase,
        anchorOffset: CGSize = .zero
    ) {
        guard !cells.isEmpty,
              delta.isFinite,
              anchorOffset.width.isFinite, anchorOffset.height.isFinite
        else { return }
        guard !Self.shouldIgnoreMagnify(delta: delta, phase: phase, isPinching: isPinching) else {
            return
        }
        let isEnding = (phase == .ended || phase == .cancelled)
        if phase == .began || (!isPinching && !isEnding) {
            clearDragState()
            cancelActiveScrollIdle()
            cancelPanMotion()
            isPinching = true
            zoomTarget = nil
            zoomVelocity = 0
            rawPinchZoom = HoneycombLensGeometry.inverseSoftClampZoom(zoom)
            state?.hoveredBundleID = nil
        }

        if isEnding {
            guard isPinching else { return }
            cancelActivePinchIdle()
            isPinching = false
            let clamped = min(max(zoom, HoneycombLensGeometry.minZoom), HoneycombLensGeometry.maxZoom)
            rawPinchZoom = clamped
            if abs(clamped - zoom) > 0.002 {
                zoomAnchorOffset = anchorOffset
                if reduceMotion {
                    zoomTarget = nil
                    zoomVelocity = 0
                    applyZoom(clamped, anchorOffset: anchorOffset, syncPanOverscroll: false)
                    pauseDisplayIfIdle()
                    bumpInput()
                } else {
                    zoomTarget = clamped
                    wakeDisplay()
                }
            } else if clamped != zoom {
                zoomTarget = nil
                zoomVelocity = 0
                if abs(clamped - zoom) > 0.00001 {
                    applyZoom(clamped, anchorOffset: anchorOffset, syncPanOverscroll: false)
                } else {
                    zoom = clamped
                    noteZoomOverscrollIfNeeded()
                }
                pauseDisplayIfIdle()
                bumpInput()
            }
            if zoomTarget == nil {
                snapBackIfOutOfBounds()
            }
            bumpZoomBadge(target: clamped)
            return
        }

        rawPinchZoom = min(
            max(rawPinchZoom * (1 + delta), HoneycombLensGeometry.rawSoftMinZoom),
            HoneycombLensGeometry.rawSoftMaxZoom
        )
        let nextZoom = HoneycombLensGeometry.softClampZoom(rawPinchZoom)
        applyZoom(nextZoom, anchorOffset: anchorOffset)
        bumpInput()
        bumpZoomBadge()
        schedulePinchIdleWatchdog()
    }

    public func zoomBy(factor: CGFloat, anchorOffset: CGSize = .zero) {
        guard !cells.isEmpty,
              factor.isFinite, factor > 0,
              anchorOffset.width.isFinite, anchorOffset.height.isFinite
        else { return }
        cancelActiveGesturesForKeyboardZoom()
        let base = zoomTarget ?? zoom
        let nextTarget = min(
            max(base * factor, HoneycombLensGeometry.minZoom),
            HoneycombLensGeometry.maxZoom
        )
        zoomAnchorOffset = anchorOffset
        bumpZoomBadge(target: nextTarget)

        if reduceMotion {
            zoomTarget = nil
            zoomVelocity = 0
            applyZoom(nextTarget, anchorOffset: anchorOffset, syncPanOverscroll: false)
            at = HoneycombLensGeometry.clamp(at, to: bounds)
            notePanOverscrollIfNeeded()
            pauseDisplayIfIdle()
            bumpInput()
            return
        }
        zoomTarget = nextTarget
        wakeDisplay()
    }

    public func resetZoom(
        centeringOn bundleID: String? = nil,
        recenterCamera: Bool = true,
        allowAnimationWhenCurrentlyEmpty: Bool = false
    ) {
        cancelActiveGesturesForKeyboardZoom()
        zoomAnchorOffset = .zero
        bumpZoomBadge(target: 1.0)
        let targetCenter: CGPoint?
        if recenterCamera {
            if let bundleID,
               let idx = ids.firstIndex(of: bundleID),
               idx < cells.count {
                targetCenter = cells[idx]
            } else {
                targetCenter = cells.first
            }
        } else {
            targetCenter = nil
        }
        if reduceMotion || (cells.isEmpty && !allowAnimationWhenCurrentlyEmpty) {
            zoomTarget = nil
            zoomVelocity = 0
            zoom = 1.0
            rawPinchZoom = 1.0
            isZoomOverscrolled = false
            if recenterCamera {
                at = targetCenter ?? .zero
            } else if !cells.isEmpty {
                at = HoneycombLensGeometry.clamp(at, to: bounds)
            }
            notePanOverscrollIfNeeded()
            pauseDisplayIfIdle()
            bumpInput()
            return
        }
        zoomTarget = 1.0
        if recenterCamera, let targetCenter {
            panTarget = targetCenter
        }
        wakeDisplay()
    }

    // MARK: - Lifecycle

    public func reset() {
        stop()
        ids = []
        cells = []
        displayCells = []
        bounds = .zero
        at = .zero
        zoom = 1.0
        rawPinchZoom = 1.0
        entryProgress = 1
        entryElapsed = 0
        commitProgress = 0
        commitElapsed = 0
        hoverBlend = 0
        lastHoveredID = nil
        zoomBadgePercent = nil
        isPanOverscrolled = false
        isZoomOverscrolled = false
        bumpInput()
    }

    public func stop() {
        cancelActiveScrollIdle()
        cancelActivePinchIdle()
        zoomBadgeTask?.cancel()
        zoomBadgeTask = nil
        pauseTask?.cancel()
        pauseTask = nil
        pauseScheduled = false
        lastDisplayDate = nil
        clearDragState()
        isPinching = false
        if isReflowingCells && displayCells.count == cells.count {
            displayCells = cells
        }
        isReflowingCells = false
        if isEntryAnimating { entryProgress = 1 }
        isEntryAnimating = false
        entryElapsed = 0
        if isCommitAnimating { commitProgress = 0 }
        isCommitAnimating = false
        commitElapsed = 0
        cancelPanMotion()
        zoomTarget = nil
        zoomVelocity = 0
        zoomAnchorOffset = .zero
        let clampedZoom = zoom.isFinite
            ? min(max(zoom, HoneycombLensGeometry.minZoom), HoneycombLensGeometry.maxZoom)
            : 1.0
        let zoomChanged = clampedZoom != zoom
        if zoomChanged {
            zoom = clampedZoom
        }
        rawPinchZoom = zoom
        var atChanged = false
        if !cells.isEmpty {
            let clampedAt = HoneycombLensGeometry.clamp(at, to: bounds)
            if clampedAt != at {
                at = clampedAt
                atChanged = true
            }
        }
        isPanOverscrolled = false
        isZoomOverscrolled = false
        if state?.hoveredBundleID != nil { state?.hoveredBundleID = nil }
        hoverBlend = 0
        lastHoveredID = nil
        if zoomBadgePercent != nil { zoomBadgePercent = nil }
        if needsDisplayTick { needsDisplayTick = false }
        if zoomChanged || atChanged {
            bumpInput()
        }
    }

    // MARK: - VSync display stepping

    /// Called directly by `TimelineView(.animation)` at exact display VSync
    /// (60 / 120 Hz) right before drawing the Metal `Canvas`. Mutates ONLY
    /// non-`@Published` simulation fields so SwiftUI performs zero view diffing.
    public func stepDisplay(at date: Date) {
        let t = date.timeIntervalSinceReferenceDate
        guard t.isFinite else { return }

        let dt: CGFloat
        if let last = lastDisplayDate {
            let raw = t - last
            if raw <= 0 {
                // Non-monotonic or duplicate display-link timestamp: re-anchor
                // on backwards jumps without stepping physics negatively.
                if raw < 0 { lastDisplayDate = t }
                dt = 0
            } else {
                dt = CGFloat(min(raw, Double(Self.maxStepDt)))
                lastDisplayDate = t
            }
        } else {
            dt = 1.0 / 120.0
            lastDisplayDate = t
        }

        let stillActive = advance(dt: dt)
        if !stillActive && !pauseScheduled {
            pauseScheduled = true
            pauseTask?.cancel()
            pauseTask = Task { @MainActor [weak self] in
                guard !Task.isCancelled, let self else { return }
                self.pauseScheduled = false
                self.pauseTask = nil
                if !self.hasActiveAnimation && self.needsDisplayTick {
                    self.needsDisplayTick = false
                    self.lastDisplayDate = nil
                }
            }
        }
    }

    /// Deterministic physics & visual-animation step (used both by VSync
    /// `stepDisplay` and unit tests). Returns `true` while motion continues.
    @discardableResult
    public func advance(dt rawDt: CGFloat) -> Bool {
        guard rawDt.isFinite, rawDt > 0 else {
            return hasActiveAnimation
        }
        let dt = min(rawDt, Self.maxStepDt)

        if reduceMotion {
            settleActiveMotionForReduceMotion()
            return false
        }

        var active = false

        // 1. Zoom spring
        if let zTarget = zoomTarget {
            let step = HoneycombLensGeometry.springStep(
                value: zoom,
                velocity: zoomVelocity,
                target: zTarget,
                omega: HoneycombLensGeometry.zoomSpringOmega,
                dt: dt
            )
            zoomVelocity = step.velocity
            if abs(step.value - zTarget) < 0.0008 && abs(zoomVelocity) < 0.005 {
                applyZoom(zTarget, anchorOffset: zoomAnchorOffset, syncPanOverscroll: false)
                zoomTarget = nil
                zoomVelocity = 0
                if !isDragging && !isScrollingActive && panTarget == nil && !isCoasting {
                    let clamped = HoneycombLensGeometry.clamp(at, to: bounds)
                    if hypot(clamped.x - at.x, clamped.y - at.y) > 0.25 {
                        panTarget = clamped
                        active = true
                    } else if clamped != at {
                        at = clamped
                    }
                }
                notePanOverscrollIfNeeded()
            } else {
                applyZoom(step.value, anchorOffset: zoomAnchorOffset)
                active = true
            }
        }

        // 2. Programmatic glide or boundary return spring
        if let target = panTarget {
            let omega = isOutsideBounds(at)
                ? HoneycombLensGeometry.boundarySpringOmega
                : HoneycombLensGeometry.glideSpringOmega
            let sx = HoneycombLensGeometry.springStep(
                value: at.x, velocity: panVelocity.x, target: target.x, omega: omega, dt: dt
            )
            let sy = HoneycombLensGeometry.springStep(
                value: at.y, velocity: panVelocity.y, target: target.y, omega: omega, dt: dt
            )
            at = CGPoint(x: sx.value, y: sy.value)
            panVelocity = CGPoint(x: sx.velocity, y: sy.velocity)
            if hypot(at.x - target.x, at.y - target.y) < 0.25
                && hypot(panVelocity.x, panVelocity.y) < 2.0 {
                at = target
                panVelocity = .zero
                panTarget = nil
            } else {
                active = true
            }
        } else if isCoasting {
            // 3. Free inertial coasting with smooth exponential decay;
            //    seamlessly hands off to boundary spring if overscrolled.
            let clamped = HoneycombLensGeometry.clamp(at, to: bounds)
            let outX = at.x != clamped.x
            let outY = at.y != clamped.y

            var nextX = at.x
            var nextY = at.y
            var vx = panVelocity.x
            var vy = panVelocity.y

            if outX {
                let sx = HoneycombLensGeometry.springStep(
                    value: at.x, velocity: vx, target: clamped.x,
                    omega: HoneycombLensGeometry.boundarySpringOmega, dt: dt
                )
                nextX = sx.value
                vx = sx.velocity
            } else {
                let k = HoneycombLensGeometry.inertiaDecay
                let decay = exp(-k * dt)
                nextX = at.x + vx * (1 - decay) / k
                vx *= decay
            }

            if outY {
                let sy = HoneycombLensGeometry.springStep(
                    value: at.y, velocity: vy, target: clamped.y,
                    omega: HoneycombLensGeometry.boundarySpringOmega, dt: dt
                )
                nextY = sy.value
                vy = sy.velocity
            } else {
                let k = HoneycombLensGeometry.inertiaDecay
                let decay = exp(-k * dt)
                nextY = at.y + vy * (1 - decay) / k
                vy *= decay
            }

            at = CGPoint(x: nextX, y: nextY)
            panVelocity = CGPoint(x: vx, y: vy)

            let finalClamped = HoneycombLensGeometry.clamp(at, to: bounds)
            let outDist = hypot(at.x - finalClamped.x, at.y - finalClamped.y)
            let speed = hypot(vx, vy)
            if outDist < 0.25 && speed < 8 {
                if outDist > 0 { at = finalClamped }
                panVelocity = .zero
                isCoasting = false
            } else {
                active = true
            }
        }
        // Inertial coasting can overshoot into the rubber band, and the
        // boundary / glide springs can carry `at` back inside; keep the
        // edge-triggered haptic state in lockstep either way.
        if panTarget != nil || isCoasting || isPanOverscrolled {
            notePanOverscrollIfNeeded()
        }

        // 4. Smooth per-cell search reflow interpolation
        if isReflowingCells && displayCells.count == cells.count {
            let alpha = 1 - exp(-18 * dt)
            var maxErr: CGFloat = 0
            for i in cells.indices {
                let dx = cells[i].x - displayCells[i].x
                let dy = cells[i].y - displayCells[i].y
                let err = hypot(dx, dy)
                if err < 0.25 {
                    displayCells[i] = cells[i]
                } else {
                    displayCells[i] = CGPoint(
                        x: displayCells[i].x + dx * alpha,
                        y: displayCells[i].y + dy * alpha
                    )
                    if err > maxErr { maxErr = err }
                }
            }
            if maxErr < 0.25 {
                isReflowingCells = false
            } else {
                active = true
            }
        }

        // 5. Entry radial bloom
        if isEntryAnimating {
            entryElapsed += Double(dt)
            let raw = CGFloat(min(max(entryElapsed / Self.entryDuration, 0), 1))
            if raw >= 1 {
                entryProgress = 1
                entryElapsed = Self.entryDuration
                isEntryAnimating = false
            } else {
                entryProgress = raw
                active = true
            }
        }

        // 6. Commit zoom-to-launch scatter
        if isCommitAnimating {
            commitElapsed += Double(dt)
            let raw = CGFloat(min(max(commitElapsed / Self.commitDuration, 0), 1))
            if raw >= 1 {
                commitProgress = 1
                commitElapsed = Self.commitDuration
                isCommitAnimating = false
            } else {
                commitProgress = raw
                active = true
            }
        }

        // 7. Smooth hover lift & neighbor repulsion blend
        let hoverTarget = desiredHoverBlend
        if abs(hoverTarget - hoverBlend) > 0.004 {
            let rate: CGFloat = hoverTarget > hoverBlend ? 22 : 16
            hoverBlend += (hoverTarget - hoverBlend) * (1 - exp(-rate * dt))
            if abs(hoverTarget - hoverBlend) <= 0.004 {
                hoverBlend = hoverTarget
                if hoverBlend == 0 { lastHoveredID = nil }
            } else {
                active = true
            }
        } else if hoverBlend != hoverTarget {
            hoverBlend = hoverTarget
            if hoverBlend == 0 { lastHoveredID = nil }
        }

        return active
    }

    // MARK: - Helpers

    /// Snap any in-flight physics/visual animations to their settled endpoints
    /// when Reduce Motion becomes active mid-flight (zero `@Published` writes
    /// so it stays safe to call inside `advance(dt:)`).
    private func settleActiveMotionForReduceMotion() {
        let wasPinching = isPinching
        cancelActivePinchIdle()
        isPinching = false

        if let zTarget = zoomTarget {
            let rawTarget = zTarget.isFinite ? zTarget : (zoom.isFinite ? zoom : 1.0)
            let settled = min(max(rawTarget, HoneycombLensGeometry.minZoom), HoneycombLensGeometry.maxZoom)
            if zoom.isFinite && zoom > 0 {
                applyZoom(settled, anchorOffset: zoomAnchorOffset, syncPanOverscroll: false)
            }
            if zoom != settled {
                zoom = settled
            }
        } else if !zoom.isFinite {
            zoom = 1.0
        } else if zoom < HoneycombLensGeometry.minZoom || zoom > HoneycombLensGeometry.maxZoom {
            zoom = min(max(zoom, HoneycombLensGeometry.minZoom), HoneycombLensGeometry.maxZoom)
        }
        zoomTarget = nil
        zoomVelocity = 0
        zoomAnchorOffset = .zero
        rawPinchZoom = zoom
        noteZoomOverscrollIfNeeded()

        if let target = panTarget {
            at = cells.isEmpty ? target : HoneycombLensGeometry.clamp(target, to: bounds)
            cancelPanMotion()
        } else if isCoasting {
            at = HoneycombLensGeometry.clamp(at, to: bounds)
            cancelPanMotion()
        } else if !isDragging && !isScrollingActive && !cells.isEmpty {
            at = HoneycombLensGeometry.clamp(at, to: bounds)
        }
        if isReflowingCells {
            displayCells = cells
            isReflowingCells = false
        }
        if isEntryAnimating {
            entryProgress = 1
            isEntryAnimating = false
        }
        entryElapsed = 0
        if isCommitAnimating {
            commitProgress = 1
            isCommitAnimating = false
        }
        commitElapsed = 0
        hoverBlend = desiredHoverBlend
        if hoverBlend == 0 { lastHoveredID = nil }
        notePanOverscrollIfNeeded()

        if zoomBadgePercent != nil && (wasPinching || zoomBadgeTask == nil) {
            let settledZoom = zoom
            zoomBadgeTask?.cancel()
            zoomBadgeTask = Task { @MainActor [weak self] in
                guard !Task.isCancelled, let self, !self.isPinching else { return }
                self.bumpZoomBadge(target: settledZoom)
            }
        }
    }

    private func wakeDisplay() {
        pauseTask?.cancel()
        pauseTask = nil
        pauseScheduled = false
        if !needsDisplayTick {
            lastDisplayDate = nil
            needsDisplayTick = true
        }
    }

    private func pauseDisplayIfIdle() {
        guard !hasActiveAnimation else { return }
        pauseTask?.cancel()
        pauseTask = nil
        pauseScheduled = false
        lastDisplayDate = nil
        if needsDisplayTick { needsDisplayTick = false }
    }

    private func bumpInput() {
        inputRevision &+= 1
    }

    private func snapBackIfOutOfBounds() {
        let clamped = HoneycombLensGeometry.clamp(at, to: bounds)
        guard hypot(clamped.x - at.x, clamped.y - at.y) > 0.25 else {
            if clamped != at {
                cancelPanMotion()
                at = clamped
                notePanOverscrollIfNeeded()
                pauseDisplayIfIdle()
                bumpInput()
            } else {
                notePanOverscrollIfNeeded()
            }
            return
        }
        if reduceMotion {
            cancelPanMotion()
            at = clamped
            notePanOverscrollIfNeeded()
            pauseDisplayIfIdle()
            bumpInput()
            return
        }
        isCoasting = false
        panTarget = clamped
        notePanOverscrollIfNeeded()
        wakeDisplay()
    }

    /// Fires `boundaryBump()` exactly once when the pan enters the
    /// rubber-band overscroll zone, and clears the edge latch as soon as a
    /// spring or reduced-motion snap returns `at` inside the bounds.
    private func notePanOverscrollIfNeeded() {
        let overscrolled = !cells.isEmpty && isOutsideBounds(at)
        guard overscrolled != isPanOverscrolled else { return }
        isPanOverscrolled = overscrolled
        if overscrolled { HapticFeedback.boundaryBump() }
    }

    /// Fires `boundaryBump()` exactly once when the live zoom crosses past
    /// `minZoom` / `maxZoom` into the rubber-band zone, and clears the latch
    /// when the spring pulls it back into range.
    private func noteZoomOverscrollIfNeeded() {
        let overscrolled = zoom < HoneycombLensGeometry.minZoom - 0.0005
            || zoom > HoneycombLensGeometry.maxZoom + 0.0005
        guard overscrolled != isZoomOverscrolled else { return }
        isZoomOverscrolled = overscrolled
        if overscrolled { HapticFeedback.boundaryBump() }
    }

    private func clearDragState() {
        dragLast = nil
        dragTravel = 0
        dragVelocity = .zero
    }

    private func cancelPanMotion() {
        panTarget = nil
        isCoasting = false
        panVelocity = .zero
    }

    private func cancelActiveScrollIdle() {
        scrollIdleTask?.cancel()
        scrollIdleTask = nil
        isScrollingActive = false
    }

    private func cancelActivePinchIdle() {
        pinchIdleTask?.cancel()
        pinchIdleTask = nil
    }

    private func schedulePinchIdleWatchdog() {
        let timeoutNs = pinchIdleTimeoutNanoseconds
        pinchIdleTask?.cancel()
        pinchIdleTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: timeoutNs) }
            catch { return }
            guard !Task.isCancelled, let self, self.isPinching else { return }
            self.pinchIdleTask = nil
            self.settlePinchIfNeeded()
            if self.zoomTarget == nil {
                self.snapBackIfOutOfBounds()
            }
        }
    }

    private func settlePinchIfNeeded() {
        cancelActivePinchIdle()
        guard isPinching else { return }
        isPinching = false
        zoomAnchorOffset = .zero
        let clamped = zoom.isFinite
            ? min(max(zoom, HoneycombLensGeometry.minZoom), HoneycombLensGeometry.maxZoom)
            : 1.0
        rawPinchZoom = clamped
        if abs(clamped - zoom) > 0.002 {
            if reduceMotion {
                zoomTarget = nil
                zoomVelocity = 0
                zoom = clamped
                noteZoomOverscrollIfNeeded()
                pauseDisplayIfIdle()
                bumpInput()
            } else {
                zoomTarget = clamped
                zoomVelocity = 0
                wakeDisplay()
            }
        } else if clamped != zoom {
            zoomTarget = nil
            zoomVelocity = 0
            zoom = clamped
            noteZoomOverscrollIfNeeded()
            pauseDisplayIfIdle()
            bumpInput()
        }
        if zoomBadgePercent != nil {
            bumpZoomBadge(target: clamped)
        }
    }

    private func cancelActiveGesturesForKeyboardZoom() {
        cancelActiveScrollIdle()
        cancelActivePinchIdle()
        isPinching = false
        clearDragState()
        cancelPanMotion()
        if state?.hoveredBundleID != nil {
            state?.hoveredBundleID = nil
        }
    }

    private func applyZoom(
        _ nextZoom: CGFloat,
        anchorOffset: CGSize,
        syncPanOverscroll: Bool = true
    ) {
        guard nextZoom.isFinite, nextZoom > 0 else { return }
        let safeAnchor = (anchorOffset.width.isFinite && anchorOffset.height.isFinite) ? anchorOffset : .zero
        let oldZoom = zoom
        guard abs(nextZoom - oldZoom) > 0.00001 else { return }
        let nextAt = HoneycombLensGeometry.zoomAnchorPan(
            at: at,
            oldZoom: oldZoom,
            newZoom: nextZoom,
            anchorOffset: safeAnchor
        )
        if nextAt.x.isFinite && nextAt.y.isFinite {
            at = nextAt
        }
        zoom = nextZoom
        noteZoomOverscrollIfNeeded()
        if syncPanOverscroll {
            notePanOverscrollIfNeeded()
        }
    }

    private func bumpZoomBadge(target: CGFloat? = nil) {
        let displayZoom = target ?? zoom
        guard displayZoom.isFinite else { return }
        let pct = Int((displayZoom * 100).rounded())
        if abs(displayZoom - 1.0) > 0.02 {
            if zoomBadgePercent != pct { zoomBadgePercent = pct }
        } else if zoomBadgePercent != nil {
            if zoomBadgePercent != pct { zoomBadgePercent = pct }
        } else {
            zoomBadgeTask?.cancel()
            zoomBadgeTask = nil
            return
        }
        zoomBadgeTask?.cancel()
        if isPinching {
            zoomBadgeTask = nil
            return
        }
        zoomBadgeTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 850_000_000) }
            catch { return }
            guard !Task.isCancelled, let self, !self.isPinching else { return }
            self.zoomBadgeTask = nil
            if self.reduceMotion {
                self.zoomBadgePercent = nil
            } else {
                withAnimation(.easeOut(duration: 0.22)) {
                    self.zoomBadgePercent = nil
                }
            }
        }
    }

    private static func sanitized(_ metrics: HoneycombLensGeometry.Metrics) -> HoneycombLensGeometry.Metrics {
        if metrics.iconSize.isFinite && metrics.iconSize > 0
            && metrics.spacing.isFinite && metrics.spacing > 0
            && metrics.stretch.width.isFinite
            && metrics.stretch.width >= 0.01 && metrics.stretch.width <= HoneycombLensGeometry.maxStretch
            && metrics.stretch.height.isFinite
            && metrics.stretch.height >= 0.01 && metrics.stretch.height <= HoneycombLensGeometry.maxStretch
            && metrics.maxTilt.isFinite && metrics.maxTilt >= 0 && metrics.maxTilt <= 60
            && metrics.rimFade.isFinite && metrics.rimFade >= 0 && metrics.rimFade <= 0.95
            && metrics.topInset.isFinite && metrics.topInset >= 0
        {
            return metrics
        }
        let iconSize = (metrics.iconSize.isFinite && metrics.iconSize > 0)
            ? metrics.iconSize
            : HoneycombLensGeometry.baseIconSize
        let spacing = (metrics.spacing.isFinite && metrics.spacing > 0)
            ? metrics.spacing
            : HoneycombLensGeometry.baseSpacing
        let stretchW = (metrics.stretch.width.isFinite && metrics.stretch.width > 0)
            ? min(max(metrics.stretch.width, 0.01), HoneycombLensGeometry.maxStretch)
            : 1
        let stretchH = (metrics.stretch.height.isFinite && metrics.stretch.height > 0)
            ? min(max(metrics.stretch.height, 0.01), HoneycombLensGeometry.maxStretch)
            : 1
        return HoneycombLensGeometry.Metrics(
            iconSize: iconSize,
            spacing: spacing,
            stretch: CGSize(width: stretchW, height: stretchH),
            maxTilt: metrics.maxTilt.isFinite ? metrics.maxTilt : HoneycombLensGeometry.maxTilt,
            rimFade: metrics.rimFade.isFinite ? metrics.rimFade : HoneycombGeometry.rimDepthDefault,
            topInset: metrics.topInset.isFinite ? metrics.topInset : 0
        )
    }

    private func isOutsideBounds(_ p: CGPoint) -> Bool {
        p.x < bounds.minX || p.x > bounds.maxX || p.y < bounds.minY || p.y > bounds.maxY
    }
}
