import SwiftUI
import HaloCore

/// Local coordinates for a blade pointing up. The same rim drives the editor,
/// the painted surface, and the ring-bounded highlight under the pointer.
struct StudioBladeGeometry {
    let sector: StudioSector
    let radius: CGFloat

    init(sector: StudioSector, radius: CGFloat) {
        self.sector = sector.sanitized
        self.radius = radius
    }

    private var safeRadius: CGFloat {
        (radius.isFinite && radius > 0) ? radius : 0
    }

    var angle: Double { 2 * halfAngle * Double(sector.index) }
    var base: CGFloat {
        let value = safeRadius * sector.innerRadiusFraction
        return value.isFinite ? value : 0
    }
    var tip: CGFloat {
        let value = safeRadius * sector.outerFraction(at: 0)
        return value.isFinite ? value : 0
    }
    private var hasPositiveSpan: Bool {
        safeRadius > 0 && base.isFinite && tip.isFinite && tip > base
    }
    private var halfAngle: Double { .pi / Double(sector.count) }

    // On the painted layer, neighboring petals tuck underneath each other.
    // Adjacent lobes of a leaf meet at the same margin with a subpixel bleed.
    private var spread: Double {
        if sector.count == 1 { return .pi }
        if sector.shape == .leaf { return halfAngle + 0.45 / max(1, tip) }
        return halfAngle * (1.12 + 0.12 * sector.shoulder)
    }

    func point(_ side: Double, at distance: CGFloat) -> CGPoint {
        guard side.isFinite, distance.isFinite else { return .zero }
        let bearing = side * spread
        guard bearing.isFinite else { return .zero }
        let x = sin(bearing) * distance
        let y = -cos(bearing) * distance
        guard x.isFinite, y.isFinite else { return .zero }
        return CGPoint(x: x, y: y)
    }

    /// Start and end points for the cross-blade linear fold gradient at `distance`.
    /// For a 1-slot full-circle blade (`spread >= π`), `point(-1, at:)` and `point(1, at:)`
    /// both land at `(0, +distance)`, creating a degenerate zero-length gradient; return a
    /// non-degenerate horizontal span across the blade instead.
    internal func foldSpanPoints(at distance: CGFloat) -> (start: CGPoint, end: CGPoint) {
        guard distance.isFinite, distance > 0 else { return (.zero, .zero) }
        if sector.count == 1 || spread >= .pi - 1e-6 {
            return (CGPoint(x: -distance, y: 0), CGPoint(x: distance, y: 0))
        }
        return (point(-1, at: distance), point(1, at: distance))
    }

    func rim(_ side: Double) -> CGPoint {
        guard side.isFinite else { return .zero }
        return point(side, at: safeRadius * sector.outerFraction(at: side))
    }

    func margin(underlapping: Bool) -> Path {
        guard hasPositiveSpan else { return Path() }
        let width: Double
        if sector.count == 1 {
            width = .pi
        } else {
            let gap = sector.gapDegrees.map { $0 * .pi / 360 } ?? 0.008
            width = underlapping ? spread : halfAngle - min(gap, halfAngle * 0.25)
        }
        guard width.isFinite else { return Path() }
        var path = Path()
        // Cluster samples near the returning edges where curvature is greatest.
        for sample in -32...32 {
            let side = sin(Double(sample) * .pi / 64)
            let distance = safeRadius * sector.outerFraction(at: side)
            guard distance.isFinite else { return Path() }
            let edge = CGPoint(x: sin(width * side) * distance, y: -cos(width * side) * distance)
            guard edge.x.isFinite, edge.y.isFinite else { return Path() }
            if sample == -32 { path.move(to: edge) } else { path.addLine(to: edge) }
        }
        return path
    }

    func outline(underlapping: Bool) -> Path {
        guard hasPositiveSpan else { return Path() }
        var path = margin(underlapping: underlapping)
        guard !path.isEmpty else { return Path() }
        if sector.count == 1 {
            path.closeSubpath()
            if !underlapping && base > 0 {
                guard base.isFinite else { return Path() }
                var hole = Path()
                hole.addArc(
                    center: .zero,
                    radius: base,
                    startAngle: .degrees(360),
                    endAngle: .degrees(0),
                    clockwise: true
                )
                hole.closeSubpath()
                path.addPath(hole)
            }
            return path
        }
        if !underlapping && base > 0 {
            guard base.isFinite else { return Path() }
            let gap = sector.gapDegrees.map { $0 * .pi / 360 } ?? 0.008
            let width = halfAngle - min(gap, halfAngle * 0.25)
            path.addArc(center: .zero, radius: base, startAngle: .radians(width - .pi / 2),
                        endAngle: .radians(-width - .pi / 2), clockwise: true)
        } else {
            path.addLine(to: .zero)
        }
        path.closeSubpath()
        return path
    }

    /// Longitudinal folds start close together at the base, bow away from the
    /// centerline and converge toward the free end of the petal.
    func filament(side: Double) -> Path {
        guard hasPositiveSpan, side.isFinite else { return Path() }
        var path = Path()
        path.move(to: point(side * 0.18, at: base * 0.72))
        path.addCurve(to: rim(side * 0.48),
                      control1: point(side * 0.88, at: base + (tip - base) * 0.22),
                      control2: point(side * 0.94, at: base + (tip - base) * 0.67))
        return path
    }

    /// Inner radius for leaf radial gradients (body shading and primary vein light),
    /// matching `drawPetal` on multi-ring annular sectors while staying `0` on
    /// single-ring (`base == 0`) wheels.
    internal var leafGradientStartRadius: CGFloat {
        guard base.isFinite, base > 0, tip.isFinite, tip > 0 else { return 0 }
        return min(max(0, base * 0.78), tip)
    }

    /// Lotus veins fan out from the petiole and bifurcate towards the margin.
    func veins() -> (primary: Path, branches: Path) {
        guard hasPositiveSpan else { return (Path(), Path()) }
        let safeBase = (base.isFinite && base > 0) ? base : 0
        let span = max(0, tip - safeBase)
        var primary = Path()
        var branches = Path()
        for rib in [-0.66, 0, 0.66] {
            let sway = sin(7 * angle + rib * 3 + 0.8)
            guard sway.isFinite else { continue }
            let end = rim(rib + 0.08 * sway)
            let root: CGPoint = safeBase > 0 ? point(rib * 0.22, at: safeBase * 0.85) : .zero
            let control = point(rib - 0.14 * sway, at: safeBase + span * 0.52)
            guard root.x.isFinite, root.y.isFinite,
                  control.x.isFinite, control.y.isFinite,
                  end.x.isFinite, end.y.isFinite else { continue }
            primary.move(to: root)
            primary.addQuadCurve(to: end, control: control)
            // Attach both generations of smaller veins to the actual curved rib.
            for direction in [-1.0, 1.0] {
                for (distance, side) in [(0.49, 0.31), (0.75, 0.16)] {
                    let t = distance + 0.055 * direction * sway
                    let oneMinusT = 1 - t
                    let start = CGPoint(
                        x: oneMinusT * oneMinusT * root.x + 2 * t * oneMinusT * control.x + t * t * end.x,
                        y: oneMinusT * oneMinusT * root.y + 2 * t * oneMinusT * control.y + t * t * end.y
                    )
                    let fork = rib + direction * side
                    let bend = point(fork, at: safeBase + span * (t + 0.12))
                    let branchEnd = rim(fork)
                    guard start.x.isFinite, start.y.isFinite,
                          bend.x.isFinite, bend.y.isFinite,
                          branchEnd.x.isFinite, branchEnd.y.isFinite else { continue }
                    branches.move(to: start)
                    branches.addQuadCurve(to: branchEnd, control: bend)
                }
            }
        }
        return (primary, branches)
    }
}
