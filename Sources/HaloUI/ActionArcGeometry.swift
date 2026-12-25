import CoreGraphics
import Foundation

/// Pure geometry helpers for the Action Arc. Center-origin, y-up (math
/// convention), to match `RadialGeometry`. Kept side-effect-free so we
/// can unit-test chip hit-testing without spinning up SwiftUI.
public enum ActionArcGeometry {
    /// Distance from wheel centre to a chip centre. +60pt felt too
    /// close to the disc once Halo's drop shadow blended in; +90pt is
    /// the sweet spot — chip clears the wheel cleanly while still
    /// sitting between disc and the profile tab strip above.
    @MainActor
    public static var arcRadius: CGFloat {
        HaloUI.Geometry.visibleOuterRadius + 80
    }
    /// Total angular span of the classic 4-chip arc, in degrees.
    public static let arcSpanDegrees: Double = 48
    /// Diameter (≈ hit radius * 2) for each chip.
    public static let chipDiameter: CGFloat = 42
    /// Minimum centre-to-centre distance between adjacent chips: one 42pt chip
    /// disc plus 24pt for the bottom pill label and the next chip's top-left
    /// digit badge (`66pt`), while staying just inside the classic 4-chip
    /// default-wheel chord (`66.69pt` at `48°`, `r = 239.6pt`).
    public static let minChipSpacing: CGFloat = chipDiameter + 24

    /// Nominal span for `chipCount` chips: 4 → 48° (classic arc), 5 → 70°,
    /// 6+ → 102°. Fewer than 4 keeps 48°. Chosen so 5–6 chip vertical arcs
    /// (3 / 9 o'clock) keep ≥ 64pt vertical centre-to-centre clearance between
    /// every adjacent chip pair on the default wheel, preventing pill-label /
    /// digit-badge overlap.
    public static func arcSpanDegrees(forChipCount chipCount: Int) -> Double {
        switch chipCount {
        case ...4: return arcSpanDegrees
        case 5:    return 70
        default:   return 102
        }
    }

    /// Span actually used at `radius`. Widens the nominal span when the
    /// arc radius is small enough (e.g. a 280pt wheel) that the nominal
    /// step would put adjacent chips closer than `minChipSpacing`.
    public static func arcSpanDegrees(forChipCount chipCount: Int, radius: CGFloat) -> Double {
        let nominal = arcSpanDegrees(forChipCount: chipCount)
        guard chipCount > 1, radius > 0 else { return nominal }
        let halfChordRatio = min(1, Double(minChipSpacing + 0.5) / (2 * Double(radius)))
        let minStepDegrees = 2 * asin(halfChordRatio) * 180 / .pi
        return max(nominal, minStepDegrees * Double(chipCount - 1))
    }

    /// Bearing (radians, math convention) of chip `chipIndex` fanned around
    /// `slotAngle`. Shared by hit-testing and `ActionArcView` so render and
    /// hit-test cannot drift apart.
    public static func chipAngle(
        chipIndex: Int,
        chipCount: Int,
        slotAngle: Double,
        radius: CGFloat
    ) -> Double {
        let spanRad = arcSpanDegrees(forChipCount: chipCount, radius: radius) * .pi / 180
        let step = spanRad / Double(max(chipCount - 1, 1))
        let start = slotAngle + spanRad / 2
        return start - step * Double(chipIndex)
    }
    /// Cursor cushion past the visual chip rim so a cursor "near" the chip
    /// (including over its pill label or between wider 5–6 chip spans) still
    /// counts as hover.
    public static let hitPadding: CGFloat = 14

    /// Distance from wheel centre to a chip centre for the given ring layout.
    /// Single-ring wheels keep the exact `arcRadius` constant; concentric
    /// multi-ring wheels push chips cleanly outside the expanded disc rim.
    @MainActor
    public static func arcRadius(for layout: RadialRingLayout) -> CGFloat {
        if !layout.isMultiRing {
            return arcRadius
        }
        return max(arcRadius, layout.discDiameter / 2 + 34)
    }

    /// Slot bearing in math convention (12 o'clock = π/2, clockwise).
    public static func slotAngle(slotIndex: Int, sectorCount: Int) -> Double {
        let slice = 2 * .pi / Double(max(sectorCount, 1))
        return .pi / 2 - Double(slotIndex) * slice
    }

    /// Slot bearing in math convention (12 o'clock = π/2, clockwise) using the
    /// slot's concentric ring on multi-ring wheels.
    public static func slotAngle(slotIndex: Int, in layout: RadialRingLayout) -> Double {
        layout.bearingRadians(forSlot: slotIndex)
    }

    /// Centre of chip `idx` (math-convention coords, y-up) for a specific ring
    /// layout. Mirrors `ActionArcView.chipPosition(at:)`.
    @MainActor
    public static func chipCenter(
        chipIndex: Int,
        slotIndex: Int,
        layout: RadialRingLayout,
        chipCount: Int
    ) -> CGPoint {
        let r = arcRadius(for: layout)
        let a = chipAngle(
            chipIndex: chipIndex,
            chipCount: chipCount,
            slotAngle: slotAngle(slotIndex: slotIndex, in: layout),
            radius: r
        )
        return CGPoint(x: cos(a) * r, y: sin(a) * r)
    }

    /// Centre of chip `idx` (math-convention coords, y-up). Mirrors
    /// `ActionArcView.chipPosition(at:)`.
    @MainActor
    public static func chipCenter(
        chipIndex: Int,
        slotIndex: Int,
        sectorCount: Int,
        chipCount: Int
    ) -> CGPoint {
        if sectorCount > 12 {
            let layout = RadialGeometry.liveRingLayout(slotCount: sectorCount)
            return chipCenter(
                chipIndex: chipIndex,
                slotIndex: slotIndex,
                layout: layout,
                chipCount: chipCount
            )
        }
        // SwiftUI's offset y goes down, but our chipPosition negates sin
        // for that; here we return math-convention y-up for the hit-test
        // helper to consume.
        let r = arcRadius
        let a = chipAngle(
            chipIndex: chipIndex,
            chipCount: chipCount,
            slotAngle: slotAngle(slotIndex: slotIndex, sectorCount: sectorCount),
            radius: r
        )
        return CGPoint(x: cos(a) * r, y: sin(a) * r)
    }

    /// Closest chip to `point` for a specific ring layout, or nil if no chip
    /// is within hit radius.
    @MainActor
    public static func chipIndex(
        forCenteredPoint point: CGPoint,
        slotIndex: Int,
        layout: RadialRingLayout,
        chipCount: Int
    ) -> Int? {
        let hitR = chipDiameter / 2 + hitPadding
        let hitR2 = hitR * hitR
        var best: (idx: Int, d2: CGFloat)?
        for i in 0..<chipCount {
            let c = chipCenter(
                chipIndex: i,
                slotIndex: slotIndex,
                layout: layout,
                chipCount: chipCount
            )
            let dx = c.x - point.x
            let dy = c.y - point.y
            let d2 = dx * dx + dy * dy
            guard d2 <= hitR2 else { continue }
            if best == nil || d2 < best!.d2 { best = (i, d2) }
        }
        return best?.idx
    }

    /// Closest chip to `point`, or nil if no chip is within hit radius.
    /// Input `point` is in math-convention coordinates relative to the
    /// wheel centre (y-up). HaloWindow's cursor timer already produces
    /// y-up coords (Cocoa's mouse.y is y-up), so no flipping needed —
    /// the previous version flipped y a second time, which made the
    /// comparison miss for every slot except those where chip y ≈ 0.
    ///
    /// We compare squared distances against `(chipDiameter/2 + hitPadding)^2`
    /// so the user can "approach" a chip without pixel-perfect aiming.
    @MainActor
    public static func chipIndex(
        forCenteredPoint point: CGPoint,
        slotIndex: Int,
        sectorCount: Int,
        chipCount: Int
    ) -> Int? {
        if sectorCount > 12 {
            let layout = RadialGeometry.liveRingLayout(slotCount: sectorCount)
            return chipIndex(
                forCenteredPoint: point,
                slotIndex: slotIndex,
                layout: layout,
                chipCount: chipCount
            )
        }
        let hitR = chipDiameter / 2 + hitPadding
        let hitR2 = hitR * hitR
        var best: (idx: Int, d2: CGFloat)?
        for i in 0..<chipCount {
            let c = chipCenter(
                chipIndex: i,
                slotIndex: slotIndex,
                sectorCount: sectorCount,
                chipCount: chipCount
            )
            let dx = c.x - point.x
            let dy = c.y - point.y
            let d2 = dx * dx + dy * dy
            guard d2 <= hitR2 else { continue }
            if best == nil || d2 < best!.d2 { best = (i, d2) }
        }
        return best?.idx
    }
}
