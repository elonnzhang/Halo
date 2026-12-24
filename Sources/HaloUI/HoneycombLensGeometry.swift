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
            self.iconSize = iconSize
            self.spacing = spacing
            self.stretch = stretch
            self.maxTilt = min(max(maxTilt, 0), 60)
            self.rimFade = min(max(rimFade, 0), 0.95)
            self.topInset = max(0, topInset)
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
            let s = max(scale, 0.25)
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
            min(max(maxTilt / 60, 0), 1)
        }

        /// Normalized curvature relative to the 27° watchOS default (`1.0` at 27°).
        public var watchFactor: CGFloat {
            min(max(maxTilt / HoneycombLensGeometry.maxTilt, 0), 2.2)
        }

        /// Elliptical distance helper used for center-out ordering.
        public func distance(_ dx: CGFloat, _ dy: CGFloat) -> CGFloat {
            hypot(dx / max(stretch.width, 0.01), dy / max(stretch.height, 0.01))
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

    // MARK: - Viewport stretch & lattice

    /// Stretch the short axis to 1 and the long axis to the viewport's aspect ratio,
    /// or `ratio` when manually specified in Settings.
    public static func stretch(for viewSize: CGSize, ratio: CGFloat? = nil) -> CGSize {
        guard viewSize.width > 0, viewSize.height > 0 else { return CGSize(width: 1, height: 1) }
        let aspect = viewSize.width / viewSize.height
        let long = min(max(ratio ?? max(aspect, 1 / aspect), 1), maxStretch)
        return aspect >= 1 ? CGSize(width: long, height: 1) : CGSize(width: 1, height: long)
    }

    /// Cell centers filling outward from the origin in a regular hexagonal lattice,
    /// ordered by elliptical distance matching `stretch` so the cluster fills the
    /// viewport naturally and top-ranked apps sit right in the hero plateau.
    public static func cells(
        count: Int,
        spacing: CGFloat,
        stretch: CGSize = CGSize(width: 1, height: 1)
    ) -> [CGPoint] {
        guard count > 0 else { return [] }
        let sx = max(stretch.width, 0.01), sy = max(stretch.height, 0.01)
        let rows = Int(ceil(sqrt(Double(count) / (Double(sx * sy) * 0.88)) * Double(sy))) + 3
        let cols = Int(ceil(Double(rows) * Double(sx / sy))) + 3
        var candidates: [(point: CGPoint, distance: CGFloat, angle: CGFloat)] = []
        candidates.reserveCapacity((2 * rows + 1) * (2 * cols + 1))
        for row in -rows...rows {
            for col in -cols...cols {
                let p = HoneycombGeometry.center(row: row, col: col, spacing: spacing)
                var angle = atan2(p.y, p.x)
                if angle < 0 { angle += 2 * .pi }
                candidates.append((p, hypot(p.x / sx, p.y / sy), angle))
            }
        }
        candidates.sort {
            abs($0.distance - $1.distance) > 0.0001 ? $0.distance < $1.distance : $0.angle < $1.angle
        }
        return candidates.prefix(count).map(\.point)
    }

    public static func bounds(of cells: [CGPoint]) -> CGRect {
        guard let first = cells.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in cells {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public static func nearest(in cells: [CGPoint], to point: CGPoint) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (i, c) in cells.enumerated() {
            let d = hypot(c.x - point.x, c.y - point.y)
            if best == nil || d < best!.distance { best = (i, d) }
        }
        return best?.index
    }

    // MARK: - Pan, rubber-band, and zoom math

    /// Clamp a world-space point into `bounds`.
    public static func clamp(_ point: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )
    }

    /// Move `at` by `delta`, applying `rubber` resistance whenever moving
    /// further past `bounds`.
    public static func pan(_ at: CGPoint, by delta: CGSize, within bounds: CGRect) -> CGPoint {
        func past(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat, _ d: CGFloat) -> CGFloat {
            (v < lo && d < 0) || (v > hi && d > 0) ? d * rubber : d
        }
        return CGPoint(
            x: at.x + past(at.x, bounds.minX, bounds.maxX, delta.width),
            y: at.y + past(at.y, bounds.minY, bounds.maxY, delta.height)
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
        guard oldZoom > 0.001, newZoom > 0.001 else { return at }
        let factor = (1 / oldZoom) - (1 / newZoom)
        return CGPoint(
            x: at.x + anchorOffset.width * factor,
            y: at.y + anchorOffset.height * factor
        )
    }

    /// Apply soft rubber-band clamping to a live zoom factor.
    public static func softClampZoom(_ raw: CGFloat) -> CGFloat {
        if raw < minZoom {
            return max(softMinZoom, minZoom - (minZoom - raw) * rubber)
        }
        if raw > maxZoom {
            return min(softMaxZoom, maxZoom + (raw - maxZoom) * rubber)
        }
        return raw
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
        let z = max(zoom, 0.1)
        let effectiveHeight = max(1, viewSize.height - m.topInset)
        let viewCentre = centre ?? CGPoint(
            x: viewSize.width / 2,
            y: m.topInset + effectiveHeight / 2
        )

        let dxWorld = cell.x - at.x
        let dyWorld = cell.y - at.y
        let worldDist = hypot(dxWorld, dyWorld)

        let rx = dxWorld * z
        let ry = dyWorld * z

        // Determine the active curved viewport extents, honoring `stretch`
        // (1:1 yields a circular Apple Watch face; screen aspect yields a
        // full widescreen rounded-rectangle viewport).
        let outerMargin: CGFloat = 16
        let availHalfW = max(1, viewSize.width / 2 - outerMargin)
        let availHalfH = max(1, effectiveHeight / 2 - outerMargin)
        let stretchAspect = m.stretch.width / max(m.stretch.height, 0.01)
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
        let curveNorm = m.curveNorm
        let flatMode = m.maxTilt < 0.5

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

        let nominalSize = m.iconSize * z

        // Subtle optical prominence right near the middle (+5% max at default curve)
        // that smoothly blends into 1.0 across the plateau so ring 1 & 2 stay large.
        let centerRadial = hypot(rx / max(innerHalfW, 1), ry / max(innerHalfH, 1))
        let centerBoost: CGFloat = flatMode
            ? 1.0
            : 1.0 + 0.05 * exp(-centerRadial * centerRadial * 2.4) * min(m.watchFactor, 1.15)

        if sd <= 0 {
            let cx = viewCentre.x + rx
            let cy = viewCentre.y + ry
            return Placement(
                center: CGPoint(x: cx, y: cy),
                size: nominalSize * centerBoost,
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
        let u = min(max(uRaw, 0), 1)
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
        let pullStrength: CGFloat = flatMode ? 0 : 0.44 * min(m.watchFactor, 1.05)
        let pull = bezelBand * pullStrength * (u * u * 0.5)
        let cx = viewCentre.x + rx - nx * pull
        let cy = viewCentre.y + ry - ny * pull

        // Smooth edge dissolve + user-configured rim fade.
        let horizonFade = 1 - ramp(uRaw, from: 0.72, to: 1.08)
        let rimDim = 1 - m.rimFade * e
        let opacity = max(0, min(1, horizonFade * rimDim))

        return Placement(
            center: CGPoint(x: cx, y: cy),
            size: nominalSize * finalScale,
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
        guard pitch > 1, maxShift > 0 else { return .zero }
        let dx = center.x - hoveredCenter.x
        let dy = center.y - hoveredCenter.y
        let d = hypot(dx, dy)
        let reach = pitch * 1.95
        guard d > 1, d < reach else { return .zero }
        let t = 1 - d / reach
        // Smooth cubic bell falloff: gentle on ring 1, whisper-soft on ring 2.
        let strength = maxShift * t * t * (3 - 2 * t)
        return CGSize(width: (dx / d) * strength, height: (dy / d) * strength)
    }

    /// watchOS radial bloom on ALL entry: icons expand radially from `centre`
    /// with a brief center-out wave stagger so the cluster blooms organically.
    public static func entryTransform(
        for placement: Placement,
        centre: CGPoint,
        progress: CGFloat,
        maxRadius: CGFloat
    ) -> (center: CGPoint, scale: CGFloat, opacity: CGFloat) {
        let p = min(max(progress, 0), 1)
        if p >= 0.999 { return (placement.center, 1, 1) }
        let dx = placement.center.x - centre.x
        let dy = placement.center.y - centre.y
        let radialNorm = maxRadius > 1 ? min(hypot(dx, dy) / maxRadius, 1) : 0
        // Outer rings trail the center by at most 18% of the transition window.
        let stagger = radialNorm * 0.18
        let localT = min(max((p - stagger) / max(1 - stagger, 0.01), 0), 1)
        let eased = easeOutCubic(localT)
        let radialFactor: CGFloat = 0.74 + 0.26 * eased
        let scale: CGFloat = 0.68 + 0.32 * eased
        return (
            center: CGPoint(x: centre.x + dx * radialFactor, y: centre.y + dy * radialFactor),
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
        let p = easeOutCubic(min(max(progress, 0), 1))
        if p <= 0.0001 { return (.zero, 1, 1) }
        if isTarget {
            return (.zero, 1 + 0.34 * p, 1)
        }
        let dx = placement.center.x - anchor.x
        let dy = placement.center.y - anchor.y
        let d = hypot(dx, dy)
        let scatter: CGFloat = d > 1 ? 38 * p : 0
        let offset = d > 1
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
        var best: (index: Int, distance: CGFloat)?
        for (index, p) in placements where p.opacity > 0.15 {
            let d = hypot(point.x - p.center.x, point.y - p.center.y)
            if d <= p.size * 0.52, best == nil || d < best!.distance {
                best = (index, d)
            }
        }
        return best?.index
    }

    public static func smoothstep(_ t: CGFloat) -> CGFloat {
        let clamped = min(max(t, 0), 1)
        return clamped * clamped * (3 - 2 * clamped)
    }

    public static func ramp(_ v: CGFloat, from: CGFloat, to: CGFloat) -> CGFloat {
        guard abs(to - from) > 0.0001 else { return v >= to ? 1 : 0 }
        return smoothstep((v - from) / (to - from))
    }

    public static func easeInOut(_ t: CGFloat) -> CGFloat {
        let t = min(max(t, 0), 1)
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    public static func easeOutCubic(_ t: CGFloat) -> CGFloat {
        let t = min(max(t, 0), 1)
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
        let x0 = value - target
        let decay = exp(-omega * dt)
        let c1 = x0
        let c2 = velocity + omega * x0
        let nextX = (c1 + c2 * dt) * decay
        let nextV = (c2 - omega * (c1 + c2 * dt)) * decay
        return (target + nextX, nextV)
    }
}
