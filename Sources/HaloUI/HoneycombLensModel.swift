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
    public private(set) var activeHoverCenter: CGPoint?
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
    private var panTarget: CGPoint?
    private var isCoasting: Bool = false

    private var zoomTarget: CGFloat?
    private var zoomVelocity: CGFloat = 0
    private var zoomAnchorOffset: CGSize = .zero
    private var isPinching: Bool = false
    private var rawPinchZoom: CGFloat = 1.0

    private var isReflowingCells: Bool = false
    private var isEntryAnimating: Bool = false
    private var entryStartTime: TimeInterval = 0
    private let entryDuration: TimeInterval = 0.34
    private var isCommitAnimating: Bool = false
    private var commitStartTime: TimeInterval = 0
    private let commitDuration: TimeInterval = 0.22

    private var lastDisplayDate: TimeInterval = 0
    private var pauseScheduled: Bool = false
    private var scrollIdleTask: Task<Void, Never>?
    private var zoomBadgeTask: Task<Void, Never>?
    private var isScrollingActive: Bool = false

    private var dragLast: CGPoint?
    private var dragTravel: CGFloat = 0
    private var dragVelocity: CGPoint = .zero
    private var lastDragTime: TimeInterval = 0

    /// Edge-triggered haptic state: true while the live pan sits in the
    /// rubber-band overscroll zone / while the live zoom sits past the soft
    /// min or max limit. `boundaryBump()` fires only on the false → true
    /// edge, so holding at the boundary never buzzes continuously.
    private var isPanOverscrolled = false
    private var isZoomOverscrolled = false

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
            || (state?.hoveredBundleID != nil && hoverBlend < 0.995)
            || (state?.hoveredBundleID == nil && hoverBlend > 0.005)
    }

    /// The app currently closest to the viewport center.
    public var centredID: String? {
        HoneycombLensGeometry.nearest(in: cells, to: at).map { ids[$0] }
    }

    init(state: GridState) { self.state = state }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: - Sync & reflow

    /// Synchronize cell coordinates when the filtered app list or layout
    /// metrics change. On search filtering (`animated: true`), existing icons
    /// smoothly glide from their previous world position into their new
    /// hexagonal slot instead of popping.
    public func sync(ids: [String], metrics: HoneycombLensGeometry.Metrics, animated: Bool = false) {
        let idsChanged = ids != self.ids
        let layoutChanged = ids.count != self.ids.count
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
            stop()
            at = .zero
            isPanOverscrolled = false
            isZoomOverscrolled = false
            bumpInput()
            return
        }

        if idsChanged {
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
        }
        notePanOverscrollIfNeeded()

        if isReflowingCells { wakeDisplay() }
        bumpInput()
    }

    // MARK: - Entry bloom, commit scatter, and hover wake

    public func startEntryBloom(reduceMotion: Bool) {
        isCommitAnimating = false
        commitProgress = 0
        if reduceMotion {
            isEntryAnimating = false
            entryProgress = 1
            bumpInput()
            return
        }
        entryProgress = 0
        entryStartTime = now
        isEntryAnimating = true
        wakeDisplay()
        bumpInput()
    }

    public func startCommitAnimation(reduceMotion: Bool) {
        if reduceMotion {
            isCommitAnimating = false
            commitProgress = 1
            bumpInput()
            return
        }
        commitProgress = 0
        commitStartTime = now
        isCommitAnimating = true
        wakeDisplay()
        bumpInput()
    }

    public func notifyHoverChanged() {
        if let id = state?.hoveredBundleID {
            lastHoveredID = id
        }
        if reduceMotion {
            hoverBlend = state?.hoveredBundleID == nil ? 0 : 1
        } else {
            wakeDisplay()
        }
        bumpInput()
    }

    // MARK: - Allocation-free hit testing

    /// Hit-test a SwiftUI view-coordinate point directly against rendered
    /// honeycomb placements with zero heap allocation.
    public func hitTest(viewPoint: CGPoint, viewSize: CGSize, topSafeInset: CGFloat) -> String? {
        guard !ids.isEmpty, displayCells.count == ids.count, viewSize.width > 0, viewSize.height > 0 else {
            return nil
        }
        let effectiveHeight = max(1, viewSize.height - topSafeInset)
        let centre = CGPoint(x: viewSize.width / 2, y: topSafeInset + effectiveHeight / 2)
        var hitMetrics = metrics
        hitMetrics.topInset = topSafeInset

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
        scrollIdleTask?.cancel()
        scrollIdleTask = nil
        isScrollingActive = false
        if reduceMotion {
            cancelPanMotion()
            at = target
            bumpInput()
            return
        }
        if hypot(at.x - target.x, at.y - target.y) < 0.25 && hypot(panVelocity.x, panVelocity.y) < 2 {
            cancelPanMotion()
            at = target
            bumpInput()
            return
        }
        isCoasting = false
        panTarget = target
        wakeDisplay()
    }

    // MARK: - Direct drag + free inertia

    public func drag(to location: CGPoint) {
        let time = now
        guard let last = dragLast else {
            cancelPanMotion()
            scrollIdleTask?.cancel()
            scrollIdleTask = nil
            isScrollingActive = false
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
            let blend: CGFloat = 0.65
            dragVelocity = CGPoint(
                x: blend * vx + (1 - blend) * dragVelocity.x,
                y: blend * vy + (1 - blend) * dragVelocity.y
            )
        }
        lastDragTime = time
        bumpInput()
    }

    @discardableResult
    public func endDrag() -> Bool {
        defer { dragLast = nil }
        guard dragLast != nil else { return false }
        if dragTravel < HoneycombLensGeometry.tapSlop {
            snapBackIfOutOfBounds()
            return true
        }
        let stale = (now - lastDragTime) > 0.08
        let speed = hypot(dragVelocity.x, dragVelocity.y)
        if reduceMotion {
            at = HoneycombLensGeometry.clamp(at, to: bounds)
            notePanOverscrollIfNeeded()
            bumpInput()
            return false
        }
        if !stale && speed > 16 {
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

    // MARK: - Trackpad 2-finger pan scroll

    public func scroll(
        by delta: CGSize,
        phase: NSEvent.Phase = [],
        momentumPhase: NSEvent.Phase = []
    ) {
        guard !cells.isEmpty else { return }
        if phase == .mayBegin, delta.width == 0, delta.height == 0 {
            return
        }

        panTarget = nil
        isCoasting = false
        panVelocity = .zero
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
            isScrollingActive = false
            scrollIdleTask?.cancel()
            scrollIdleTask = nil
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

    public func magnify(
        by delta: CGFloat,
        phase: NSEvent.Phase,
        anchorOffset: CGSize = .zero
    ) {
        guard !cells.isEmpty else { return }
        if phase == .began || !isPinching {
            isPinching = true
            zoomTarget = nil
            zoomVelocity = 0
            rawPinchZoom = zoom
            state?.hoveredBundleID = nil
        }

        if phase == .ended || phase == .cancelled {
            isPinching = false
            let clamped = min(max(zoom, HoneycombLensGeometry.minZoom), HoneycombLensGeometry.maxZoom)
            if abs(clamped - zoom) > 0.002 {
                zoomAnchorOffset = anchorOffset
                if reduceMotion {
                    applyZoom(clamped, anchorOffset: anchorOffset)
                    bumpInput()
                } else {
                    zoomTarget = clamped
                    wakeDisplay()
                }
            }
            snapBackIfOutOfBounds()
            bumpZoomBadge()
            return
        }

        rawPinchZoom = max(0.15, rawPinchZoom * (1 + delta))
        let nextZoom = HoneycombLensGeometry.softClampZoom(rawPinchZoom)
        applyZoom(nextZoom, anchorOffset: anchorOffset)
        bumpInput()
        bumpZoomBadge()
    }

    public func zoomBy(factor: CGFloat, anchorOffset: CGSize = .zero) {
        guard !cells.isEmpty, factor > 0 else { return }
        let base = zoomTarget ?? zoom
        let nextTarget = min(
            max(base * factor, HoneycombLensGeometry.minZoom),
            HoneycombLensGeometry.maxZoom
        )
        zoomAnchorOffset = anchorOffset
        state?.hoveredBundleID = nil
        bumpZoomBadge(target: nextTarget)

        if reduceMotion {
            zoomTarget = nil
            zoomVelocity = 0
            applyZoom(nextTarget, anchorOffset: anchorOffset)
            at = HoneycombLensGeometry.clamp(at, to: bounds)
            bumpInput()
            return
        }
        zoomTarget = nextTarget
        wakeDisplay()
    }

    public func resetZoom() {
        zoomAnchorOffset = .zero
        bumpZoomBadge(target: 1.0)
        if reduceMotion {
            cancelPanMotion()
            zoomTarget = nil
            zoomVelocity = 0
            zoom = 1.0
            isZoomOverscrolled = false
            at = cells.first ?? .zero
            bumpInput()
            return
        }
        zoomTarget = 1.0
        if let first = cells.first {
            panTarget = first
            isCoasting = false
        }
        wakeDisplay()
    }

    // MARK: - Lifecycle

    public func reset() {
        stop()
        dragLast = nil
        isPinching = false
        isScrollingActive = false
        ids = []
        cells = []
        displayCells = []
        bounds = .zero
        at = .zero
        zoom = 1.0
        rawPinchZoom = 1.0
        entryProgress = 1
        commitProgress = 0
        hoverBlend = 0
        activeHoverCenter = nil
        lastHoveredID = nil
        zoomBadgePercent = nil
        isPanOverscrolled = false
        isZoomOverscrolled = false
        bumpInput()
    }

    public func stop() {
        scrollIdleTask?.cancel()
        scrollIdleTask = nil
        zoomBadgeTask?.cancel()
        zoomBadgeTask = nil
        isScrollingActive = false
        isPinching = false
        isReflowingCells = false
        isEntryAnimating = false
        isCommitAnimating = false
        cancelPanMotion()
        zoomTarget = nil
        zoomVelocity = 0
        if needsDisplayTick { needsDisplayTick = false }
    }

    // MARK: - VSync display stepping

    /// Called directly by `TimelineView(.animation)` at exact display VSync
    /// (60 / 120 Hz) right before drawing the Metal `Canvas`. Mutates ONLY
    /// non-`@Published` simulation fields so SwiftUI performs zero view diffing.
    public func stepDisplay(at date: Date) {
        let t = date.timeIntervalSinceReferenceDate
        let dt: CGFloat
        if lastDisplayDate > 0 {
            dt = CGFloat(min(max(t - lastDisplayDate, 1.0 / 240.0), 1.0 / 24.0))
        } else {
            dt = 1.0 / 120.0
        }
        lastDisplayDate = t

        let stillActive = advance(dt: dt)
        if !stillActive && !pauseScheduled {
            pauseScheduled = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pauseScheduled = false
                if !self.hasActiveAnimation && self.needsDisplayTick {
                    self.needsDisplayTick = false
                    self.lastDisplayDate = 0
                }
            }
        }
    }

    /// Deterministic physics & visual-animation step (used both by VSync
    /// `stepDisplay` and unit tests). Returns `true` while motion continues.
    @discardableResult
    public func advance(dt: CGFloat) -> Bool {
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
                applyZoom(zTarget, anchorOffset: zoomAnchorOffset)
                zoomTarget = nil
                zoomVelocity = 0
                if !isDragging && panTarget == nil && !isCoasting {
                    let clamped = HoneycombLensGeometry.clamp(at, to: bounds)
                    if hypot(clamped.x - at.x, clamped.y - at.y) > 0.25 {
                        panTarget = clamped
                        active = true
                    }
                }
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
            let elapsed = now - entryStartTime
            let raw = CGFloat(min(max(elapsed / entryDuration, 0), 1))
            entryProgress = raw
            if raw >= 1 {
                isEntryAnimating = false
            } else {
                active = true
            }
        }

        // 6. Commit zoom-to-launch scatter
        if isCommitAnimating {
            let elapsed = now - commitStartTime
            let raw = CGFloat(min(max(elapsed / commitDuration, 0), 1))
            commitProgress = raw
            if raw >= 1 {
                isCommitAnimating = false
            } else {
                active = true
            }
        }

        // 7. Smooth hover lift & neighbor repulsion blend
        let hoverTarget: CGFloat = (state?.hoveredBundleID != nil && !isMoving) ? 1 : 0
        if abs(hoverTarget - hoverBlend) > 0.004 {
            let rate: CGFloat = hoverTarget > hoverBlend ? 22 : 16
            hoverBlend += (hoverTarget - hoverBlend) * (1 - exp(-rate * dt))
            if abs(hoverTarget - hoverBlend) <= 0.004 {
                hoverBlend = hoverTarget
                if hoverBlend == 0 { lastHoveredID = nil }
            } else {
                active = true
            }
        }

        return active
    }

    // MARK: - Helpers

    private func wakeDisplay() {
        if !needsDisplayTick {
            lastDisplayDate = 0
            needsDisplayTick = true
        }
    }

    private func bumpInput() {
        inputRevision &+= 1
    }

    private func snapBackIfOutOfBounds() {
        let clamped = HoneycombLensGeometry.clamp(at, to: bounds)
        guard hypot(clamped.x - at.x, clamped.y - at.y) > 0.25 else { return }
        if reduceMotion {
            cancelPanMotion()
            at = clamped
            notePanOverscrollIfNeeded()
            bumpInput()
            return
        }
        isCoasting = false
        panTarget = clamped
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

    private func cancelPanMotion() {
        panTarget = nil
        isCoasting = false
        panVelocity = .zero
    }

    private func applyZoom(_ nextZoom: CGFloat, anchorOffset: CGSize) {
        let oldZoom = zoom
        guard abs(nextZoom - oldZoom) > 0.00001 else { return }
        at = HoneycombLensGeometry.zoomAnchorPan(
            at: at,
            oldZoom: oldZoom,
            newZoom: nextZoom,
            anchorOffset: anchorOffset
        )
        zoom = nextZoom
        noteZoomOverscrollIfNeeded()
    }

    private func bumpZoomBadge(target: CGFloat? = nil) {
        let displayZoom = target ?? zoom
        let pct = Int((displayZoom * 100).rounded())
        if abs(displayZoom - 1.0) > 0.02 {
            if zoomBadgePercent != pct { zoomBadgePercent = pct }
        }
        zoomBadgeTask?.cancel()
        zoomBadgeTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 850_000_000) }
            catch { return }
            guard !Task.isCancelled, let self, !self.isPinching else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                self.zoomBadgePercent = nil
            }
        }
    }

    private func isOutsideBounds(_ p: CGPoint) -> Bool {
        p.x < bounds.minX || p.x > bounds.maxX || p.y < bounds.minY || p.y > bounds.maxY
    }
}
