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
    /// vertical (3 / 9 o'clock) 4–6 chip arcs: clears the upper chip's bottom
    /// pill label (`32pt + ~9–10pt half-height ≈ 41–42pt`) against the lower
    /// chip's top-left digit badge / disc top (`~21.6pt`) with positive margin.
    public static let minVerticalChipSpacing: CGFloat = 64

    /// Nominal span for `chipCount` chips: 4 → 48° (classic arc), 5 → 70°,
    /// 6+ → 102°. Fewer than 4 keeps 48°. Chosen so 4–6 chip vertical arcs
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

    /// Maximum non-wrapping angular span in degrees for `chipCount` chips around
    /// a full circle (`360 * (n - 1) / n` for `n > 1`, `0` otherwise), leaving
    /// at least `360 / n` degrees between the outermost chips so they never wrap
    /// or overlap across the antipode.
    public static func maxSpanDegrees(forChipCount chipCount: Int) -> Double {
        chipCount > 1 ? 360.0 * Double(chipCount - 1) / Double(chipCount) : 0
    }

    /// Maximum non-wrapping half-span in radians for `chipCount` chips
    /// (`π * (n - 1) / n` for `n > 1`, `0` otherwise).
    public static func maxHalfSpanRadians(forChipCount chipCount: Int) -> Double {
        chipCount > 1 ? .pi * Double(chipCount - 1) / Double(chipCount) : 0
    }

    /// Span actually used at `radius`. Widens the nominal span when the
    /// arc radius is small enough (e.g. a 280pt wheel) that the nominal
    /// step would put adjacent chips closer than `minChipSpacing`, or when
    /// a 4–6 chip vertical arc needs extra outer clearance to satisfy
    /// `minVerticalChipSpacing`. Never exceeds `maxSpanDegrees(forChipCount:)`
    /// so chips cannot wrap past a full circle.
    public static func arcSpanDegrees(forChipCount chipCount: Int, radius: CGFloat) -> Double {
        let baseSpan = chordSafeSpanDegrees(forChipCount: chipCount, radius: radius)
        guard chipCount >= 4, radius.isFinite, radius > 0 else { return baseSpan }
        let maxSpan = maxSpanDegrees(forChipCount: chipCount)
        let maxHalfSpan = maxHalfSpanRadians(forChipCount: chipCount)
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
        if !outer.isFinite || outer >= maxHalfSpan {
            return maxSpan
        }
        let targetHalfSpan = baseSpan * .pi / 360
        if outer > targetHalfSpan {
            return min(maxSpan, 2 * outer * 180 / .pi)
        }
        return min(maxSpan, baseSpan)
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
        guard slotAngle.isFinite else { return 0 }
        if chipIndex >= 0, chipIndex < chipCount {
            var matchedOffset: Double?
            forEachChipAngleOffset(forChipCount: chipCount, radius: radius) { idx, offset in
                if idx == chipIndex {
                    matchedOffset = offset
                }
            }
            if let offset = matchedOffset {
                return slotAngle + offset
            }
        }
        guard chipCount > 1 else { return slotAngle }
        let spanRad = arcSpanDegrees(forChipCount: chipCount, radius: radius) * .pi / 180
        let step = spanRad / Double(chipCount - 1)
        let start = slotAngle + spanRad / 2
        return start - step * Double(chipIndex)
    }

    /// Minimum span in degrees needed so adjacent chips at `radius` clear
    /// `minChipSpacing` along the chord, capped to `maxSpanDegrees(forChipCount:)`
    /// so chips never wrap around a full circle.
    private static func chordSafeSpanDegrees(forChipCount chipCount: Int, radius: CGFloat) -> Double {
        let nominal = arcSpanDegrees(forChipCount: chipCount)
        guard chipCount > 1, radius.isFinite, radius > 0 else { return nominal }
        let halfChordRatio = min(1, Double(minChipSpacing + 0.5) / (2 * Double(radius)))
        let minStepDegrees = 2 * asin(halfChordRatio) * 180 / .pi
        return min(
            maxSpanDegrees(forChipCount: chipCount),
            max(nominal, minStepDegrees * Double(chipCount - 1))
        )
    }

    /// Allocation-free layout parameters for symmetric per-chip angular offsets
    /// (radians, positive → negative) around a slot's bearing at `radius`.
    private enum ChipOffsetLayout {
        case empty
        case single(Double)
        case uniform(halfSpan: Double, step: Double)
        case nonUniform(
            radius: Double,
            baseStep: Double,
            minStepChord: Double,
            targetDy: Double
        )
    }

    /// Resolves the offset distribution for `chipCount` chips at `radius`
    /// without heap allocations:
    ///
    /// - 1 chip centers at 0; 2–3 chips keep uniform spacing over the chord-safe span.
    /// - 4–6+ chips keep uniform spacing whenever every adjacent pair at
    ///   3 / 9 o'clock already clears `minVerticalChipSpacing` (true on
    ///   default `380pt` and larger wheels, preserving the classic `48°`
    ///   4-chip arc). On compact wheels (`280–360pt`), outer chips sit steeply
    ///   enough that equal angular steps pinch `|Δy|`; we smoothly tighten the
    ///   inner step toward `minChipSpacing` (and widen the outer span only
    ///   when required) so every adjacent pair meets both chord and vertical
    ///   clearance without pushing chips outside the canvas.
    private static func offsetLayout(forChipCount chipCount: Int, radius: CGFloat) -> ChipOffsetLayout {
        guard chipCount > 0 else { return .empty }
        guard chipCount > 1 else {
            return .single(0)
        }
        let baseSpanRad = chordSafeSpanDegrees(forChipCount: chipCount, radius: radius) * .pi / 180
        let halfSpan = baseSpanRad / 2

        let uniformStep = baseSpanRad / Double(chipCount - 1)
        guard chipCount >= 4, radius.isFinite, radius > 0 else {
            return .uniform(halfSpan: halfSpan, step: uniformStep)
        }

        let targetDy = Double(minVerticalChipSpacing) + 0.1
        let r = Double(radius)
        var uniformMinDy = Double.infinity
        var prevAngle = halfSpan - uniformStep * 0
        for i in 1..<chipCount {
            let angle = halfSpan - uniformStep * Double(i)
            uniformMinDy = min(uniformMinDy, r * (sin(prevAngle) - sin(angle)))
            prevAngle = angle
        }
        if uniformMinDy >= targetDy {
            return .uniform(halfSpan: halfSpan, step: uniformStep)
        }

        let maxHalfSpan = maxHalfSpanRadians(forChipCount: chipCount)
        let halfChordRatio = min(1, Double(minChipSpacing + 0.5) / (2 * r))
        let minStepChord = 2 * asin(halfChordRatio)

        let tightOuter = outerPositiveOffset(
            chipCount: chipCount,
            radius: r,
            baseStep: minStepChord,
            minStepChord: minStepChord,
            targetDy: targetDy
        )
        if !tightOuter.isFinite || tightOuter >= maxHalfSpan {
            return .uniform(halfSpan: maxHalfSpan, step: 2 * .pi / Double(chipCount))
        }
        let chosenBaseStep: Double
        if tightOuter >= halfSpan {
            chosenBaseStep = minStepChord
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
                if outer <= halfSpan {
                    lo = mid
                } else {
                    hi = mid
                }
            }
            chosenBaseStep = lo
            let chosenOuter = outerPositiveOffset(
                chipCount: chipCount,
                radius: r,
                baseStep: chosenBaseStep,
                minStepChord: minStepChord,
                targetDy: targetDy
            )
            if !chosenOuter.isFinite || chosenOuter >= maxHalfSpan {
                return .uniform(halfSpan: maxHalfSpan, step: 2 * .pi / Double(chipCount))
            }
        }

        return .nonUniform(
            radius: r,
            baseStep: chosenBaseStep,
            minStepChord: minStepChord,
            targetDy: targetDy
        )
    }

    /// Allocation-free iteration over `(chipIndex, angleOffset)` pairs around a
    /// slot bearing. Invokes `body` once per chip in `0..<chipCount` (note:
    /// non-uniform layouts emit mirrored pairs from inner to outer).
    internal static func forEachChipAngleOffset(
        forChipCount chipCount: Int,
        radius: CGFloat,
        _ body: (Int, Double) -> Void
    ) {
        switch offsetLayout(forChipCount: chipCount, radius: radius) {
        case .empty:
            return
        case .single(let offset):
            body(0, offset)
        case .uniform(let halfSpan, let step):
            for i in 0..<chipCount {
                body(i, halfSpan - step * Double(i))
            }
        case .nonUniform(let r, let baseStep, let minStepChord, let targetDy):
            let halfCount = chipCount / 2
            let isEven = chipCount.isMultiple(of: 2)
            let negStart = isEven ? halfCount : halfCount + 1
            if !isEven {
                body(halfCount, 0)
            }
            forEachPositiveOffset(
                chipCount: chipCount,
                radius: r,
                baseStep: baseStep,
                minStepChord: minStepChord,
                targetDy: targetDy
            ) { k, angle in
                body(halfCount - 1 - k, angle)
                body(negStart + k, -angle)
            }
        }
    }

    /// Allocation-free scalar version of the outermost positive offset used
    /// inside `arcSpanDegrees` and the binary search in `offsetLayout`.
    private static func outerPositiveOffset(
        chipCount: Int,
        radius: Double,
        baseStep: Double,
        minStepChord: Double,
        targetDy: Double
    ) -> Double {
        var outermost = 0.0
        forEachPositiveOffset(
            chipCount: chipCount,
            radius: radius,
            baseStep: baseStep,
            minStepChord: minStepChord,
            targetDy: targetDy
        ) { _, angle in
            outermost = angle
        }
        return outermost
    }

    /// Visits positive-side angular offsets (inner → outer, index `0..<halfCount`)
    /// without heap allocation, ensuring each adjacent pair satisfies both
    /// `max(baseStep, minStepChord)` angular separation and `targetDy` vertical
    /// clearance at 3 / 9 o'clock.
    private static func forEachPositiveOffset(
        chipCount: Int,
        radius: Double,
        baseStep: Double,
        minStepChord: Double,
        targetDy: Double,
        _ body: (Int, Double) -> Void
    ) {
        let halfCount = chipCount / 2
        guard halfCount > 0,
              radius.isFinite, radius > 0,
              baseStep.isFinite, minStepChord.isFinite, targetDy.isFinite else { return }
        let stepFloor = max(baseStep, minStepChord)

        var prevAngle: Double
        var prevY: Double
        let startIndex: Int
        if chipCount.isMultiple(of: 2) {
            let a0 = max(stepFloor / 2, asin(min(1, (targetDy / 2) / radius)))
            body(0, a0)
            prevAngle = a0
            prevY = radius * sin(min(a0, .pi / 2))
            startIndex = 1
        } else {
            prevAngle = 0
            prevY = 0
            startIndex = 0
        }

        for k in startIndex..<halfCount {
            let aStep = prevAngle + stepFloor
            let ratio = (prevY + targetDy) / radius
            let aVert = ratio < 1 ? asin(ratio) : .pi / 2
            let angle = max(aStep, aVert)
            body(k, angle)
            prevAngle = angle
            prevY = radius * sin(min(angle, .pi / 2))
        }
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
        let base = (arcRadius.isFinite && arcRadius > 0) ? arcRadius : 0
        if !layout.isMultiRing {
            return base
        }
        guard layout.discDiameter.isFinite, layout.discDiameter > 0 else {
            return base
        }
        return max(base, layout.discDiameter / 2 + 34)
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

    /// Computes a rigid-body screen-edge translation `(dx, dy)` in math `y`-up
    /// coordinates so the entire chip arc (including top-left digit badges and
    /// bottom caption pills) stays inside `visibleBounds` intersected with the
    /// canvas without distorting inter-chip spacing.
    ///
    /// Returns `.zero` immediately when `visibleBounds == nil` or any geometry
    /// input is non-finite / non-positive, preserving exact nominal placement.
    public static func arcGroupTranslation(
        forSlotAngle baseAngle: Double,
        chipCount: Int,
        radius r: CGFloat,
        canvasDiameter: CGFloat? = nil,
        visibleBounds: CGRect? = nil,
        edgeMargin: CGFloat = 8
    ) -> CGPoint {
        guard let visibleBounds,
              !visibleBounds.isNull,
              !visibleBounds.isInfinite,
              visibleBounds.origin.x.isFinite,
              visibleBounds.origin.y.isFinite,
              visibleBounds.size.width.isFinite,
              visibleBounds.size.height.isFinite,
              visibleBounds.size.width > 0,
              visibleBounds.size.height > 0,
              visibleBounds.minX.isFinite,
              visibleBounds.maxX.isFinite,
              visibleBounds.minY.isFinite,
              visibleBounds.maxY.isFinite,
              chipCount > 0,
              baseAngle.isFinite,
              r.isFinite,
              r > 0
        else { return .zero }

        // Convert SwiftUI center-origin y-down visible bounds into math y-up.
        var left = visibleBounds.minX
        var right = visibleBounds.maxX
        var bottom = -visibleBounds.maxY
        var top = -visibleBounds.minY

        if let canvasDiameter, canvasDiameter.isFinite, canvasDiameter > 0 {
            let half = canvasDiameter / 2
            left = max(left, -half)
            right = min(right, half)
            bottom = max(bottom, -half)
            top = min(top, half)
        }
        guard left.isFinite, right.isFinite, bottom.isFinite, top.isFinite,
              right > left, top > bottom
        else { return .zero }

        let safeMargin = edgeMargin.isFinite ? max(0, edgeMargin) : 8
        let badgeReach = max(chipDiameter / 2, chipDiameter * 0.36 + 6.5)
        let leftInset = badgeReach + safeMargin
        let rightInset = chipDiameter / 2 + safeMargin
        let topInset = badgeReach + safeMargin
        let bottomInset = chipDiameter / 2 + 11 + 9 + safeMargin

        let safeMinX = left + leftInset
        let safeMaxX = right - rightInset
        let safeMinY = bottom + bottomInset
        let safeMaxY = top - topInset

        var minX = CGFloat.infinity
        var maxX = -CGFloat.infinity
        var minY = CGFloat.infinity
        var maxY = -CGFloat.infinity
        var hasChip = false
        forEachChipAngleOffset(forChipCount: chipCount, radius: r) { _, offset in
            let a = baseAngle + offset
            guard a.isFinite else { return }
            let x = cos(a) * r
            let y = sin(a) * r
            guard x.isFinite, y.isFinite else { return }
            minX = min(minX, x)
            maxX = max(maxX, x)
            minY = min(minY, y)
            maxY = max(maxY, y)
            hasChip = true
        }
        guard hasChip, minX.isFinite, maxX.isFinite, minY.isFinite, maxY.isFinite else {
            return .zero
        }

        func midpoint(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
            let span = b - a
            return span.isFinite ? (a + span / 2) : (a / 2 + b / 2)
        }

        func axisDelta(
            groupMin: CGFloat,
            groupMax: CGFloat,
            safeMin: CGFloat,
            safeMax: CGFloat,
            boundMin: CGFloat,
            boundMax: CGFloat
        ) -> CGFloat {
            if safeMin.isFinite, safeMax.isFinite, safeMin <= safeMax {
                let groupSpan = groupMax - groupMin
                let safeSpan = safeMax - safeMin
                let fitsInSafe: Bool
                if groupSpan.isFinite && safeSpan.isFinite {
                    fitsInSafe = groupSpan <= safeSpan
                } else {
                    fitsInSafe = (groupMax / 2 - groupMin / 2) <= (safeMax / 2 - safeMin / 2)
                }
                if fitsInSafe {
                    if groupMax > safeMax {
                        return safeMax - groupMax
                    }
                    if groupMin < safeMin {
                        return safeMin - groupMin
                    }
                    return 0
                }
                return midpoint(safeMin, safeMax) - midpoint(groupMin, groupMax)
            }
            return midpoint(boundMin, boundMax) - midpoint(groupMin, groupMax)
        }

        let rawDX = axisDelta(
            groupMin: minX,
            groupMax: maxX,
            safeMin: safeMinX,
            safeMax: safeMaxX,
            boundMin: left,
            boundMax: right
        )
        let rawDY = axisDelta(
            groupMin: minY,
            groupMax: maxY,
            safeMin: safeMinY,
            safeMax: safeMaxY,
            boundMin: bottom,
            boundMax: top
        )
        return CGPoint(
            x: rawDX.isFinite ? rawDX : 0,
            y: rawDY.isFinite ? rawDY : 0
        )
    }

    /// Returns the horizontal shift (in canvas points, relative to the chip
    /// disc's center) needed to keep a chip's caption pill inside the visible
    /// display bounds (and canvas bounds) with `edgeMargin` clearance.
    /// Returns `0` when the centered pill already fits or inputs are non-finite.
    public static func clampedChipLabelOffsetX(
        chipCenterX: CGFloat,
        labelWidth: CGFloat,
        canvasDiameter: CGFloat,
        visibleBounds: CGRect?,
        edgeMargin: CGFloat = 8
    ) -> CGFloat {
        guard chipCenterX.isFinite,
              labelWidth.isFinite, labelWidth > 0,
              canvasDiameter.isFinite, canvasDiameter > 0,
              edgeMargin.isFinite, edgeMargin >= 0
        else { return 0 }

        let canvasHalf = canvasDiameter / 2
        var rawLeft = -canvasHalf
        var rawRight = canvasHalf

        if let visibleBounds,
           !visibleBounds.isNull,
           !visibleBounds.isInfinite,
           visibleBounds.origin.x.isFinite,
           visibleBounds.origin.y.isFinite,
           visibleBounds.size.width.isFinite,
           visibleBounds.size.height.isFinite,
           visibleBounds.size.width > 0,
           visibleBounds.size.height > 0,
           visibleBounds.minX.isFinite,
           visibleBounds.maxX.isFinite {
            rawLeft = max(rawLeft, visibleBounds.minX)
            rawRight = min(rawRight, visibleBounds.maxX)
        }

        let leftBound = rawLeft + edgeMargin
        let rightBound = rawRight - edgeMargin
        guard leftBound.isFinite, rightBound.isFinite else { return 0 }

        if rightBound <= leftBound {
            let rawSpan = rawRight - rawLeft
            if rawSpan.isFinite, rawSpan > 0 {
                let mid = rawLeft + rawSpan / 2
                let dx = mid - chipCenterX
                return dx.isFinite ? dx : 0
            }
            return 0
        }

        let span = rightBound - leftBound
        guard span.isFinite else { return 0 }

        if labelWidth >= span {
            let mid = leftBound + span / 2
            let dx = mid - chipCenterX
            return dx.isFinite ? dx : 0
        } else {
            let half = labelWidth / 2
            let targetCenterX = min(max(chipCenterX, leftBound + half), rightBound - half)
            let dx = targetCenterX - chipCenterX
            return dx.isFinite ? dx : 0
        }
    }

    /// Centre of chip `idx` (math-convention coords, y-up) for a specific ring
    /// layout. Mirrors `ActionArcView.chipPosition(at:canvasDiameter:)`.
    @MainActor
    public static func chipCenter(
        chipIndex: Int,
        slotIndex: Int,
        layout: RadialRingLayout,
        chipCount: Int,
        canvasDiameter: CGFloat? = nil,
        visibleBounds: CGRect? = nil
    ) -> CGPoint {
        guard chipCount > 0 else { return .zero }
        let r = arcRadius(for: layout)
        let baseAngle = slotAngle(slotIndex: slotIndex, in: layout)
        guard r.isFinite, r > 0, baseAngle.isFinite else { return .zero }
        let a = chipAngle(
            chipIndex: chipIndex,
            chipCount: chipCount,
            slotAngle: baseAngle,
            radius: r
        )
        guard a.isFinite else { return .zero }
        let shift = arcGroupTranslation(
            forSlotAngle: baseAngle,
            chipCount: chipCount,
            radius: r,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )
        let x = cos(a) * r + shift.x
        let y = sin(a) * r + shift.y
        guard x.isFinite, y.isFinite else { return .zero }
        return CGPoint(x: x, y: y)
    }

    /// Centre of chip `idx` (math-convention coords, y-up). Mirrors
    /// `ActionArcView.chipPosition(at:canvasDiameter:)`.
    @MainActor
    public static func chipCenter(
        chipIndex: Int,
        slotIndex: Int,
        sectorCount: Int,
        chipCount: Int,
        canvasDiameter: CGFloat? = nil,
        visibleBounds: CGRect? = nil
    ) -> CGPoint {
        guard chipCount > 0 else { return .zero }
        if sectorCount > 12 {
            let layout = RadialGeometry.liveRingLayout(slotCount: sectorCount)
            return chipCenter(
                chipIndex: chipIndex,
                slotIndex: slotIndex,
                layout: layout,
                chipCount: chipCount,
                canvasDiameter: canvasDiameter,
                visibleBounds: visibleBounds
            )
        }
        // SwiftUI's offset y goes down, but our chipPosition negates sin
        // for that; here we return math-convention y-up for the hit-test
        // helper to consume.
        let r = arcRadius
        guard r.isFinite, r > 0 else { return .zero }
        let baseAngle = slotAngle(slotIndex: slotIndex, sectorCount: sectorCount)
        guard baseAngle.isFinite else { return .zero }
        let a = chipAngle(
            chipIndex: chipIndex,
            chipCount: chipCount,
            slotAngle: baseAngle,
            radius: r
        )
        guard a.isFinite else { return .zero }
        let shift = arcGroupTranslation(
            forSlotAngle: baseAngle,
            chipCount: chipCount,
            radius: r,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )
        let x = cos(a) * r + shift.x
        let y = sin(a) * r + shift.y
        guard x.isFinite, y.isFinite else { return .zero }
        return CGPoint(x: x, y: y)
    }

    /// Closest chip to `point` for a specific ring layout, or nil if no chip
    /// is within hit radius.
    @MainActor
    public static func chipIndex(
        forCenteredPoint point: CGPoint,
        slotIndex: Int,
        layout: RadialRingLayout,
        chipCount: Int,
        canvasDiameter: CGFloat? = nil,
        visibleBounds: CGRect? = nil
    ) -> Int? {
        guard chipCount > 0, point.x.isFinite, point.y.isFinite else { return nil }
        let r = arcRadius(for: layout)
        let baseAngle = slotAngle(slotIndex: slotIndex, in: layout)
        return closestChipIndex(
            forCenteredPoint: point,
            slotAngle: baseAngle,
            radius: r,
            chipCount: chipCount,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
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
        chipCount: Int,
        canvasDiameter: CGFloat? = nil,
        visibleBounds: CGRect? = nil
    ) -> Int? {
        guard chipCount > 0, point.x.isFinite, point.y.isFinite else { return nil }
        if sectorCount > 12 {
            let layout = RadialGeometry.liveRingLayout(slotCount: sectorCount)
            return chipIndex(
                forCenteredPoint: point,
                slotIndex: slotIndex,
                layout: layout,
                chipCount: chipCount,
                canvasDiameter: canvasDiameter,
                visibleBounds: visibleBounds
            )
        }
        return closestChipIndex(
            forCenteredPoint: point,
            slotAngle: slotAngle(slotIndex: slotIndex, sectorCount: sectorCount),
            radius: arcRadius,
            chipCount: chipCount,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )
    }

    internal static func closestChipIndex(
        forCenteredPoint point: CGPoint,
        slotAngle baseAngle: Double,
        radius r: CGFloat,
        chipCount: Int,
        canvasDiameter: CGFloat? = nil,
        visibleBounds: CGRect? = nil
    ) -> Int? {
        guard chipCount > 0,
              point.x.isFinite, point.y.isFinite,
              baseAngle.isFinite,
              r.isFinite, r > 0 else { return nil }
        let shift = arcGroupTranslation(
            forSlotAngle: baseAngle,
            chipCount: chipCount,
            radius: r,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )
        let hitR = chipDiameter / 2 + hitPadding
        let hitR2 = hitR * hitR
        var best: (idx: Int, d2: CGFloat)?
        forEachChipAngleOffset(forChipCount: chipCount, radius: r) { i, offset in
            let a = baseAngle + offset
            let dx = (cos(a) * r + shift.x) - point.x
            let dy = (sin(a) * r + shift.y) - point.y
            let d2 = dx * dx + dy * dy
            guard d2.isFinite, d2 <= hitR2 else { return }
            if let current = best {
                if d2 < current.d2 || (d2 == current.d2 && i < current.idx) {
                    best = (i, d2)
                }
            } else {
                best = (i, d2)
            }
        }
        return best?.idx
    }
}
