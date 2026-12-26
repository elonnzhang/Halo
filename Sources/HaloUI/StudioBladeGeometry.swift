import SwiftUI
import HaloCore

/// Local coordinates for a blade pointing up. The same rim drives the editor,
/// the painted surface, and the ring-bounded highlight under the pointer.
struct StudioBladeGeometry {
    let sector: StudioSector
    let radius: CGFloat

    var angle: Double { 2 * halfAngle * Double(sector.index) }
    var base: CGFloat { radius * sector.innerRadiusFraction }
    var tip: CGFloat { radius * sector.outerFraction(at: 0) }
    private var halfAngle: Double { .pi / Double(sector.count) }

    // On the painted layer, neighboring petals tuck underneath each other.
    // Adjacent lobes of a leaf meet at the same margin with a subpixel bleed.
    private var spread: Double {
        if sector.count == 1 { return .pi }
        if sector.shape == .leaf { return halfAngle + 0.45 / max(1, tip) }
        return halfAngle * (1.12 + 0.12 * sector.shoulder)
    }

    func point(_ side: Double, at distance: CGFloat) -> CGPoint {
        let bearing = side * spread
        return CGPoint(x: sin(bearing) * distance, y: -cos(bearing) * distance)
    }

    func rim(_ side: Double) -> CGPoint {
        point(side, at: radius * sector.outerFraction(at: side))
    }

    func margin(underlapping: Bool) -> Path {
        guard radius.isFinite, radius > 0 else { return Path() }
        let gap = sector.gapDegrees.map { $0 * .pi / 360 } ?? 0.008
        let width = underlapping ? spread : halfAngle - min(gap, halfAngle * 0.25)
        guard width.isFinite else { return Path() }
        var path = Path()
        // Cluster samples near the returning edges where curvature is greatest.
        for sample in -32...32 {
            let side = sin(Double(sample) * .pi / 64)
            let distance = radius * sector.outerFraction(at: side)
            guard distance.isFinite else { return Path() }
            let edge = CGPoint(x: sin(width * side) * distance, y: -cos(width * side) * distance)
            guard edge.x.isFinite, edge.y.isFinite else { return Path() }
            if sample == -32 { path.move(to: edge) } else { path.addLine(to: edge) }
        }
        return path
    }

    func outline(underlapping: Bool) -> Path {
        var path = margin(underlapping: underlapping)
        guard !path.isEmpty else { return Path() }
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
        var path = Path()
        path.move(to: point(side * 0.18, at: base * 0.72))
        path.addCurve(to: rim(side * 0.48),
                      control1: point(side * 0.88, at: base + (tip - base) * 0.22),
                      control2: point(side * 0.94, at: base + (tip - base) * 0.67))
        return path
    }

    /// Lotus veins fan out from the petiole and bifurcate towards the margin.
    func veins() -> (primary: Path, branches: Path) {
        var primary = Path()
        var branches = Path()
        for rib in [-0.66, 0, 0.66] {
            let sway = sin(7 * angle + rib * 3 + 0.8)
            let end = rim(rib + 0.08 * sway)
            let control = point(rib - 0.14 * sway, at: tip * 0.52)
            primary.move(to: .zero)
            primary.addQuadCurve(to: end, control: control)
            // Attach both generations of smaller veins to the actual curved rib.
            for direction in [-1.0, 1.0] {
                for (distance, side) in [(0.49, 0.31), (0.75, 0.16)] {
                    let t = distance + 0.055 * direction * sway
                    let start = CGPoint(x: 2 * t * (1 - t) * control.x + t * t * end.x,
                                        y: 2 * t * (1 - t) * control.y + t * t * end.y)
                    let fork = rib + direction * side
                    let bend = point(fork, at: tip * (t + 0.12))
                    branches.move(to: start)
                    branches.addQuadCurve(to: rim(fork), control: bend)
                }
            }
        }
        return (primary, branches)
    }
}
