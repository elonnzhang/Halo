import CoreGraphics
import Foundation

/// Pure geometry for the ALL watchOS Launchpad honeycomb.
///
/// Models a hexagonal app field viewed through a watchOS-style curved glass
/// viewport: icons across the generous central plateau render crisp and
/// undistorted (`squash == 1`), while icons entering the rounded perimeter
/// bezel smoothly scale down, tuck inward along the bezel normal (without
/// overlapping), and dissolve cleanly at the horizon.
public enum HoneycombLensGeometry {
    /// Canonical icon footprint and hex pitch at 1× zoom & 1× panel scale.
    public static let baseIconSize: CGFloat = 76
    public static let baseSpacing: CGFloat = 100

    /// Continuous Digital Crown zoom bounds.
    public static let minZoom: CGFloat = 0.45
    public static let maxZoom: CGFloat = 1.65
    public static let zoomRange: ClosedRange<CGFloat> = minZoom...maxZoom
    /// Soft outer limits during a live pinch before rubber-band release snaps back.
    public static let softMinZoom: CGFloat = 0.34
    public static let softMaxZoom: CGFloat = 1.90

    /// Rubber-band drag resistance past the honeycomb's bounds.
    public static let rubber: CGFloat = 0.35
    /// Exact pre-rubber-band raw zoom values that saturate `softClampZoom` at
    /// `softMinZoom` and `softMaxZoom`.
    public static let rawSoftMinZoom: CGFloat = minZoom - (minZoom - softMinZoom) / rubber
    public static let rawSoftMaxZoom: CGFloat = maxZoom + (softMaxZoom - maxZoom) / rubber
    /// Pointer travel below which a release counts as a click.
    public static let tapSlop: CGFloat = 4
    /// Exponential velocity decay rate (1/s) during free inertial coasting.
    public static let inertiaDecay: CGFloat = 4.6
    /// Critically-damped spring angular frequency (rad/s) for boundary return.
    public static let boundarySpringOmega: CGFloat = 15
    /// Critically-damped spring angular frequency (rad/s) for programmatic glides.
    public static let glideSpringOmega: CGFloat = 14
    /// Critically-damped spring angular frequency (rad/s) for Digital Crown zoom.
    public static let zoomSpringOmega: CGFloat = 20

    /// Default bezel curvature setting (maps to `AppPreferences.lensTilt`, 0–60°).
    /// 0 = flat honeycomb; 27 = watchOS Launchpad bezel curvature; 60 = deep watch curve.
    public static let maxTilt: CGFloat = 27
    /// Upper bound on horizontal viewport stretch so ultrawide monitors stay balanced.
    public static let maxStretch: CGFloat = 2.2

    public struct Metrics: Equatable {
        /// Base icon diameter and hex center-to-center pitch at 1× zoom.
        public let iconSize: CGFloat
        public let spacing: CGFloat
        /// Per-axis proportion of the curved bezel viewport.
        public var stretch = CGSize(width: 1, height: 1)
        /// Bezel curvature angle (0 = flat, 27 = watchOS default, 60 = deep curve).
        public var maxTilt: CGFloat = HoneycombLensGeometry.maxTilt
        /// Edge dimming depth applied across the bezel (0 = full brightness, 0.36 = default).
        public var rimFade: CGFloat = HoneycombGeometry.rimDepthDefault
        /// Top clearance reserved for the top profile / search chrome.
        public var topInset: CGFloat = 0

        public init(
            iconSize: CGFloat,
            spacing: CGFloat,
            stretch: CGSize = CGSize(width: 1, height: 1),
            maxTilt: CGFloat = HoneycombLensGeometry.maxTilt,
            rimFade: CGFloat = HoneycombGeometry.rimDepthDefault,
            topInset: CGFloat = 0
        ) {
            self.iconSize = (iconSize.isFinite && iconSize >= 1)
                ? iconSize
                : HoneycombLensGeometry.baseIconSize
            self.spacing = (spacing.isFinite && spacing >= 1)
                ? spacing
                : HoneycombLensGeometry.baseSpacing
            self.stretch = HoneycombLensGeometry.sanitizeStretch(stretch)
            self.maxTilt = maxTilt.isFinite
                ? min(max(maxTilt, 0), 60)
                : HoneycombLensGeometry.maxTilt
            self.rimFade = rimFade.isFinite
                ? min(max(rimFade, 0), 0.95)
                : HoneycombGeometry.rimDepthDefault
            self.topInset = topInset.isFinite ? max(0, topInset) : 0
        }

        /// Construct scaled watchOS Launchpad metrics for a given `panelScale` and viewport.
        public static func scaled(
            _ scale: CGFloat,
            viewSize: CGSize = .zero,
            ratio: CGFloat? = nil,
            maxTilt: CGFloat = HoneycombLensGeometry.maxTilt,
            rimFade: CGFloat = HoneycombGeometry.rimDepthDefault,
            topInset: CGFloat = 0
        ) -> Metrics {
            let s = scale.isFinite ? min(max(scale, 0.25), 10) : 1
            return Metrics(
                iconSize: HoneycombLensGeometry.baseIconSize * s,
                spacing: HoneycombLensGeometry.baseSpacing * s,
                stretch: HoneycombLensGeometry.stretch(for: viewSize, ratio: ratio),
                maxTilt: maxTilt,
                rimFade: rimFade,
                topInset: topInset
            )
        }

        /// Normalized curvature strength in `[0, 1]` across the 0...60° range.
        public var curveNorm: CGFloat {
            let tilt = maxTilt.isFinite ? min(max(maxTilt, 0), 60) : HoneycombLensGeometry.maxTilt
            return min(max(tilt / 60, 0), 1)
        }

        /// Normalized curvature relative to the 27° watchOS default (`1.0` at 27°).
        public var watchFactor: CGFloat {
            let tilt = maxTilt.isFinite ? min(max(maxTilt, 0), 60) : HoneycombLensGeometry.maxTilt
            return min(max(tilt / HoneycombLensGeometry.maxTilt, 0), 2.2)
        }

        /// Elliptical distance helper used for center-out ordering.
        public func distance(_ dx: CGFloat, _ dy: CGFloat) -> CGFloat {
            guard dx.isFinite, dy.isFinite else { return 0 }
            let s = HoneycombLensGeometry.sanitizeStretch(stretch)
            let d = hypot(dx / s.width, dy / s.height)
            return d.isFinite ? d : .greatestFiniteMagnitude
        }
    }

    public struct Placement: Equatable {
        /// Rendered center in view coordinates (top-left origin, y-down).
        public let center: CGPoint
        /// Rendered icon diameter in points.
        public let size: CGFloat
        /// Combined bezel dissolve and rim dimming opacity in `[0, 1]`.
        public let opacity: CGFloat
        /// Scale factor relative to the zoomed nominal icon size (`size / (iconSize * zoom)`).
        public let scale: CGFloat
        /// Normalized bezel penetration in `[0, 1]`; 0 inside the central plateau.
        public let edgeProgress: CGFloat
        /// Distance from the viewport center in world points.
        public let distance: CGFloat
    }

    // MARK: - Internal sanitization helpers

    private static func sanitizeStretch(_ stretch: CGSize) -> CGSize {
        let w = (stretch.width.isFinite && stretch.width > 0)
            ? min(max(stretch.width, 0.01), maxStretch)
            : 1
        let h = (stretch.height.isFinite && stretch.height > 0)
            ? min(max(stretch.height, 0.01), maxStretch)
            : 1
        return CGSize(width: w, height: h)
    }

    private static func validBounds(_ bounds: CGRect) -> (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat)? {
        guard !bounds.isNull, !bounds.isInfinite,
              bounds.origin.x.isFinite, bounds.origin.y.isFinite,
              bounds.size.width.isFinite, bounds.size.height.isFinite else {
            return nil
        }
        let std = bounds.standardized
        let minX = std.minX
        let maxX = std.maxX
        let minY = std.minY
        let maxY = std.maxY
        guard minX.isFinite, maxX.isFinite, minY.isFinite, maxY.isFinite else {
            return nil
        }
        return (minX, maxX, minY, maxY)
    }

    private static func unitClamp(_ t: CGFloat) -> CGFloat {
        if t.isNaN { return 0 }
        if !t.isFinite { return t > 0 ? 1 : 0 }
        return min(max(t, 0), 1)
    }

    // MARK: - Viewport stretch & lattice

    /// Stretch the short axis to 1 and the long axis to the viewport's aspect ratio,
    /// or `ratio` when manually specified in Settings.
    public static func stretch(for viewSize: CGSize, ratio: CGFloat? = nil) -> CGSize {
        guard viewSize.width.isFinite, viewSize.height.isFinite,
              viewSize.width > 0, viewSize.height > 0 else {
            return CGSize(width: 1, height: 1)
        }
        let isLandscape = viewSize.width >= viewSize.height
        let rawNatural = isLandscape
            ? (viewSize.width / viewSize.height)
            : (viewSize.height / viewSize.width)
        let naturalLong = rawNatural.isFinite ? rawNatural : maxStretch
        let requestedLong: CGFloat
        if let ratio, ratio.isFinite, ratio > 0 {
            requestedLong = ratio
        } else {
            requestedLong = naturalLong
        }
        let long = min(max(requestedLong, 1), maxStretch)
        return isLandscape ? CGSize(width: long, height: 1) : CGSize(width: 1, height: long)
    }

    /// Cell centers filling outward from the origin in a regular hexagonal lattice,
    /// ordered by elliptical distance matching `stretch` so the cluster fills the
    /// viewport naturally and top-ranked apps sit right in the hero plateau.
    public static func cells(
        count: Int,
        spacing: CGFloat,
        stretch: CGSize = CGSize(width: 1, height: 1)
    ) -> [CGPoint] {
        guard count > 0, spacing.isFinite, spacing > 0 else { return [] }
        let s = sanitizeStretch(stretch)
        let sx = s.width
        let sy = s.height
        let rawRows = ceil(sqrt(Double(count) / (Double(sx * sy) * 0.88)) * Double(sy)) + 3
        guard rawRows.isFinite, rawRows >= 0, rawRows < 100_000 else { return [] }
        let rows = Int(rawRows)
        let rawCols = ceil(Double(rows) * Double(sx / sy)) + 3
        guard rawCols.isFinite, rawCols >= 0, rawCols < 100_000 else { return [] }
        let cols = Int(rawCols)
        let (rowSpan, rowOv) = rows.multipliedReportingOverflow(by: 2)
        let (colSpan, colOv) = cols.multipliedReportingOverflow(by: 2)
        guard !rowOv, !colOv else { return [] }
        let (capacity, capOv) = (rowSpan + 1).multipliedReportingOverflow(by: colSpan + 1)
        guard !capOv, capacity > 0, capacity <= 2_000_000 else { return [] }
        let tol = max(spacing * 1e-4, .leastNormalMagnitude)
        var candidates: [(point: CGPoint, bucket: CGFloat, angle: CGFloat)] = []
        candidates.reserveCapacity(capacity)
        for row in -rows...rows {
            for col in -cols...cols {
                let p = HoneycombGeometry.center(row: row, col: col, spacing: spacing)
                var angle = atan2(p.y, p.x)
                if angle < 0 { angle += 2 * .pi }
                let rawDist = hypot(p.x / sx, p.y / sy)
                let dist = rawDist.isFinite ? rawDist : CGFloat.greatestFiniteMagnitude
                let scaledBucket = (dist / tol).rounded()
                let bucket = scaledBucket.isFinite ? scaledBucket : dist
                candidates.append((p, bucket, angle.isFinite ? angle : 0))
            }
        }
        candidates.sort {
            $0.bucket != $1.bucket ? $0.bucket < $1.bucket : $0.angle < $1.angle
        }
        return candidates.prefix(count).map(\.point)
    }

    public static func bounds(of cells: [CGPoint]) -> CGRect {
        var minX = CGFloat.infinity
        var maxX = -CGFloat.infinity
        var minY = CGFloat.infinity
        var maxY = -CGFloat.infinity
        var found = false
        for p in cells where p.x.isFinite && p.y.isFinite {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
            found = true
        }
        guard found else { return .zero }
        let rawW = maxX - minX
        let rawH = maxY - minY
        let width = rawW.isFinite ? rawW : CGFloat.greatestFiniteMagnitude
        let height = rawH.isFinite ? rawH : CGFloat.greatestFiniteMagnitude
        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    public static func nearest(in cells: [CGPoint], to point: CGPoint) -> Int? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        var best: (index: Int, distance: CGFloat, scaled: CGFloat)?
        for (i, c) in cells.enumerated() where c.x.isFinite && c.y.isFinite {
            let d = hypot(c.x - point.x, c.y - point.y)
            if let current = best {
                if d.isFinite {
                    if !current.distance.isFinite || d < current.distance {
                        best = (i, d, 0)
                    }
                } else if !current.distance.isFinite {
                    let scaled = hypot(c.x * 0.25 - point.x * 0.25, c.y * 0.25 - point.y * 0.25)
                    if scaled < current.scaled {
                        best = (i, d, scaled)
                    }
                }
            } else {
                let scaled = d.isFinite ? 0 : hypot(c.x * 0.25 - point.x * 0.25, c.y * 0.25 - point.y * 0.25)
                best = (i, d, scaled)
            }
        }
        return best?.index
    }

    /// Cardinal navigation directions used by keyboard arrow navigation in the
    /// ALL honeycomb grid.
    public enum NavigationDirection: Equatable, Sendable {
        case left
        case right
        case up
        case down
    }

    /// Resolves the visually adjacent honeycomb cell index in `direction`
    /// from `index` without skipping staggered hex rows.
    ///
    /// - Horizontal moves (`.left`, `.right`) apply a `3.0` lateral weight so
    ///   same-row neighbours (`lateral == 0`) always outrank diagonal cells.
    /// - Vertical moves (`.up`, `.down`) apply a `1.0` lateral weight so
    ///   staggered adjacent-row neighbours (`0.5s + 0.866s = 1.366s`) always
    ///   outrank skipped two-row cells (`0 + 1.732s = 1.732s`).
    /// - Tied symmetric vertical neighbours break by current row parity (even
    ///   rows prefer `vx > 0`, odd rows prefer `vx < 0`, matching
    ///   `HoneycombGeometry.center`'s `+spacing/2` odd-row shift) so `.down`
    ///   and `.up` are exact inverses with zero horizontal drift across rows.
    public static func neighbourIndex(
        from index: Int,
        direction: NavigationDirection,
        in cells: [CGPoint]
    ) -> Int? {
        guard cells.indices.contains(index) else { return nil }
        let current = cells[index]
        guard current.x.isFinite, current.y.isFinite else { return nil }

        let isHorizontal: Bool
        let axis: CGPoint
        switch direction {
        case .right:
            isHorizontal = true
            axis = CGPoint(x: 1, y: 0)
        case .left:
            isHorizontal = true
            axis = CGPoint(x: -1, y: 0)
        case .down:
            isHorizontal = false
            axis = CGPoint(x: 0, y: 1)
        case .up:
            isHorizontal = false
            axis = CGPoint(x: 0, y: -1)
        }
        let lateralWeight: CGFloat = isHorizontal ? 3.0 : 1.0

        var best: (index: Int, score: CGFloat, directional: CGFloat, lateral: CGFloat, vx: CGFloat)?

        for candidateIndex in cells.indices where candidateIndex != index {
            let point = cells[candidateIndex]
            guard point.x.isFinite, point.y.isFinite else { continue }
            let vx = point.x - current.x
            let vy = point.y - current.y
            guard vx.isFinite, vy.isFinite else { continue }
            let directional = vx * axis.x + vy * axis.y
            guard directional.isFinite, directional > 0.001 else { continue }
            let lateral = abs(vx * axis.y - vy * axis.x)
            let score = lateral * lateralWeight + directional
            guard lateral.isFinite, score.isFinite else { continue }

            guard let currentBest = best else {
                best = (candidateIndex, score, directional, lateral, vx)
                continue
            }

            let scoreTol = max(1e-4, currentBest.score * 1e-4)
            if score < currentBest.score - scoreTol {
                best = (candidateIndex, score, directional, lateral, vx)
            } else if abs(score - currentBest.score) <= scoreTol {
                let isBetter: Bool
                if !isHorizontal {
                    let pitch = min(directional, currentBest.directional)
                    let rawRow = pitch > 0.001 ? (current.y / pitch) : .nan
                    if rawRow.isFinite && abs(rawRow) < CGFloat(Int.max / 2) {
                        let rowIndex = Int(rawRow.rounded())
                        let preferPositiveX = rowIndex.isMultiple(of: 2)
                        let candidateMatchesParity = preferPositiveX ? (vx > 0) : (vx < 0)
                        let bestMatchesParity = preferPositiveX ? (currentBest.vx > 0) : (currentBest.vx < 0)
                        if candidateMatchesParity != bestMatchesParity {
                            if candidateMatchesParity {
                                best = (candidateIndex, score, directional, lateral, vx)
                            }
                            continue
                        }
                    }
                }
                let lateralTol = max(1e-6, currentBest.lateral * 1e-6)
                if abs(lateral - currentBest.lateral) > lateralTol {
                    isBetter = lateral < currentBest.lateral
                } else {
                    let dirTol = max(1e-6, currentBest.directional * 1e-6)
                    if abs(directional - currentBest.directional) > dirTol {
                        isBetter = directional < currentBest.directional
                    } else {
                        isBetter = candidateIndex < currentBest.index
                    }
                }
                if isBetter {
                    best = (candidateIndex, score, directional, lateral, vx)
                }
            }
        }

        return best?.index
    }

    // MARK: - Pan, rubber-band, and zoom math

    /// Clamp a world-space point into `bounds`.
    public static func clamp(_ point: CGPoint, to bounds: CGRect) -> CGPoint {
        let px = point.x.isFinite ? point.x : 0
        let py = point.y.isFinite ? point.y : 0
        guard let b = validBounds(bounds) else {
            return CGPoint(x: px, y: py)
        }
        return CGPoint(
            x: min(max(px, b.minX), b.maxX),
            y: min(max(py, b.minY), b.maxY)
        )
    }

    /// Move `at` by `delta`, applying exact piecewise-linear `rubber`
    /// resistance across the portion of each axis step that moves past `bounds`.
    public static func pan(_ at: CGPoint, by delta: CGSize, within bounds: CGRect) -> CGPoint {
        let ax = at.x.isFinite ? at.x : 0
        let ay = at.y.isFinite ? at.y : 0
        let dw = delta.width.isFinite ? delta.width : 0
        let dh = delta.height.isFinite ? delta.height : 0
        guard let b = validBounds(bounds) else {
            return CGPoint(x: ax, y: ay)
        }
        func stepAxis(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat, _ d: CGFloat) -> CGFloat {
            guard v.isFinite, lo.isFinite, hi.isFinite, d.isFinite else { return v }
            let low = min(lo, hi)
            let high = max(lo, hi)
            let result: CGFloat
            if d > 0 {
                if v >= high {
                    result = v + d * rubber
                } else {
                    let free = high - v
                    if free.isFinite && d > free {
                        result = high + (d - free) * rubber
                    } else {
                        result = v + d
                    }
                }
            } else if d < 0 {
                if v <= low {
                    result = v + d * rubber
                } else {
                    let free = v - low
                    if free.isFinite && -d > free {
                        result = low + (d + free) * rubber
                    } else {
                        result = v + d
                    }
                }
            } else {
                result = v
            }
            return result.isFinite ? result : v
        }
        let nx = stepAxis(ax, b.minX, b.maxX, dw)
        let ny = stepAxis(ay, b.minY, b.maxY, dh)
        return CGPoint(
            x: nx.isFinite ? nx : ax,
            y: ny.isFinite ? ny : ay
        )
    }

    /// Adjust world pan `at` when zooming from `oldZoom` to `newZoom` so that
    /// the screen point at `anchorOffset` (relative to the viewport center)
    /// stays anchored to the same world coordinate under the cursor.
    public static func zoomAnchorPan(
        at: CGPoint,
        oldZoom: CGFloat,
        newZoom: CGFloat,
        anchorOffset: CGSize
    ) -> CGPoint {
        let safeAt = (at.x.isFinite && at.y.isFinite) ? at : .zero
        guard at.x.isFinite, at.y.isFinite,
              oldZoom.isFinite, newZoom.isFinite,
              oldZoom > 0.001, newZoom > 0.001,
              anchorOffset.width.isFinite, anchorOffset.height.isFinite else {
            return safeAt
        }
        let factor = (1 / oldZoom) - (1 / newZoom)
        let nx = safeAt.x + anchorOffset.width * factor
        let ny = safeAt.y + anchorOffset.height * factor
        guard nx.isFinite, ny.isFinite else { return safeAt }
        return CGPoint(x: nx, y: ny)
    }

    /// Apply soft rubber-band clamping to a live zoom factor.
    public static func softClampZoom(_ raw: CGFloat) -> CGFloat {
        if raw.isNaN { return 1.0 }
        if !raw.isFinite { return raw > 0 ? softMaxZoom : softMinZoom }
        if raw < minZoom {
            return max(softMinZoom, minZoom - (minZoom - raw) * rubber)
        }
        if raw > maxZoom {
            return min(softMaxZoom, maxZoom + (raw - maxZoom) * rubber)
        }
        return raw
    }

    /// Invert `softClampZoom(_:)` so re-grabbing a live pinch while `zoom` is
    /// in the rubber-band overscroll zone resumes continuously without snapping.
    public static func inverseSoftClampZoom(_ clamped: CGFloat) -> CGFloat {
        if !clamped.isFinite {
            return clamped.isNaN ? 1.0 : (clamped < 0 ? rawSoftMinZoom : rawSoftMaxZoom)
        }
        if clamped < minZoom {
            return max(rawSoftMinZoom, minZoom - (minZoom - clamped) / rubber)
        }
        if clamped > maxZoom {
            return min(rawSoftMaxZoom, maxZoom + (clamped - maxZoom) / rubber)
        }
        return clamped
    }

    // MARK: - watchOS Plateau + Curved Bezel Projection

    /// Project a world-space honeycomb cell onto the viewport using a
    /// watchOS Launchpad rounded-rectangle plateau + curved bezel horizon.
    ///
    /// - Central plateau (`sd <= 0`): icons are full-sized, crisp, and
    ///   undistorted, with a subtle +5% optical prominence right in the middle.
    /// - Curved bezel (`0 < sd <= bezelBand`): icons scale smoothly down along
    ///   a C¹ smoothstep curve, tuck monotonically inward along the bezel
    ///   normal (zero overlap), and softly fade before leaving the screen.
    public static func place(
        cell: CGPoint,
        at: CGPoint,
        viewSize: CGSize,
        metrics m: Metrics,
        zoom: CGFloat = 1.0,
        centre: CGPoint? = nil
    ) -> Placement {
        let safeIconSize = (m.iconSize.isFinite && m.iconSize >= 1) ? m.iconSize : baseIconSize
        let safeStretch = sanitizeStretch(m.stretch)
        let safeMaxTilt = m.maxTilt.isFinite ? min(max(m.maxTilt, 0), 60) : maxTilt
        let safeRimFade = m.rimFade.isFinite ? min(max(m.rimFade, 0), 0.95) : HoneycombGeometry.rimDepthDefault
        let safeTopInset = m.topInset.isFinite ? max(0, m.topInset) : 0
        let validCentre: CGPoint? = centre.flatMap { ($0.x.isFinite && $0.y.isFinite) ? $0 : nil }

        guard viewSize.width.isFinite, viewSize.height.isFinite,
              viewSize.width > 0, viewSize.height > 0 else {
            return Placement(
                center: validCentre ?? .zero,
                size: 0,
                opacity: 0,
                scale: 0,
                edgeProgress: 1,
                distance: 0
            )
        }

        let z = zoom.isFinite ? min(max(zoom, 0.1), 100) : 1.0
        let effectiveHeight = max(1, viewSize.height - safeTopInset)
        let viewCentre = validCentre ?? CGPoint(
            x: viewSize.width / 2,
            y: safeTopInset + effectiveHeight / 2
        )

        guard cell.x.isFinite, cell.y.isFinite,
              at.x.isFinite, at.y.isFinite,
              viewCentre.x.isFinite, viewCentre.y.isFinite else {
            return Placement(
                center: (viewCentre.x.isFinite && viewCentre.y.isFinite) ? viewCentre : .zero,
                size: 0,
                opacity: 0,
                scale: 0,
                edgeProgress: 1,
                distance: 0
            )
        }

        let dxWorld = cell.x - at.x
        let dyWorld = cell.y - at.y
        let worldDist = hypot(dxWorld, dyWorld)
        let rx = dxWorld * z
        let ry = dyWorld * z

        guard dxWorld.isFinite, dyWorld.isFinite,
              rx.isFinite, ry.isFinite,
              worldDist.isFinite else {
            return Placement(
                center: viewCentre,
                size: 0,
                opacity: 0,
                scale: 0,
                edgeProgress: 1,
                distance: worldDist.isFinite ? worldDist : CGFloat.greatestFiniteMagnitude
            )
        }

        // Determine the active curved viewport extents, honoring `stretch`
        // (1:1 yields a circular Apple Watch face; screen aspect yields a
        // full widescreen rounded-rectangle viewport).
        let outerMargin: CGFloat = 16
        let availHalfW = max(1, viewSize.width / 2 - outerMargin)
        let availHalfH = max(1, effectiveHeight / 2 - outerMargin)
        let stretchAspect = safeStretch.width / max(safeStretch.height, 0.01)
        let screenAspect = availHalfW / max(availHalfH, 1)

        let outerHalfW: CGFloat
        let outerHalfH: CGFloat
        if stretchAspect < screenAspect {
            outerHalfH = availHalfH
            outerHalfW = min(availHalfW, availHalfH * stretchAspect)
        } else {
            outerHalfW = availHalfW
            outerHalfH = min(availHalfH, availHalfW / max(stretchAspect, 0.01))
        }

        let minOuterHalf = min(outerHalfW, outerHalfH)
        let curveNorm = min(max(safeMaxTilt / 60, 0), 1)
        let watchFactor = min(max(safeMaxTilt / HoneycombLensGeometry.maxTilt, 0), 2.2)
        let flatMode = safeMaxTilt < 0.5

        // Bezel width scales with viewport size and curvature setting.
        // At default 27° (curveNorm = 0.45), bezelBand ≈ 42% of half-height,
        // leaving a lush ~58% central plateau of full-size icons surrounded
        // by a smooth 2-ring curved watchOS horizon.
        let bezelBand: CGFloat = flatMode
            ? min(56, minOuterHalf * 0.25)
            : minOuterHalf * (0.26 + 0.34 * curveNorm)

        let innerHalfW = max(1, outerHalfW - bezelBand)
        let innerHalfH = max(1, outerHalfH - bezelBand)

        // Corner radius smoothly morphs from a pure circle (stretch ≈ 1:1)
        // to an Apple Watch rounded rectangle on widescreen displays.
        let ratioLong = max(outerHalfW, outerHalfH) / max(min(outerHalfW, outerHalfH), 1)
        let circleT = 1 - ramp(ratioLong, from: 1.0, to: 1.35)
        let cornerRatio: CGFloat = 0.48 + 0.52 * circleT
        let cornerR = min(innerHalfW, innerHalfH) * cornerRatio

        // Exact signed distance to the inner rounded-rectangle plateau.
        let boxHalfW = max(0, innerHalfW - cornerR)
        let boxHalfH = max(0, innerHalfH - cornerR)
        let ax = abs(rx)
        let ay = abs(ry)
        let qx = ax - boxHalfW
        let qy = ay - boxHalfH
        let outsideLen = hypot(max(qx, 0), max(qy, 0))
        let sd = outsideLen + min(max(qx, qy), 0) - cornerR

        guard outsideLen.isFinite, sd.isFinite else {
            return Placement(
                center: viewCentre,
                size: 0,
                opacity: 0,
                scale: 0,
                edgeProgress: 1,
                distance: worldDist
            )
        }

        let nominalSize = safeIconSize * z

        // Subtle optical prominence right near the middle (+5% max at default curve)
        // that smoothly blends into 1.0 across the plateau so ring 1 & 2 stay large.
        let centerRadial = hypot(rx / max(innerHalfW, 1), ry / max(innerHalfH, 1))
        let centerBoost: CGFloat = flatMode
            ? 1.0
            : 1.0 + 0.05 * exp(-centerRadial * centerRadial * 2.4) * min(watchFactor, 1.15)

        if sd <= 0 {
            let cx = viewCentre.x + rx
            let cy = viewCentre.y + ry
            let size = nominalSize * centerBoost
            guard cx.isFinite, cy.isFinite, size.isFinite else {
                return Placement(
                    center: viewCentre,
                    size: 0,
                    opacity: 0,
                    scale: 0,
                    edgeProgress: 1,
                    distance: worldDist
                )
            }
            return Placement(
                center: CGPoint(x: cx, y: cy),
                size: size,
                opacity: 1,
                scale: centerBoost,
                edgeProgress: 0,
                distance: worldDist
            )
        }

        // Compute outward unit normal of the rounded-rectangle SDF.
        let nx: CGFloat
        let ny: CGFloat
        if outsideLen > 0.0001 {
            nx = (rx >= 0 ? 1 : -1) * max(qx, 0) / outsideLen
            ny = (ry >= 0 ? 1 : -1) * max(qy, 0) / outsideLen
        } else if qx > qy {
            nx = rx >= 0 ? 1 : -1
            ny = 0
        } else {
            nx = 0
            ny = ry >= 0 ? 1 : -1
        }

        let uRaw = bezelBand > 0 ? sd / bezelBand : 1
        let u = unitClamp(uRaw)
        let e = smoothstep(u)

        // Scale shrinks smoothly from 1.0 down to watchOS edge pearls (0.26 at default 27°).
        let minEdgeScale: CGFloat
        if flatMode {
            minEdgeScale = 1.0
        } else {
            let primary = min(curveNorm / 0.45, 1.0)
            let extra = max(0, (curveNorm - 0.45) / 0.55)
            minEdgeScale = max(0.16, 1.0 - 0.74 * primary - 0.10 * extra)
        }
        let bezelScale = 1.0 - (1.0 - minEdgeScale) * e
        let finalScale = bezelScale * centerBoost

        // Monotonic inward tuck along the bezel normal:
        // f(u) = u - 0.5 * pullStrength * u^2 has f'(u) = 1 - pullStrength * u >= 0.54 > 0,
        // guaranteeing outer icons curve smoothly together without ever overlapping.
        let pullStrength: CGFloat = flatMode ? 0 : 0.44 * min(watchFactor, 1.05)
        let pull = bezelBand * pullStrength * (u * u * 0.5)
        let cx = viewCentre.x + rx - nx * pull
        let cy = viewCentre.y + ry - ny * pull
        let finalSize = nominalSize * finalScale

        // Smooth edge dissolve + user-configured rim fade.
        let horizonFade = 1 - ramp(uRaw, from: 0.72, to: 1.08)
        let rimDim = 1 - safeRimFade * e
        let opacity = max(0, min(1, horizonFade * rimDim))

        guard cx.isFinite, cy.isFinite, finalSize.isFinite else {
            return Placement(
                center: viewCentre,
                size: 0,
                opacity: 0,
                scale: 0,
                edgeProgress: 1,
                distance: worldDist
            )
        }

        return Placement(
            center: CGPoint(x: cx, y: cy),
            size: finalSize,
            opacity: opacity,
            scale: finalScale,
            edgeProgress: u,
            distance: worldDist
        )
    }

    // MARK: - Micro-interactions & watchOS transitions

    /// Subtle radial push applied to neighboring icons when hovering an icon
    /// at `hoveredCenter`. Immediate hex neighbors shift smoothly outward by
    /// up to `maxShift`, tapering cleanly to zero by `1.95 * pitch`.
    public static func repulsionOffset(
        for center: CGPoint,
        from hoveredCenter: CGPoint,
        pitch: CGFloat,
        maxShift: CGFloat = 7.0
    ) -> CGSize {
        guard center.x.isFinite, center.y.isFinite,
              hoveredCenter.x.isFinite, hoveredCenter.y.isFinite,
              pitch.isFinite, pitch > 1,
              maxShift.isFinite, maxShift > 0 else {
            return .zero
        }
        let dx = center.x - hoveredCenter.x
        let dy = center.y - hoveredCenter.y
        let d = hypot(dx, dy)
        let reach = pitch * 1.95
        guard d.isFinite, reach.isFinite, d > 1, d < reach else { return .zero }
        let t = 1 - d / reach
        // Smooth cubic bell falloff: gentle on ring 1, whisper-soft on ring 2.
        let strength = maxShift * t * t * (3 - 2 * t)
        let w = (dx / d) * strength
        let h = (dy / d) * strength
        guard w.isFinite, h.isFinite else { return .zero }
        return CGSize(width: w, height: h)
    }

    /// watchOS radial bloom on ALL entry: icons expand radially from `centre`
    /// with a brief center-out wave stagger so the cluster blooms organically.
    public static func entryTransform(
        for placement: Placement,
        centre: CGPoint,
        progress: CGFloat,
        maxRadius: CGFloat
    ) -> (center: CGPoint, scale: CGFloat, opacity: CGFloat) {
        let safePlacementCenter = (placement.center.x.isFinite && placement.center.y.isFinite)
            ? placement.center
            : .zero
        guard centre.x.isFinite, centre.y.isFinite, progress.isFinite else {
            return (safePlacementCenter, 1, 1)
        }
        let p = min(max(progress, 0), 1)
        if p >= 0.999 { return (safePlacementCenter, 1, 1) }
        let dx = safePlacementCenter.x - centre.x
        let dy = safePlacementCenter.y - centre.y
        guard dx.isFinite, dy.isFinite else { return (safePlacementCenter, 1, 1) }
        let dist = hypot(dx, dy)
        let radialNorm: CGFloat
        if maxRadius.isFinite, maxRadius > 1 {
            radialNorm = dist.isFinite ? min(dist / maxRadius, 1) : 1
        } else {
            radialNorm = 0
        }
        // Outer rings trail the center by at most 18% of the transition window.
        let stagger = radialNorm * 0.18
        let localT = min(max((p - stagger) / max(1 - stagger, 0.01), 0), 1)
        let eased = easeOutCubic(localT)
        let radialFactor: CGFloat = 0.74 + 0.26 * eased
        let scale: CGFloat = 0.68 + 0.32 * eased
        let cx = centre.x + dx * radialFactor
        let cy = centre.y + dy * radialFactor
        let outCenter = (cx.isFinite && cy.isFinite) ? CGPoint(x: cx, y: cy) : safePlacementCenter
        return (
            center: outCenter,
            scale: scale,
            opacity: localT
        )
    }

    /// watchOS zoom-to-launch transition: the committed app expands toward the
    /// viewer while surrounding apps gently scatter radially outward and fade.
    public static func commitTransform(
        for placement: Placement,
        anchor: CGPoint,
        isTarget: Bool,
        progress: CGFloat
    ) -> (offset: CGSize, scale: CGFloat, opacity: CGFloat) {
        guard progress.isFinite,
              placement.center.x.isFinite, placement.center.y.isFinite,
              anchor.x.isFinite, anchor.y.isFinite else {
            return (.zero, 1, 1)
        }
        let p = easeOutCubic(min(max(progress, 0), 1))
        if p <= 0.0001 { return (.zero, 1, 1) }
        if isTarget {
            return (.zero, 1 + 0.34 * p, 1)
        }
        let dx = placement.center.x - anchor.x
        let dy = placement.center.y - anchor.y
        let d = hypot(dx, dy)
        let scatter: CGFloat = (d.isFinite && d > 1) ? 38 * p : 0
        let offset = (d.isFinite && d > 1)
            ? CGSize(width: (dx / d) * scatter, height: (dy / d) * scatter)
            : .zero
        return (offset, 1 - 0.12 * p, max(0, 1 - 0.92 * p))
    }

    // MARK: - Hit testing & curves

    /// Return the visible icon under `point` (nearest center wins).
    /// Nearly transparent horizon icons are not clickable.
    public static func hit(
        _ placements: [(index: Int, placement: Placement)],
        at point: CGPoint
    ) -> Int? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        var best: (index: Int, distance: CGFloat)?
        for (index, p) in placements {
            guard p.opacity.isFinite, p.opacity > 0.15,
                  p.size.isFinite, p.size > 0,
                  p.center.x.isFinite, p.center.y.isFinite else {
                continue
            }
            let d = hypot(point.x - p.center.x, point.y - p.center.y)
            let radius = p.size * 0.52
            guard d.isFinite, radius.isFinite else { continue }
            if d <= radius, best == nil || d < best!.distance {
                best = (index, d)
            }
        }
        return best?.index
    }

    public static func smoothstep(_ t: CGFloat) -> CGFloat {
        let clamped = unitClamp(t)
        return clamped * clamped * (3 - 2 * clamped)
    }

    public static func ramp(_ v: CGFloat, from: CGFloat, to: CGFloat) -> CGFloat {
        if v.isNaN { return 0 }
        guard from.isFinite, to.isFinite else { return 0 }
        if !v.isFinite {
            if to >= from {
                return v > 0 ? 1 : 0
            } else {
                return v > 0 ? 0 : 1
            }
        }
        let span = to - from
        if !span.isFinite {
            let halfSpan = to * 0.5 - from * 0.5
            guard halfSpan.isFinite, abs(halfSpan) > 0.0001 else { return v >= to ? 1 : 0 }
            return smoothstep((v * 0.5 - from * 0.5) / halfSpan)
        }
        guard abs(span) > 0.0001 else { return v >= to ? 1 : 0 }
        return smoothstep((v - from) / span)
    }

    public static func easeInOut(_ t: CGFloat) -> CGFloat {
        let t = unitClamp(t)
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    public static func easeOutCubic(_ t: CGFloat) -> CGFloat {
        let t = unitClamp(t)
        return 1 - pow(1 - t, 3)
    }

    // MARK: - Critically-damped analytical spring step

    /// Advance a 1D critically-damped spring from `(value, velocity)` toward
    /// `target` over `dt` seconds with angular frequency `omega`, preserving
    /// velocity continuously across retargeting.
    public static func springStep(
        value: CGFloat,
        velocity: CGFloat,
        target: CGFloat,
        omega: CGFloat,
        dt: CGFloat
    ) -> (value: CGFloat, velocity: CGFloat) {
        let safeValue = value.isFinite ? value : (target.isFinite ? target : 0)
        let safeVelocity = velocity.isFinite ? velocity : 0
        guard target.isFinite, omega.isFinite, dt.isFinite, dt > 0, omega > 0 else {
            return (safeValue, safeVelocity)
        }
        let x0 = safeValue - target
        guard x0.isFinite else { return (target, 0) }
        let exponent = -omega * dt
        if !exponent.isFinite || exponent < -700 {
            return (target, 0)
        }
        let decay = exp(exponent)
        let c1 = x0
        let c2 = safeVelocity + omega * x0
        guard c2.isFinite else { return (target, 0) }
        let nextX = (c1 + c2 * dt) * decay
        let nextV = (c2 - omega * (c1 + c2 * dt)) * decay
        let nextValue = target + nextX
        guard nextValue.isFinite, nextV.isFinite else {
            return (target, 0)
        }
        return (nextValue, nextV)
    }
}
