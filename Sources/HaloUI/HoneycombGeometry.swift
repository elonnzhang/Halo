import CoreGraphics
import Foundation

/// Pure-math helpers shared by the ALL honeycomb lens renderer.
///
/// Kept stateless and free of SwiftUI / AppKit so the math is unit-testable
/// without any rendering harness.
public enum HoneycombGeometry {
    /// Centre of the cell at (`row`, `col`) in an offset honeycomb. Even
    /// rows align with the grid's x origin; odd rows are shifted right
    /// by `spacing / 2` so adjacent rows interlock. Vertical pitch is
    /// `spacing * sin(60°)` ≈ `spacing * 0.866` which yields a regular
    /// hexagonal lattice (every cell has 6 equidistant neighbours).
    ///
    /// `row`/`col` may be negative — the math is uniform across the
    /// plane, so callers can centre the grid by feeding signed indices.
    public static func center(row: Int, col: Int, spacing: CGFloat) -> CGPoint {
        let xShift: CGFloat = row.isMultiple(of: 2) ? 0 : spacing / 2
        let x = CGFloat(col) * spacing + xShift
        let y = CGFloat(row) * spacing * 0.866_025_4   // sin(60°)
        return CGPoint(x: x, y: y)
    }

    /// Default rim dimming depth: icons at the focus radius sit at 64 % opacity.
    public static let rimDepthDefault: CGFloat = 0.36

    /// Rim dimming for the ALL lens: full opacity at the focus,
    /// easing quadratically to `1 - depth` at `radius` and beyond.
    public static func rimOpacity(distance: CGFloat, radius: CGFloat, depth: CGFloat) -> Double {
        let t = radius > 0 ? min(max(distance / radius, 0), 1) : 1
        return 1 - Double(min(max(depth, 0), 1) * t * t)
    }

    /// Fraction of the shorter screen side over which rim dimming falls off.
    /// Denser catalogues use a tighter focus.
    public static func focusRadiusFactor(count: Int) -> CGFloat {
        switch count {
        case 0...34: return 0.52
        case 35...64: return 0.48
        case 65...104: return 0.44
        default: return 0.40
        }
    }

    /// Soft-fade alpha for cells that drift under a fixed overlay during
    /// a pan. Returns 1 when the cell centre is well outside the strip
    /// rect, 0 when it's fully inside, and a linear ramp across a
    /// `band`-pt buffer along each edge.
    public static func stripFadeOpacity(
        cellCenter: CGPoint,
        strip: CGRect?,
        band: CGFloat
    ) -> Double {
        guard let strip = strip, band > 0 else { return 1 }
        if strip.contains(cellCenter) { return 0 }
        let outer = strip.insetBy(dx: -band, dy: -band)
        if !outer.contains(cellCenter) { return 1 }
        let dx = max(strip.minX - cellCenter.x, cellCenter.x - strip.maxX, 0)
        let dy = max(strip.minY - cellCenter.y, cellCenter.y - strip.maxY, 0)
        let dist = max(dx, dy)
        return Double(min(1, dist / band))
    }
}
