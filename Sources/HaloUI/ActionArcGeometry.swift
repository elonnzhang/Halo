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
    /// Minimum vertical centre-to-centre distance between adjacent chips on
    /// vertical (3 / 9 o'clock) 5–6 chip arcs: clears the upper chip's bottom
    /// pill label (`32pt + ~9–10pt half-height ≈ 41–42pt`) against the lower
    /// chip's top-left digit badge / disc top (`~21.6pt`) with positive margin.
    public static let minVerticalChipSpacing: CGFloat = 64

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
    /// step would put adjacent chips closer than `minChipSpacing`, or when
    /// a 5–6 chip vertical arc needs extra outer clearance to satisfy
    /// `minVerticalChipSpacing`.
    public static func arcSpanDegrees(forChipCount chipCount: Int, radius: CGFloat) -> Double {
        let baseSpan = chordSafeSpanDegrees(forChipCount: chipCount, radius: radius)
        guard chipCount >= 5, radius > 0 else { return baseSpan }
        let r = Double(radius)
        let halfChordRatio = min(1, Double(minChipSpacing + 0.5) / (2 * r))
        let minStepChord = 2 * asin(halfChordRatio)
        let targetDy = Double(minVerticalChipSpacing) + 0.1
        let outer = outerPositiveOffset(
            chipCount: chipCount,
            radius: r,
            baseStep: minStepChord,
            minStepChord: minStepChord,
            targetDy: targetDy
        )
        let targetHalfSpan = baseSpan * .pi / 360
        if outer > targetHalfSpan {
            return 2 * outer * 180 / .pi
        }
        return baseSpan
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
        let offsets = chipAngleOffsets(forChipCount: chipCount, radius: radius)
        if chipIndex >= 0, chipIndex < offsets.count {
            return slotAngle + offsets[chipIndex]
        }
        let spanRad = arcSpanDegrees(forChipCount: chipCount, radius: radius) * .pi / 180
        let step = spanRad / Double(max(chipCount - 1, 1))
        let start = slotAngle + spanRad / 2
        return start - step * Double(chipIndex)
    }

    /// Minimum span in degrees needed so adjacent chips at `radius` clear
    /// `minChipSpacing` along the chord.
    private static func chordSafeSpanDegrees(forChipCount chipCount: Int, radius: CGFloat) -> Double {
        let nominal = arcSpanDegrees(forChipCount: chipCount)
        guard chipCount > 1, radius > 0 else { return nominal }
        let halfChordRatio = min(1, Double(minChipSpacing + 0.5) / (2 * Double(radius)))
        let minStepDegrees = 2 * asin(halfChordRatio) * 180 / .pi
        return max(nominal, minStepDegrees * Double(chipCount - 1))
    }

    /// Symmetric per-chip angular offsets (radians, positive → negative) around
    /// a slot's bearing at `radius`.
    ///
    /// - 1–4 chips keep uniform spacing over the chord-safe span (preserving
    ///   the classic 48° 4-chip arc on default wheels).
    /// - 5–6+ chips keep uniform spacing whenever the outer pair at 3 / 9
    ///   o'clock already clears `minVerticalChipSpacing` (true on default
    ///   `380pt` and larger wheels). On compact wheels (`280–360pt`), outer
    ///   chips sit steeply enough that equal angular steps pinch `|Δy|`; we
    ///   smoothly tighten the inner step toward `minChipSpacing` (and widen
    ///   the outer span only when required) so every adjacent pair meets both
    ///   chord and vertical clearance without pushing chips outside the canvas.
    private static func chipAngleOffsets(forChipCount chipCount: Int, radius: CGFloat) -> [Double] {
        let baseSpanRad = chordSafeSpanDegrees(forChipCount: chipCount, radius: radius) * .pi / 180
        guard chipCount > 1 else {
            return chipCount == 1 ? [baseSpanRad / 2] : []
        }

        let uniformStep = baseSpanRad / Double(chipCount - 1)
        let uniform = (0..<chipCount).map { baseSpanRad / 2 - uniformStep * Double($0) }
        guard chipCount >= 5, radius > 0 else { return uniform }

        let targetDy = Double(minVerticalChipSpacing) + 0.1
        let r = Double(radius)
        let uniformMinDy = zip(uniform, uniform.dropFirst()).reduce(Double.infinity) { best, pair in
            min(best, r * (sin(pair.0) - sin(pair.1)))
        }
        if uniformMinDy >= targetDy {
            return uniform
        }

        let halfChordRatio = min(1, Double(minChipSpacing + 0.5) / (2 * r))
        let minStepChord = 2 * asin(halfChordRatio)
        let targetHalfSpan = baseSpanRad / 2

        let tightOuter = outerPositiveOffset(
            chipCount: chipCount,
            radius: r,
            baseStep: minStepChord,
            minStepChord: minStepChord,
            targetDy: targetDy
        )
        let positive: [Double]
        if tightOuter >= targetHalfSpan {
            positive = positiveOffsets(
                chipCount: chipCount,
                radius: r,
                baseStep: minStepChord,
                minStepChord: minStepChord,
                targetDy: targetDy
            )
        } else {
            var lo = minStepChord
            var hi = uniformStep
            for _ in 0..<40 {
                let mid = (lo + hi) / 2
                let outer = outerPositiveOffset(
                    chipCount: chipCount,
                    radius: r,
                    baseStep: mid,
                    minStepChord: minStepChord,
                    targetDy: targetDy
                )
                if outer <= targetHalfSpan {
                    lo = mid
                } else {
                    hi = mid
                }
            }
            positive = positiveOffsets(
                chipCount: chipCount,
                radius: r,
                baseStep: lo,
                minStepChord: minStepChord,
                targetDy: targetDy
            )
        }

        if chipCount.isMultiple(of: 2) {
            return positive.reversed() + positive.map(-)
        } else {
            return positive.reversed() + [0] + positive.map(-)
        }
    }

    /// Allocation-free scalar version of `positiveOffsets(...).last` used inside
    /// `arcSpanDegrees` and the binary search in `chipAngleOffsets`.
    private static func outerPositiveOffset(
        chipCount: Int,
        radius: Double,
        baseStep: Double,
        minStepChord: Double,
        targetDy: Double
    ) -> Double {
        let halfCount = chipCount / 2
        guard halfCount > 0 else { return 0 }
        let stepFloor = max(baseStep, minStepChord)

        var prevAngle: Double
        var prevY: Double
        let startIndex: Int
        if chipCount.isMultiple(of: 2) {
            let a0 = max(stepFloor / 2, asin(min(1, (targetDy / 2) / radius)))
            prevAngle = a0
            prevY = radius * sin(min(a0, .pi / 2))
            startIndex = 1
        } else {
            prevAngle = 0
            prevY = 0
            startIndex = 0
        }

        for _ in startIndex..<halfCount {
            let aStep = prevAngle + stepFloor
            let ratio = (prevY + targetDy) / radius
            let aVert = ratio < 1 ? asin(ratio) : .pi / 2
            let angle = max(aStep, aVert)
            prevAngle = angle
            prevY = radius * sin(min(angle, .pi / 2))
        }
        return prevAngle
    }

    /// Builds the positive-side angular offsets (inner → outer) for `chipCount`
    /// chips, ensuring each adjacent pair satisfies both `max(baseStep, minStepChord)`
    /// angular separation and `targetDy` vertical clearance at 3 / 9 o'clock.
    private static func positiveOffsets(
        chipCount: Int,
        radius: Double,
        baseStep: Double,
        minStepChord: Double,
        targetDy: Double
    ) -> [Double] {
        let halfCount = chipCount / 2
        let stepFloor = max(baseStep, minStepChord)
        var offsets: [Double] = []
        offsets.reserveCapacity(halfCount)

        var prevAngle: Double
        var prevY: Double
        let startIndex: Int
        if chipCount.isMultiple(of: 2) {
            let a0 = max(stepFloor / 2, asin(min(1, (targetDy / 2) / radius)))
            offsets.append(a0)
            prevAngle = a0
            prevY = radius * sin(min(a0, .pi / 2))
            startIndex = 1
        } else {
            prevAngle = 0
            prevY = 0
            startIndex = 0
        }

        for _ in startIndex..<halfCount {
            let aStep = prevAngle + stepFloor
            let ratio = (prevY + targetDy) / radius
            let aVert = ratio < 1 ? asin(ratio) : .pi / 2
            let angle = max(aStep, aVert)
            offsets.append(angle)
            prevAngle = angle
            prevY = radius * sin(min(angle, .pi / 2))
        }
        return offsets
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
        guard chipCount > 0 else { return nil }
        let r = arcRadius(for: layout)
        let baseAngle = slotAngle(slotIndex: slotIndex, in: layout)
        return closestChipIndex(
            forCenteredPoint: point,
            slotAngle: baseAngle,
            radius: r,
            chipCount: chipCount
        )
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
        guard chipCount > 0 else { return nil }
        if sectorCount > 12 {
            let layout = RadialGeometry.liveRingLayout(slotCount: sectorCount)
            return chipIndex(
                forCenteredPoint: point,
                slotIndex: slotIndex,
                layout: layout,
                chipCount: chipCount
            )
        }
        return closestChipIndex(
            forCenteredPoint: point,
            slotAngle: slotAngle(slotIndex: slotIndex, sectorCount: sectorCount),
            radius: arcRadius,
            chipCount: chipCount
        )
    }

    private static func closestChipIndex(
        forCenteredPoint point: CGPoint,
        slotAngle baseAngle: Double,
        radius r: CGFloat,
        chipCount: Int
    ) -> Int? {
        let hitR = chipDiameter / 2 + hitPadding
        let hitR2 = hitR * hitR
        let offsets = chipAngleOffsets(forChipCount: chipCount, radius: r)
        var best: (idx: Int, d2: CGFloat)?
        for i in 0..<offsets.count {
            let a = baseAngle + offsets[i]
            let dx = cos(a) * r - point.x
            let dy = sin(a) * r - point.y
            let d2 = dx * dx + dy * dy
            guard d2 <= hitR2 else { continue }
            if best == nil || d2 < best!.d2 { best = (i, d2) }
        }
        return best?.idx
    }
}
