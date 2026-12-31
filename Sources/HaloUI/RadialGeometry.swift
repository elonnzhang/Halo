import CoreGraphics
import Foundation
import SwiftUI
import HaloCore

/// Pie-slice shape for a single sector. Drawn into the wheel's outer circle —
/// the donut hole is provided by the centerHub overlay rendered on top.
///
/// Sector `i` is centered on `i * slice` clockwise from 12 o'clock, so its
/// wedge starts half a slice before that. Outer ring is inset inward by the
/// stroke width so neighbouring sectors don't visually overlap.
public struct SectorShape: Shape {
    public let index: Int
    public let sectorCount: Int
    public let gapDegrees: Double

    public init(index: Int, sectorCount: Int, gapDegrees: Double = 1.0) {
        self.index = index
        self.sectorCount = sectorCount
        self.gapDegrees = gapDegrees
    }

    public func path(in rect: CGRect) -> Path {
        guard sectorCount > 0,
              !rect.isNull, !rect.isInfinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite,
              min(rect.size.width, rect.size.height) > 0,
              gapDegrees.isFinite else {
            return Path()
        }

        let center = CGPoint(x: rect.midX, y: rect.midY)
        guard center.x.isFinite, center.y.isFinite else { return Path() }
        let radius = min(rect.width, rect.height) / 2
        if sectorCount == 1 {
            let circleRect = CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )
            return Path(ellipseIn: circleRect)
        }

        let slice = 360.0 / Double(sectorCount)
        let effectiveGap = min(max(0, gapDegrees), slice * 0.4)
        let halfGap = effectiveGap / 2

        // "0 at top, clockwise" → convert to SwiftUI's Angle (0° at 3 o'clock,
        // CCW) by shifting -90°.
        let startDeg = -90 + Double(index) * slice - slice / 2 + halfGap
        let endDeg   = -90 + Double(index) * slice + slice / 2 - halfGap

        let arcStart = Angle(degrees: startDeg)
        let arcEnd   = Angle(degrees: endDeg)

        var path = Path()
        path.move(to: center)
        let startPoint = CGPoint(
            x: center.x + cos(arcStart.radians) * radius,
            y: center.y + sin(arcStart.radians) * radius
        )
        path.addLine(to: startPoint)
        path.addArc(
            center: center,
            radius: radius,
            startAngle: arcStart,
            endAngle: arcEnd,
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

/// Annular pie-slice shape bounded by `[innerRadius, outerRadius]` for
/// concentric multi-ring wheels. Sector `index` is centered on
/// `index * (360 / sectorCount)` clockwise from 12 o'clock.
public struct AnnularSectorShape: Shape {
    public let index: Int
    public let sectorCount: Int
    public let innerRadius: CGFloat
    public let outerRadius: CGFloat
    public let gapDegrees: Double

    public init(
        index: Int,
        sectorCount: Int,
        innerRadius: CGFloat,
        outerRadius: CGFloat,
        gapDegrees: Double = 1.0
    ) {
        self.index = index
        self.sectorCount = sectorCount
        self.innerRadius = innerRadius
        self.outerRadius = outerRadius
        self.gapDegrees = gapDegrees
    }

    public func path(in rect: CGRect) -> Path {
        guard sectorCount > 0,
              !rect.isNull, !rect.isInfinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite,
              min(rect.size.width, rect.size.height) > 0,
              innerRadius.isFinite, outerRadius.isFinite, gapDegrees.isFinite,
              outerRadius > innerRadius else {
            return Path()
        }

        let center = CGPoint(x: rect.midX, y: rect.midY)
        let maxR = min(rect.width, rect.height) / 2
        let rOut = min(outerRadius, maxR)
        let rIn = max(0, innerRadius)
        guard center.x.isFinite, center.y.isFinite,
              rOut.isFinite, rIn.isFinite,
              rOut > 0, rOut > rIn else {
            return Path()
        }

        if sectorCount == 1 {
            var path = Path()
            path.addArc(
                center: center,
                radius: rOut,
                startAngle: .degrees(0),
                endAngle: .degrees(360),
                clockwise: false
            )
            path.closeSubpath()
            if rIn > 0 {
                var hole = Path()
                hole.addArc(
                    center: center,
                    radius: rIn,
                    startAngle: .degrees(360),
                    endAngle: .degrees(0),
                    clockwise: true
                )
                hole.closeSubpath()
                path.addPath(hole)
            }
            return path
        }

        let slice = 360.0 / Double(sectorCount)
        let effectiveGap = min(max(0, gapDegrees), slice * 0.4)
        let halfGap = effectiveGap / 2

        let startDeg = -90 + Double(index) * slice - slice / 2 + halfGap
        let endDeg   = -90 + Double(index) * slice + slice / 2 - halfGap

        let arcStart = Angle(degrees: startDeg)
        let arcEnd   = Angle(degrees: endDeg)

        var path = Path()
        let innerStart = CGPoint(
            x: center.x + cos(arcStart.radians) * rIn,
            y: center.y + sin(arcStart.radians) * rIn
        )
        let outerStart = CGPoint(
            x: center.x + cos(arcStart.radians) * rOut,
            y: center.y + sin(arcStart.radians) * rOut
        )
        path.move(to: innerStart)
        path.addLine(to: outerStart)
        path.addArc(
            center: center,
            radius: rOut,
            startAngle: arcStart,
            endAngle: arcEnd,
            clockwise: false
        )
        path.addArc(
            center: center,
            radius: rIn,
            startAngle: arcEnd,
            endAngle: arcStart,
            clockwise: true
        )
        path.closeSubpath()
        return path
    }
}

/// One concentric ring of sectors on the radial wheel.
/// Single-ring wheels (`slotCount <= 12`) carry 1 ring; larger dynamic wheels
/// (`13...20` -> 2 rings, `21...36` -> 3 rings) stack concentric rings outward
/// from `deadzoneRadius` so every petal keeps generous hover targets and zero
/// icon overlap.
public struct RadialRing: Equatable, Sendable {
    public let ringIndex: Int
    public let startIndex: Int
    public let count: Int
    public let innerRadius: CGFloat
    public let outerRadius: CGFloat
    public let iconRadius: CGFloat
    public let iconSize: CGFloat
    public let gapDegrees: Double

    public init(
        ringIndex: Int,
        startIndex: Int,
        count: Int,
        innerRadius: CGFloat,
        outerRadius: CGFloat,
        iconRadius: CGFloat,
        iconSize: CGFloat,
        gapDegrees: Double
    ) {
        self.ringIndex = ringIndex
        self.startIndex = startIndex
        self.count = count
        self.innerRadius = innerRadius
        self.outerRadius = outerRadius
        self.iconRadius = iconRadius
        self.iconSize = iconSize
        self.gapDegrees = gapDegrees
    }

    public var endIndex: Int { startIndex + count }

    /// Radial thickness (`outerRadius - innerRadius`) of this concentric band.
    public var bandWidth: CGFloat { outerRadius - innerRadius }

    /// Annular surface area allocated to each slot in this ring:
    /// `π * (outerRadius² - innerRadius²) / count`.
    public var areaPerSlot: CGFloat {
        .pi * (outerRadius * outerRadius - innerRadius * innerRadius) / CGFloat(max(count, 1))
    }

    /// Chord distance between adjacent icon centers on this ring.
    public var iconChord: CGFloat {
        guard count > 1 else { return .infinity }
        return 2 * iconRadius * CGFloat(sin(.pi / Double(count)))
    }
}

/// Complete concentric ring layout for a radial wheel. Single-ring layouts
/// (`slotCount <= 12`) preserve the exact legacy disc/panel/icon dimensions;
/// multi-ring layouts (`13...36`) expand into 2 or 3 concentric rings with
/// seamless hit-test boundaries and non-overlapping icons.
public struct RadialRingLayout: Equatable, Sendable {
    public let slotCount: Int
    public let rings: [RadialRing]
    public let deadzoneRadius: CGFloat
    public let visibleOuterRadius: CGFloat
    public let discDiameter: CGFloat
    public let totalDiameter: CGFloat
    public let ringGap: CGFloat

    public init(
        slotCount: Int,
        rings: [RadialRing],
        deadzoneRadius: CGFloat,
        visibleOuterRadius: CGFloat,
        discDiameter: CGFloat,
        totalDiameter: CGFloat,
        ringGap: CGFloat
    ) {
        self.slotCount = slotCount
        self.rings = rings
        self.deadzoneRadius = deadzoneRadius
        self.visibleOuterRadius = visibleOuterRadius
        self.discDiameter = discDiameter
        self.totalDiameter = totalDiameter
        self.ringGap = ringGap
    }

    public var ringCount: Int { rings.count }
    public var isMultiRing: Bool { rings.count > 1 }

    /// Forgiving outer hit-test reach radius matching `reachDiameter / 2`
    /// (`0.75 * discDiameter`).
    public var reachRadius: CGFloat { discDiameter * 0.75 }

    /// Returns the ring containing `slotIndex`, or nil if out of bounds.
    public func ring(forSlot slotIndex: Int) -> RadialRing? {
        rings.first { slotIndex >= $0.startIndex && slotIndex < $0.endIndex }
    }

    /// Returns the slot's 0-based index within its own concentric ring.
    public func localIndex(forSlot slotIndex: Int) -> Int? {
        guard let ring = ring(forSlot: slotIndex) else { return nil }
        return slotIndex - ring.startIndex
    }

    /// Bearing angle in math convention (12 o'clock = π/2, clockwise) for the
    /// given global slot index within its ring.
    public func bearingRadians(forSlot slotIndex: Int) -> Double {
        guard let ring = ring(forSlot: slotIndex) else { return .pi / 2 }
        let local = slotIndex - ring.startIndex
        let slice = 2 * .pi / Double(max(ring.count, 1))
        return .pi / 2 - Double(local) * slice
    }

    /// Icon center in math coordinates (origin at wheel center, y-up).
    public func iconCenter(forSlot slotIndex: Int) -> CGPoint {
        guard let ring = ring(forSlot: slotIndex) else { return .zero }
        let local = slotIndex - ring.startIndex
        return RadialGeometry.center(of: local, sectorCount: ring.count, radius: ring.iconRadius)
    }

    /// Hit-tests `centeredPoint` (origin at wheel center, y-up) across all
    /// concentric rings. Splits adjacent rings at the midpoint of their
    /// concentric gap so there is zero dead hairline between rings; outermost
    /// ring extends out to `outerReachRadius`.
    public func sectorIndex(
        for centeredPoint: CGPoint,
        outerReachRadius: CGFloat
    ) -> Int? {
        guard !rings.isEmpty,
              centeredPoint.x.isFinite, centeredPoint.y.isFinite,
              outerReachRadius.isFinite, outerReachRadius >= 0,
              deadzoneRadius.isFinite else {
            return nil
        }
        let distance = hypot(centeredPoint.x, centeredPoint.y)
        guard distance.isFinite, distance >= deadzoneRadius, distance <= outerReachRadius else { return nil }

        if rings.count == 1, let only = rings.first {
            return RadialGeometry.sectorIndex(
                for: centeredPoint,
                sectorCount: only.count,
                innerRadius: deadzoneRadius,
                outerRadius: outerReachRadius
            )
        }

        var matchedRing = rings[rings.count - 1]
        for i in 0..<(rings.count - 1) {
            let boundary = (rings[i].outerRadius + rings[i + 1].innerRadius) / 2
            if distance < boundary {
                matchedRing = rings[i]
                break
            }
        }

        guard let local = RadialGeometry.sectorIndex(
            for: centeredPoint,
            sectorCount: matchedRing.count,
            innerRadius: 0,
            outerRadius: .infinity
        ) else {
            return nil
        }
        return matchedRing.startIndex + local
    }

    /// Scaled SwiftUI gesture variant (y-down, origin top-left of view) for
    /// hit-testing against this concentric ring layout. Pass `canvasDiameter`
    /// when the wheel is centred inside a larger session envelope canvas so
    /// coordinates stay relative to the wheel's centre.
    public func sectorIndex(
        forGestureLocation location: CGPoint,
        panelScale: CGFloat,
        outerReachRadius: CGFloat,
        canvasDiameter: CGFloat? = nil
    ) -> Int? {
        let side = canvasDiameter ?? totalDiameter
        guard location.x.isFinite, location.y.isFinite,
              panelScale.isFinite,
              side.isFinite, side > 0 else {
            return nil
        }
        let scale = max(panelScale, 0.001)
        let x = location.x / scale
        let y = location.y / scale
        let centered = CGPoint(
            x: x - side / 2,
            y: side / 2 - y
        )
        return sectorIndex(for: centered, outerReachRadius: outerReachRadius)
    }
}

/// A partial arc on the unit circle, used for liquid-glass specular
/// highlights. Angles are degrees in SwiftUI's native convention (0° at
/// 3 o'clock, clockwise). For a 12 o'clock highlight centered on "up" pass
/// `-135° … -45°` (90° wide, symmetric around -90°).
public struct SpecularArc: Shape {
    public let startAngleDegrees: Double
    public let endAngleDegrees: Double

    public init(startAngleDegrees: Double, endAngleDegrees: Double) {
        self.startAngleDegrees = startAngleDegrees
        self.endAngleDegrees = endAngleDegrees
    }

    public func path(in rect: CGRect) -> Path {
        guard !rect.isNull, !rect.isInfinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite,
              min(rect.size.width, rect.size.height) > 0,
              startAngleDegrees.isFinite, endAngleDegrees.isFinite else {
            return Path()
        }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        guard center.x.isFinite, center.y.isFinite else { return Path() }
        var path = Path()
        let radius = min(rect.width, rect.height) / 2
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(startAngleDegrees),
            endAngle: .degrees(endAngleDegrees),
            clockwise: false
        )
        return path
    }
}

/// Pure geometry helpers for the radial wheel. Center-origin, y-up.
public enum RadialGeometry {
    /// Returns the index of the sector that contains `point` (origin at wheel
    /// center, y pointing up). Points inside `innerRadius` or outside
    /// `outerRadius` return nil so the hub and outside area are inert.
    public static func sectorIndex(
        for point: CGPoint,
        sectorCount: Int,
        innerRadius: CGFloat,
        outerRadius: CGFloat
    ) -> Int? {
        guard sectorCount > 0,
              point.x.isFinite, point.y.isFinite,
              innerRadius.isFinite, !outerRadius.isNaN else {
            return nil
        }

        let distance = hypot(point.x, point.y)
        guard distance.isFinite, distance >= innerRadius, distance <= outerRadius else { return nil }

        // atan2 returns (-π, π] with 0 at 3 o'clock CCW. Convert to
        // "0 at 12 o'clock, clockwise" then shift by half a slice so each
        // sector is centered on its cardinal angle.
        let slice = 2 * .pi / Double(sectorCount)
        var theta = .pi / 2 - atan2(Double(point.y), Double(point.x)) + slice / 2
        theta = theta.truncatingRemainder(dividingBy: 2 * .pi)
        if theta < 0 { theta += 2 * .pi }

        return Int(floor(theta / slice)) % sectorCount
    }

    /// Variant for callers that receive a gesture location in **scaled**
    /// view coordinates (post-`scaleEffect(panelScale)`) and need to
    /// hit-test against the **unscaled** geometry. Mirrors the cursor
    /// timer path in `HaloWindow.updateHoverFromCursor`. Returns the
    /// same nil semantics (deadzone / outside rim) as
    /// `sectorIndex(for:sectorCount:innerRadius:outerRadius:)`.
    ///
    /// Bug history: before this helper existed, `RadialView.sectorIndex`
    /// fed `value.location` (scaled) straight into the unscaled math,
    /// so any non-1.0 `panelScale` shifted hit-tests by a factor of
    /// `panelScale`. On a 1.3x panel a click on slot 0 hit-tested to
    /// slot 1, briefly flashing the next slot before commit.
    public static func sectorIndex(
        forGestureLocation location: CGPoint,
        panelScale: CGFloat,
        totalDiameter: CGFloat,
        sectorCount: Int,
        innerRadius: CGFloat,
        outerRadius: CGFloat
    ) -> Int? {
        guard location.x.isFinite, location.y.isFinite,
              panelScale.isFinite,
              totalDiameter.isFinite, totalDiameter > 0 else {
            return nil
        }
        // Belt and braces — `AppPreferences.panelScale` is already
        // clamped to [0.80, 1.50] on write so this clamp is a defensive
        // guard against future callers or test inputs.
        let scale = max(panelScale, 0.001)
        let x = location.x / scale
        let y = location.y / scale
        let centered = CGPoint(
            x: x - totalDiameter / 2,
            y: totalDiameter / 2 - y
        )
        return sectorIndex(
            for: centered,
            sectorCount: sectorCount,
            innerRadius: innerRadius,
            outerRadius: outerRadius
        )
    }

    /// Center point of a sector at a given radius (y-up, center-origin).
    /// Sector 0 is at 12 o'clock; subsequent sectors advance clockwise.
    public static func center(of sectorIndex: Int, sectorCount: Int, radius: CGFloat) -> CGPoint {
        guard radius.isFinite else { return .zero }
        let slice = 2 * .pi / Double(max(sectorCount, 1))
        let angle = .pi / 2 - Double(sectorIndex) * slice
        return CGPoint(x: cos(angle) * Double(radius), y: sin(angle) * Double(radius))
    }

    /// Converts a screen-space cursor location (Cocoa y-up) into unscaled
    /// wheel-center coordinates (y-up) for hit-testing sectors and Action Arc
    /// chips against a scaled panel frame.
    public static func centeredPoint(
        forScreenCursor cursor: CGPoint,
        inPanelFrame panelFrame: CGRect,
        wheelScale: CGFloat
    ) -> CGPoint {
        let scale = wheelScale.isFinite ? max(wheelScale, 0.001) : 0.001
        return CGPoint(
            x: (cursor.x - panelFrame.midX) / scale,
            y: (cursor.y - panelFrame.midY) / scale
        )
    }

    /// Screen-safe ceiling for an unscaled live multi-ring canvas. 760pt keeps
    /// the disc (≤ 560pt) plus the profile tab strip inside a 1280×800
    /// display's ~700pt visible frame; 2-ring wheels at the default 48pt icon
    /// stay below it, so only dense 3-ring wheels or oversized icons shrink.
    public static let maxLiveTotalDiameter: CGFloat = 760
    /// Smallest icon a live multi-ring wheel shrinks to while honouring
    /// `maxLiveTotalDiameter`.
    public static let minLiveIconSize: CGFloat = 28

    /// Partitions `slotCount` slots into balanced concentric ring capacities:
    /// - `1...12` -> `[N]` (1 ring, exact legacy layout)
    /// - `13...20` -> 2 balanced rings with `inner <= outer` (e.g. `13->[6,7]`, `18->[8,10]`, `20->[8,12]`)
    /// - `21...36` -> 3 balanced rings with `inner <= mid <= outer` (e.g. `21->[6,7,8]`, `24->[6,8,10]`, `30->[7,10,13]`, `36->[8,12,16]`)
    public static func ringCounts(for slotCount: Int) -> [Int] {
        WheelRingPartition.ringCounts(for: slotCount)
    }

    /// Computes a pure concentric ring layout for `slotCount` petals.
    ///
    /// - `slotCount <= 12` returns the exact single-ring geometry unchanged
    ///   (`discDiameter == baseDiscDiameter`, `totalDiameter == baseTotalDiameter`,
    ///   `iconRadius == baseIconRadius`, `iconSize == baseIconSize`).
    /// - `13...20` expands into 2 equal-area-per-slot concentric rings.
    /// - `21...36` expands into 3 equal-area-per-slot concentric rings.
    /// - Pass `maxDiscDiameter` when rendering inside a fixed-size container
    ///   (such as Settings' 280pt preview wheel) so multi-ring bands fit cleanly
    ///   inside the container without overflowing.
    public static func ringLayout(
        slotCount: Int,
        baseDiscDiameter: CGFloat,
        baseTotalDiameter: CGFloat,
        deadzoneRadius: CGFloat,
        baseIconSize: CGFloat,
        baseIconRadius: CGFloat,
        visibleOuterFactor: CGFloat = 0.84,
        softEdgeStart: CGFloat = 0.80,
        baseGapDegrees: Double = 1.0,
        maxDiscDiameter: CGFloat? = nil
    ) -> RadialRingLayout {
        // Safe finite ceiling prevents squaring (`r * r`) from overflowing
        // Double to Inf/NaN while leaving all realistic wheel inputs untouched.
        let maxSafeDimension: CGFloat = 100_000
        let baseDiscDiameter: CGFloat = (baseDiscDiameter.isFinite && baseDiscDiameter > 0 && baseDiscDiameter <= maxSafeDimension)
            ? baseDiscDiameter
            : 380.0
        let rawBaseTotalDiameter: CGFloat = (baseTotalDiameter.isFinite && baseTotalDiameter > 0 && baseTotalDiameter <= maxSafeDimension)
            ? baseTotalDiameter
            : max(baseDiscDiameter, 580.0)
        let baseTotalDiameter: CGFloat = max(baseDiscDiameter, rawBaseTotalDiameter)
        let visibleOuterFactor: CGFloat = (visibleOuterFactor.isFinite && visibleOuterFactor > 0 && visibleOuterFactor <= 1.0)
            ? visibleOuterFactor
            : 0.84
        let softEdgeStart: CGFloat = (softEdgeStart.isFinite && softEdgeStart > 0 && softEdgeStart < 1.0)
            ? softEdgeStart
            : 0.80
        let baseIconSize: CGFloat = (baseIconSize.isFinite && baseIconSize > 0 && baseIconSize <= maxSafeDimension)
            ? baseIconSize
            : 48.0
        let baseIconRadius: CGFloat = (baseIconRadius.isFinite && baseIconRadius > 0 && baseIconRadius <= maxSafeDimension)
            ? baseIconRadius
            : baseDiscDiameter * 0.285
        let baseGapDegrees: Double = (baseGapDegrees.isFinite && baseGapDegrees >= 0)
            ? min(baseGapDegrees, 45.0)
            : 1.0
        let baseVisibleOuter = baseDiscDiameter / 2 * visibleOuterFactor
        let deadzoneRadius: CGFloat = (deadzoneRadius.isFinite && deadzoneRadius > 0 && deadzoneRadius < baseVisibleOuter)
            ? deadzoneRadius
            : min(56.0, baseVisibleOuter * 0.5)
        let maxDiscDiameter: CGFloat? = maxDiscDiameter.flatMap {
            ($0.isFinite && $0 > 0 && $0 <= maxSafeDimension) ? $0 : nil
        }

        let counts = ringCounts(for: slotCount)
        let totalSlots = counts.reduce(0, +)

        if counts.count == 1 {
            let count = counts[0]
            let ring = RadialRing(
                ringIndex: 0,
                startIndex: 0,
                count: count,
                innerRadius: deadzoneRadius,
                outerRadius: baseVisibleOuter,
                iconRadius: baseIconRadius,
                iconSize: baseIconSize,
                gapDegrees: count > 1 ? baseGapDegrees : 0
            )
            return RadialRingLayout(
                slotCount: count,
                rings: [ring],
                deadzoneRadius: deadzoneRadius,
                visibleOuterRadius: baseVisibleOuter,
                discDiameter: baseDiscDiameter,
                totalDiameter: baseTotalDiameter,
                ringGap: 0
            )
        }

        let ringGap: CGFloat = 2.0
        let scale = baseDiscDiameter / 380.0
        let isThreeRing = counts.count >= 3
        let ringRadii: [(inner: CGFloat, outer: CGFloat)]
        let discDiameter: CGFloat
        let totalDiameter: CGFloat

        let unifiedIconSize: CGFloat
        if let maxDisc = maxDiscDiameter {
            let outerFactor = isThreeRing ? max(visibleOuterFactor, 0.92) : max(visibleOuterFactor, 0.88)
            let outerCap = maxDisc / 2 * outerFactor
            let gapTotal = ringGap * CGFloat(counts.count - 1)
            let minSafetyBand: CGFloat = 18.0
            let minRequiredOuter = deadzoneRadius + gapTotal + CGFloat(counts.count) * minSafetyBand

            if outerCap <= minRequiredOuter {
                var fallback: [(inner: CGFloat, outer: CGFloat)] = []
                fallback.reserveCapacity(counts.count)
                var cursor = deadzoneRadius
                for _ in counts {
                    let next = cursor + minSafetyBand
                    fallback.append((cursor, next))
                    cursor = next + ringGap
                }
                ringRadii = fallback
            } else {
                func stepRadii(areaConstant c: CGFloat) -> [(inner: CGFloat, outer: CGFloat)] {
                    var result: [(inner: CGFloat, outer: CGFloat)] = []
                    result.reserveCapacity(counts.count)
                    var cursor = deadzoneRadius
                    for count in counts {
                        let outer = sqrt(cursor * cursor + CGFloat(count) * c)
                        result.append((cursor, outer))
                        cursor = outer + ringGap
                    }
                    return result
                }

                var lo: CGFloat = 0
                var hi: CGFloat = max(
                    1.0,
                    (outerCap * outerCap - deadzoneRadius * deadzoneRadius) / CGFloat(max(counts[0], 1))
                )
                for _ in 0..<28 {
                    let mid = (lo + hi) * 0.5
                    let candidate = stepRadii(areaConstant: mid)
                    if (candidate.last?.outer ?? 0) < outerCap {
                        lo = mid
                    } else {
                        hi = mid
                    }
                }
                let solved = stepRadii(areaConstant: (lo + hi) * 0.5)
                if solved.allSatisfy({ $0.outer - $0.inner >= minSafetyBand }) {
                    ringRadii = solved
                } else {
                    let availableRadial = outerCap - deadzoneRadius - gapTotal
                    let surplus = max(0, availableRadial - CGFloat(counts.count) * minSafetyBand)
                    let excesses = solved.map { max(0, ($0.outer - $0.inner) - minSafetyBand) }
                    let totalExcess = excesses.reduce(0, +)
                    var redistributed: [(inner: CGFloat, outer: CGFloat)] = []
                    redistributed.reserveCapacity(counts.count)
                    var cursor = deadzoneRadius
                    for (index, excess) in excesses.enumerated() {
                        let share = totalExcess > 0
                            ? surplus * (excess / totalExcess)
                            : surplus / CGFloat(counts.count)
                        let band = minSafetyBand + share
                        let remainingRings = excesses.count - 1 - index
                        let maxOuterForRing = outerCap - CGFloat(remainingRings) * (minSafetyBand + ringGap)
                        let outer = min(cursor + band, maxOuterForRing)
                        redistributed.append((cursor, outer))
                        cursor = outer + ringGap
                    }
                    ringRadii = redistributed
                }
            }
            discDiameter = maxDisc
            totalDiameter = maxDisc + max(0, baseTotalDiameter - baseDiscDiameter)

            // Fixed-size preview containers (e.g. Settings miniature wheel) must
            // scale icons down to stay inside the capped outer circle.
            let iconScaleFactor: CGFloat = isThreeRing ? 0.84 : 0.96
            let bandIconRatio: CGFloat = isThreeRing ? 0.74 : 0.76
            let radialPadding: CGFloat = 4.0
            let minIconFloor: CGFloat = 14.0
            let perRingSafeIcons: [CGFloat] = zip(counts, ringRadii).map { count, bounds in
                let band = bounds.outer - bounds.inner
                let iconR = (bounds.inner + bounds.outer) / 2
                let chord: CGFloat = count > 1
                    ? 2 * iconR * CGFloat(sin(.pi / Double(count)))
                    : .infinity
                let preferred = min(floor(baseIconSize * iconScaleFactor), floor(band * bandIconRatio))
                let radialMax = max(minIconFloor, floor(band - radialPadding))
                let chordMax: CGFloat = count > 1 ? max(minIconFloor, floor(chord * 0.80)) : .infinity
                return max(minIconFloor, min(preferred, radialMax, chordMax))
            }
            unifiedIconSize = perRingSafeIcons.min() ?? minIconFloor
        } else {
            // Live multi-ring wheels keep every icon at the exact user-configured
            // `baseIconSize` — identical to single-ring wheels — and size the
            // equal-area concentric bands just wide enough to house that icon
            // with clean radial & chord clearance on every ring. When the
            // resulting wheel would outgrow `maxLiveTotalDiameter` (small
            // displays such as 1280×800), icons shrink uniformly in whole
            // points until the wheel fits the screen-safe envelope.
            func equalAreaRadii(innerBand: CGFloat) -> [(inner: CGFloat, outer: CGFloat)] {
                let firstOuter = deadzoneRadius + innerBand
                let areaConstant = (firstOuter * firstOuter - deadzoneRadius * deadzoneRadius) / CGFloat(counts[0])
                var result: [(inner: CGFloat, outer: CGFloat)] = [(deadzoneRadius, firstOuter)]
                result.reserveCapacity(counts.count)
                var previousOuter = firstOuter
                for count in counts.dropFirst() {
                    let inner = previousOuter + ringGap
                    let outer = sqrt(inner * inner + CGFloat(count) * areaConstant)
                    result.append((inner, outer))
                    previousOuter = outer
                }
                return result
            }

            func fitsUniformIcon(_ icon: CGFloat, innerBand: CGFloat) -> Bool {
                guard icon.isFinite, innerBand.isFinite, innerBand > 0 else { return false }
                let requiredBand = icon + 12.0
                let requiredChord = icon * 1.12
                let candidate = equalAreaRadii(innerBand: innerBand)
                for (count, bounds) in zip(counts, candidate) {
                    let band = bounds.outer - bounds.inner
                    guard bounds.inner.isFinite, bounds.outer.isFinite, band.isFinite else { return false }
                    if band < requiredBand { return false }
                    if count > 1 {
                        let iconR = (bounds.inner + bounds.outer) / 2
                        let chord = 2 * iconR * CGFloat(sin(.pi / Double(count)))
                        guard chord.isFinite else { return false }
                        if chord < requiredChord { return false }
                    }
                }
                return true
            }

            let preferredInnerBand: CGFloat = (isThreeRing ? 68.0 : 78.0) * scale
            func uncappedInnerBand(icon: CGFloat) -> CGFloat {
                guard !fitsUniformIcon(icon, innerBand: preferredInnerBand) else { return preferredInnerBand }
                var lo = preferredInnerBand.isFinite ? max(0, preferredInnerBand) : 0
                var hi = max(1.0, lo * 2.0, icon * 3.0)
                guard lo.isFinite, hi.isFinite else { return max(1.0, lo.isFinite ? lo : 1.0) }
                var iterations = 0
                while !fitsUniformIcon(icon, innerBand: hi), hi.isFinite, iterations < 64 {
                    let next = hi * 1.5
                    guard next.isFinite else { break }
                    hi = next
                    iterations += 1
                }
                guard lo.isFinite, hi.isFinite else { return max(1.0, lo.isFinite ? lo : 1.0) }
                for _ in 0..<28 {
                    let mid = (lo + hi) * 0.5
                    if fitsUniformIcon(icon, innerBand: mid) {
                        hi = mid
                    } else {
                        lo = mid
                    }
                }
                return hi
            }
            func tightestInnerBand(icon: CGFloat, upperBound: CGFloat) -> CGFloat {
                var lo = icon + 12.0
                guard !fitsUniformIcon(icon, innerBand: lo) else { return lo }
                var hi = upperBound
                for _ in 0..<28 {
                    let mid = (lo + hi) * 0.5
                    if fitsUniformIcon(icon, innerBand: mid) {
                        hi = mid
                    } else {
                        lo = mid
                    }
                }
                return hi
            }
            func evenDiscDiameter(forVisibleOuter outer: CGFloat) -> CGFloat {
                let raw = ceil((outer / max(softEdgeStart, 0.1)) * 2)
                return raw.truncatingRemainder(dividingBy: 2) == 0 ? raw : raw + 1
            }

            let liveCanvasMargin: CGFloat = 200
            let totalCap = max(maxLiveTotalDiameter, baseTotalDiameter)
            func fitsCap(innerBand: CGFloat) -> Bool {
                guard innerBand.isFinite, innerBand > 0 else { return false }
                let outer = equalAreaRadii(innerBand: innerBand).last?.outer ?? baseVisibleOuter
                guard outer.isFinite else { return false }
                let diameter = evenDiscDiameter(forVisibleOuter: outer)
                return diameter.isFinite && diameter + liveCanvasMargin <= totalCap
            }

            var icon = baseIconSize
            var innerBand = uncappedInnerBand(icon: icon)
            var shrinkSteps = 0
            while !fitsCap(innerBand: innerBand) {
                // Over the screen-safe envelope: narrow the innermost band as
                // far as the icon allows, then shrink icons one point at a time.
                let tightest = tightestInnerBand(icon: icon, upperBound: innerBand)
                if fitsCap(innerBand: tightest) {
                    var lo = tightest
                    var hi = innerBand
                    for _ in 0..<28 {
                        let mid = (lo + hi) * 0.5
                        if fitsCap(innerBand: mid) {
                            lo = mid
                        } else {
                            hi = mid
                        }
                    }
                    innerBand = lo
                    break
                }
                guard icon > minLiveIconSize, shrinkSteps < 520 else {
                    innerBand = tightest
                    break
                }
                let nextIcon = max(minLiveIconSize, ceil(icon) - 1)
                if nextIcon >= icon || icon - minLiveIconSize > 512 {
                    // Large finite icon sizes jump directly to the exact largest
                    // integer icon in `[minLiveIconSize, ceil(icon) - 1]` whose
                    // tightest band fits `totalCap` in O(log N) instead of
                    // stepping down one point at a time.
                    var lo = Int(minLiveIconSize)
                    var hi = max(lo, Int(min(ceil(icon) - 1, maxSafeDimension)))
                    let loBand = tightestInnerBand(
                        icon: CGFloat(lo),
                        upperBound: uncappedInnerBand(icon: CGFloat(lo))
                    )
                    if !fitsCap(innerBand: loBand) {
                        icon = minLiveIconSize
                        innerBand = loBand
                        break
                    }
                    while lo < hi {
                        let mid = lo + (hi - lo + 1) / 2
                        let midIcon = CGFloat(mid)
                        let midBand = tightestInnerBand(
                            icon: midIcon,
                            upperBound: uncappedInnerBand(icon: midIcon)
                        )
                        if fitsCap(innerBand: midBand) {
                            lo = mid
                        } else {
                            hi = mid - 1
                        }
                    }
                    icon = CGFloat(lo)
                    innerBand = uncappedInnerBand(icon: icon)
                    shrinkSteps += 1
                    continue
                }
                icon = nextIcon
                innerBand = uncappedInnerBand(icon: icon)
                shrinkSteps += 1
            }
            let computed = equalAreaRadii(innerBand: innerBand)
            ringRadii = computed

            let visibleOuter = computed.last?.outer ?? baseVisibleOuter
            discDiameter = evenDiscDiameter(forVisibleOuter: visibleOuter)
            totalDiameter = discDiameter + liveCanvasMargin
            unifiedIconSize = icon
        }

        var rings: [RadialRing] = []
        rings.reserveCapacity(counts.count)
        var startIndex = 0
        for (ringIdx, count) in counts.enumerated() {
            let bounds = ringRadii[ringIdx]
            let iconR = (bounds.inner + bounds.outer) / 2
            let gap: Double = count > 1 ? max(0.55, min(baseGapDegrees, 12.0 / Double(count))) : 0

            rings.append(RadialRing(
                ringIndex: ringIdx,
                startIndex: startIndex,
                count: count,
                innerRadius: bounds.inner,
                outerRadius: bounds.outer,
                iconRadius: iconR,
                iconSize: unifiedIconSize,
                gapDegrees: gap
            ))
            startIndex += count
        }

        let visibleOuterRadius = rings.last?.outerRadius ?? baseVisibleOuter
        return RadialRingLayout(
            slotCount: totalSlots,
            rings: rings,
            deadzoneRadius: deadzoneRadius,
            visibleOuterRadius: visibleOuterRadius,
            discDiameter: discDiameter,
            totalDiameter: totalDiameter,
            ringGap: ringGap
        )
    }

    /// Convenience factory computing the live radial wheel's `RadialRingLayout`
    /// from current `HaloUI.Geometry` user preferences. Results are memoized
    /// per input tuple because views and window placement call this many
    /// times per frame and the screen-capped multi-ring solve iterates.
    @MainActor
    public static func liveRingLayout(slotCount: Int) -> RadialRingLayout {
        let key = LiveRingLayoutKey(
            slotCount: slotCount,
            baseDiscDiameter: HaloUI.Geometry.haloDiameter,
            baseTotalDiameter: HaloUI.Geometry.totalDiameter,
            deadzoneRadius: HaloUI.Geometry.deadzoneDiameter / 2,
            baseIconSize: HaloUI.Geometry.iconSize,
            baseIconRadius: HaloUI.Geometry.iconRadius,
            visibleOuterFactor: AppPreferences.visibleOuterFactor,
            softEdgeStart: HaloUI.Geometry.softEdgeStart,
            baseGapDegrees: HaloUI.Geometry.slotGapDegrees
        )
        if let cached = liveRingLayoutCache[key] {
            return cached
        }
        let layout = ringLayout(
            slotCount: key.slotCount,
            baseDiscDiameter: key.baseDiscDiameter,
            baseTotalDiameter: key.baseTotalDiameter,
            deadzoneRadius: key.deadzoneRadius,
            baseIconSize: key.baseIconSize,
            baseIconRadius: key.baseIconRadius,
            visibleOuterFactor: key.visibleOuterFactor,
            softEdgeStart: key.softEdgeStart,
            baseGapDegrees: key.baseGapDegrees
        )
        if liveRingLayoutCache.count >= 128 {
            liveRingLayoutCache.removeAll(keepingCapacity: true)
        }
        liveRingLayoutCache[key] = layout
        return layout
    }

    private struct LiveRingLayoutKey: Hashable {
        let slotCount: Int
        let baseDiscDiameter: CGFloat
        let baseTotalDiameter: CGFloat
        let deadzoneRadius: CGFloat
        let baseIconSize: CGFloat
        let baseIconRadius: CGFloat
        let visibleOuterFactor: CGFloat
        let softEdgeStart: CGFloat
        let baseGapDegrees: Double
    }

    /// Bounded memo of pure `ringLayout` results keyed by every input, so a
    /// preference change simply produces a new key.
    @MainActor private static var liveRingLayoutCache: [LiveRingLayoutKey: RadialRingLayout] = [:]

    /// Computes the vertical inset (top padding when `placeBelow == false`,
    /// bottom padding when `placeBelow == true`) for `ProfileTabBar`, clamping
    /// the strip inside `visibleBounds` so short displays, elevated
    /// `panelScale`, or dense 3-ring canvases never push the pills off-screen.
    public static func profileTabStripVerticalPadding(
        canvasDiameter: CGFloat,
        placeBelow: Bool,
        visibleBounds: CGRect?,
        basePadding: CGFloat = 38,
        edgeMargin: CGFloat = 8,
        stripHeight: CGFloat = 36
    ) -> CGFloat {
        let fallbackPadding: CGFloat = basePadding.isFinite ? max(0, basePadding) : 38
        guard canvasDiameter.isFinite, canvasDiameter > 0,
              basePadding.isFinite, basePadding >= 0,
              edgeMargin.isFinite, edgeMargin >= 0,
              stripHeight.isFinite, stripHeight >= 0,
              let visibleBounds,
              !visibleBounds.isNull,
              !visibleBounds.isInfinite,
              visibleBounds.origin.x.isFinite,
              visibleBounds.origin.y.isFinite,
              visibleBounds.size.width.isFinite,
              visibleBounds.size.height.isFinite,
              visibleBounds.size.width > 0,
              visibleBounds.size.height > 0,
              visibleBounds.minY.isFinite,
              visibleBounds.maxY.isFinite
        else { return fallbackPadding }

        let canvasHalf = canvasDiameter / 2
        let visibleTop = min(canvasDiameter, max(0, visibleBounds.minY + canvasHalf))
        let visibleBottom = min(canvasDiameter, max(visibleTop, visibleBounds.maxY + canvasHalf))
        let maxCanvasPadding = max(0, canvasDiameter - stripHeight)

        if !placeBelow {
            let minTopPadding = visibleTop + edgeMargin
            let maxTopPadding = max(minTopPadding, visibleBottom - stripHeight - edgeMargin)
            let desired = max(basePadding, minTopPadding)
            let clamped = min(desired, min(maxTopPadding, maxCanvasPadding))
            return clamped.isFinite ? max(0, clamped) : fallbackPadding
        } else {
            let visibleBottomInset = max(0, canvasDiameter - visibleBottom)
            let minBottomPadding = visibleBottomInset + edgeMargin
            let maxBottomPadding = max(minBottomPadding, canvasDiameter - visibleTop - stripHeight - edgeMargin)
            let desired = max(basePadding, minBottomPadding)
            let clamped = min(desired, min(maxBottomPadding, maxCanvasPadding))
            return clamped.isFinite ? max(0, clamped) : fallbackPadding
        }
    }

    /// Resolves the outer corridor threshold for `isInProfileStripCorridor`.
    /// When a single-ring wheel sits inside a larger multi-ring session
    /// envelope, `ProfileTabBar` is anchored outside the envelope disc rather
    /// than the smaller wheel's rim. Returning `max(wheel, envelope)` (after
    /// sanitizing non-finite or non-positive inputs to `0`) keeps the 12/6
    /// o'clock hover cushion intact while still releasing hover at the
    /// envelope edge toward the strip.
    public static func profileStripCorridorRadius(
        wheelVisibleOuterRadius: CGFloat,
        envelopeVisibleOuterRadius: CGFloat
    ) -> CGFloat {
        let safeWheel: CGFloat = (wheelVisibleOuterRadius.isFinite && wheelVisibleOuterRadius > 0)
            ? wheelVisibleOuterRadius
            : 0
        let safeEnvelope: CGFloat = (envelopeVisibleOuterRadius.isFinite && envelopeVisibleOuterRadius > 0)
            ? envelopeVisibleOuterRadius
            : 0
        return max(safeWheel, safeEnvelope)
    }

    /// Viewport-aware overload of `profileStripCorridorRadius`: when tight
    /// vertical room (e.g. a 3-ring wheel or elevated `panelScale` on a short
    /// display) clamps `ProfileTabBar` inward past `visibleOuterRadius`,
    /// tightens the corridor down to the strip's inner edge without invading
    /// `deadzoneRadius`. Falls back to the unclamped base radius whenever
    /// `visibleBounds` is nil/degenerate or any required dimension is invalid.
    public static func profileStripCorridorRadius(
        wheelVisibleOuterRadius: CGFloat,
        envelopeVisibleOuterRadius: CGFloat,
        canvasDiameter: CGFloat,
        edgeAnchor: SummonEdgeAnchor,
        visibleBounds: CGRect?,
        deadzoneRadius: CGFloat,
        basePadding: CGFloat = 38,
        edgeMargin: CGFloat = 8,
        stripHeight: CGFloat = 36
    ) -> CGFloat {
        let base = profileStripCorridorRadius(
            wheelVisibleOuterRadius: wheelVisibleOuterRadius,
            envelopeVisibleOuterRadius: envelopeVisibleOuterRadius
        )
        guard let visibleBounds,
              !visibleBounds.isNull,
              !visibleBounds.isInfinite,
              visibleBounds.origin.x.isFinite,
              visibleBounds.origin.y.isFinite,
              visibleBounds.size.width.isFinite,
              visibleBounds.size.height.isFinite,
              visibleBounds.size.width > 0,
              visibleBounds.size.height > 0,
              visibleBounds.minY.isFinite,
              visibleBounds.maxY.isFinite,
              canvasDiameter.isFinite, canvasDiameter > 0,
              basePadding.isFinite, basePadding >= 0,
              edgeMargin.isFinite, edgeMargin >= 0,
              stripHeight.isFinite, stripHeight > 0 else {
            return base
        }
        let placeBelow = (edgeAnchor == .top)
        let padding = profileTabStripVerticalPadding(
            canvasDiameter: canvasDiameter,
            placeBelow: placeBelow,
            visibleBounds: visibleBounds,
            basePadding: basePadding,
            edgeMargin: edgeMargin,
            stripHeight: stripHeight
        )
        let stripInnerRadius = canvasDiameter / 2 - padding - stripHeight
        guard stripInnerRadius.isFinite else { return base }
        let safeDeadzone: CGFloat = (deadzoneRadius.isFinite && deadzoneRadius > 0) ? deadzoneRadius : 0
        let tightened = min(base, max(safeDeadzone, stripInnerRadius))
        return tightened.isFinite ? tightened : base
    }

    /// Resolves the horizontal bounds (`left`, `right`, `maxWidth`) available
    /// to `ProfileTabBar` in wheel-center-relative X coordinates
    /// (`[-canvasHalf + edgeMargin, +canvasHalf - edgeMargin]`), clamped to
    /// `visibleBounds` when finite and non-degenerate.
    public static func profileTabStripHorizontalBounds(
        canvasDiameter: CGFloat,
        visibleBounds: CGRect?,
        edgeMargin: CGFloat = 8
    ) -> (left: CGFloat, right: CGFloat, maxWidth: CGFloat) {
        let canvasHalf: CGFloat = (canvasDiameter.isFinite && canvasDiameter > 0) ? canvasDiameter / 2 : 0
        let safeMargin: CGFloat = edgeMargin.isFinite ? max(0, edgeMargin) : 8
        let fallbackLeft = -canvasHalf + safeMargin
        let fallbackRight = canvasHalf - safeMargin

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
            let left = max(-canvasHalf, visibleBounds.minX) + safeMargin
            let right = min(canvasHalf, visibleBounds.maxX) - safeMargin
            if left.isFinite, right.isFinite, right > left {
                return (left, right, max(0, right - left))
            }
        }

        let left = fallbackLeft.isFinite ? fallbackLeft : 0
        let right = fallbackRight.isFinite ? fallbackRight : 0
        return (left, right, max(0, right - left))
    }

    /// Computes the horizontally clamped center X (in wheel-center-relative
    /// coordinates) for a strip of `contentWidth` inside `[leftBound, rightBound]`.
    public static func clampedHorizontalCenter(
        contentWidth: CGFloat,
        leftBound: CGFloat,
        rightBound: CGFloat
    ) -> CGFloat {
        guard leftBound.isFinite, rightBound.isFinite else { return 0 }
        let safeWidth = contentWidth.isFinite ? max(0, contentWidth) : 0
        let span = rightBound - leftBound
        let mid = span.isFinite ? (leftBound + span / 2) : (leftBound / 2 + rightBound / 2)
        guard span > 0 else { return mid.isFinite ? mid : 0 }
        if !span.isFinite || safeWidth < span {
            let half = safeWidth / 2
            let minCenter = leftBound + half
            let maxCenter = rightBound - half
            if minCenter.isFinite, maxCenter.isFinite, minCenter <= maxCenter {
                let result = min(max(0, minCenter), maxCenter)
                return result.isFinite ? result : 0
            }
        }
        return mid.isFinite ? mid : 0
    }

    /// Pure nonisolated mirror of `ProfileTabBar.maxPillLabelWidth` so geometry
    /// helpers can estimate rendered strip width without main-actor isolation.
    private static func maxProfilePillLabelWidth(
        namedProfileCount: Int,
        hasAll: Bool,
        maxBarWidth: CGFloat?
    ) -> CGFloat {
        let defaultCap: CGFloat = 140
        guard let maxBarWidth, maxBarWidth.isFinite, maxBarWidth > 0, namedProfileCount > 0 else {
            return defaultCap
        }
        let outerPadding: CGFloat = 8
        let allPillWidth: CGFloat = hasAll ? 42 : 0
        let profileCountF = CGFloat(namedProfileCount)
        let totalPills = profileCountF + (hasAll ? 1 : 0)
        let interPillSpacing = max(0, totalPills - 1) * 4
        let namedPillChrome = profileCountF * 24
        let availableForLabels = maxBarWidth - outerPadding - allPillWidth - interPillSpacing - namedPillChrome
        let perLabel = floor(availableForLabels / profileCountF)
        guard perLabel.isFinite else { return defaultCap }
        return max(20, min(defaultCap, perLabel))
    }

    private static func estimatedProfilePillLabelWidth(_ name: String, maxLabelWidth: CGFloat) -> CGFloat {
        var width: CGFloat = 0
        for scalar in name.unicodeScalars {
            if scalar.isASCII {
                width += (scalar.value >= 65 && scalar.value <= 90) ? 10.0 : 8.0
            } else {
                width += 13.5
            }
            if width >= maxLabelWidth {
                return maxLabelWidth
            }
        }
        return min(maxLabelWidth, max(16, ceil(width)))
    }

    /// Estimates the rendered horizontal X span (in wheel-center-relative
    /// coordinates) of `ProfileTabBar` padded by `approachPadding` on each
    /// side, matching `RadialView`'s horizontal clamping against
    /// `visibleBounds`. Returns `nil` when fewer than 2 pills exist or
    /// `canvasDiameter` is non-finite / non-positive.
    public static func profileStripHorizontalBounds(
        pills: [ProfilePill],
        canvasDiameter: CGFloat,
        visibleBounds: CGRect?,
        edgeMargin: CGFloat = 8,
        approachPadding: CGFloat = 12
    ) -> ClosedRange<CGFloat>? {
        guard pills.count > 1,
              canvasDiameter.isFinite, canvasDiameter > 0 else {
            return nil
        }
        let safeMargin: CGFloat = edgeMargin.isFinite ? max(0, edgeMargin) : 8
        let safeApproachPadding: CGFloat = approachPadding.isFinite ? max(0, approachPadding) : 12
        let hBounds = profileTabStripHorizontalBounds(
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds,
            edgeMargin: safeMargin
        )
        let hasAll = pills.contains { $0.id == GridProfile.id }
        let namedCount = pills.count - (hasAll ? 1 : 0)
        let maxLabelWidth = maxProfilePillLabelWidth(
            namedProfileCount: namedCount,
            hasAll: hasAll,
            maxBarWidth: hBounds.maxWidth > 0 ? hBounds.maxWidth : nil
        )
        let outerPadding: CGFloat = 8
        let allPillWidth: CGFloat = 42
        let namedPillChrome: CGFloat = 24
        let interPillSpacing: CGFloat = 4
        var pillsWidth: CGFloat = 0
        for pill in pills {
            if pill.id == GridProfile.id {
                pillsWidth += allPillWidth
            } else {
                pillsWidth += estimatedProfilePillLabelWidth(pill.name, maxLabelWidth: maxLabelWidth) + namedPillChrome
            }
        }
        let totalSpacing = CGFloat(max(0, pills.count - 1)) * interPillSpacing
        let estimatedWidth = outerPadding + pillsWidth + totalSpacing
        let clampedWidth = min(hBounds.maxWidth, max(0, estimatedWidth))
        let centerX = clampedHorizontalCenter(
            contentWidth: clampedWidth,
            leftBound: hBounds.left,
            rightBound: hBounds.right
        )
        let halfWidth = clampedWidth * 0.5 + safeApproachPadding
        let lower = centerX - halfWidth
        let upper = centerX + halfWidth
        guard lower.isFinite, upper.isFinite, lower <= upper else {
            return nil
        }
        return lower...upper
    }

    /// Distance from the wheel center to the start of the profile-strip Y band
    /// (the strip's inner edge minus `approachMargin`), accounting for any
    /// vertical clamping inside `visibleBounds`.
    public static func profileStripBandInnerRadius(
        canvasDiameter: CGFloat,
        edgeAnchor: SummonEdgeAnchor,
        visibleBounds: CGRect?,
        basePadding: CGFloat = 38,
        edgeMargin: CGFloat = 8,
        stripHeight: CGFloat = 36,
        approachMargin: CGFloat = 12
    ) -> CGFloat {
        guard canvasDiameter.isFinite, canvasDiameter > 0 else { return 0 }
        let safeStripHeight: CGFloat = (stripHeight.isFinite && stripHeight >= 0) ? stripHeight : 36
        let safeApproachMargin: CGFloat = (approachMargin.isFinite && approachMargin >= 0) ? approachMargin : 12
        let stripPadding = profileTabStripVerticalPadding(
            canvasDiameter: canvasDiameter,
            placeBelow: edgeAnchor == .top,
            visibleBounds: visibleBounds,
            basePadding: basePadding,
            edgeMargin: edgeMargin,
            stripHeight: safeStripHeight
        )
        let stripInnerY = canvasDiameter / 2 - stripPadding - safeStripHeight
        guard stripInnerY.isFinite else { return 0 }
        return max(0, stripInnerY - safeApproachMargin)
    }

    /// Returns true when `point` (wheel-center y-up coordinates) sits past the
    /// corridor threshold on the side occupied by the profile tab strip and
    /// within its horizontal extent.
    ///
    /// Uses two-zone horizontal clipping when `stripHorizontalRange` is
    /// provided:
    /// - Inside the strip Y band (`depth >= stripBandInnerRadius`), protects
    ///   the full `stripHorizontalRange` (including outer pills on wide
    ///   multi-profile bars and horizontally clamped strips).
    /// - In the approach corridor between `visibleOuterRadius` and
    ///   `stripBandInnerRadius`, clips horizontally to a narrow centered
    ///   corridor so diagonal flicks past the visible disc rim stay live.
    ///
    /// Always returns `false` when fewer than 2 profiles exist or when an
    /// Action Arc is open (`hasActiveArc == true`), because `ProfileTabBar`
    /// hides and disables hit-testing while the arc is active.
    public static func isInProfileStripCorridor(
        centeredPoint point: CGPoint,
        edgeAnchor: SummonEdgeAnchor,
        visibleOuterRadius: CGFloat,
        profileCount: Int,
        hasActiveArc: Bool = false,
        stripHorizontalRange: ClosedRange<CGFloat>? = nil,
        stripBandInnerRadius: CGFloat? = nil
    ) -> Bool {
        guard !hasActiveArc,
              profileCount > 1,
              point.x.isFinite, point.y.isFinite,
              visibleOuterRadius.isFinite,
              visibleOuterRadius >= 0 else {
            return false
        }
        let depth = (edgeAnchor == .top) ? -point.y : point.y
        guard depth >= visibleOuterRadius else {
            return false
        }
        let defaultHalfWidth = max(visibleOuterRadius * 0.45, 72)
        if let range = stripHorizontalRange {
            guard range.lowerBound.isFinite, range.upperBound.isFinite else {
                return false
            }
            if let bandInner = stripBandInnerRadius,
               bandInner.isFinite,
               depth >= bandInner {
                return range.contains(point.x)
            }
            let stripCenterX = range.lowerBound * 0.5 + range.upperBound * 0.5
            let stripHalfWidth = range.upperBound * 0.5 - range.lowerBound * 0.5
            guard stripCenterX.isFinite, stripHalfWidth.isFinite, stripHalfWidth >= 0 else {
                return false
            }
            let approachHalfWidth = min(stripHalfWidth, defaultHalfWidth)
            let dx = abs(point.x - stripCenterX)
            return dx.isFinite && dx <= approachHalfWidth
        }
        return abs(point.x) <= defaultHalfWidth
    }
}

/// Clamped panel frame and matching screen-edge anchor resolved by
/// `RadialPanelFrame.placement(...)`.
public struct RadialPanelPlacement: Equatable, Sendable {
    public let frame: CGRect
    public let edgeAnchor: SummonEdgeAnchor

    public var center: CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }

    public init(frame: CGRect, edgeAnchor: SummonEdgeAnchor) {
        self.frame = frame
        self.edgeAnchor = edgeAnchor
    }
}

/// Pure geometry for clamping the wheel to the screen when summoned at the
/// cursor.
///
/// The panel hosting the wheel is larger than the visible disc — it carries
/// `(panelSize - discSize) / 2` of transparent breathing room on every side
/// for the halo glow, label chip, profile-tab strip, and Action Arc chips.
/// That padding can safely sit off-screen; only the visible disc has to stay
/// inside `visibleFrame`. Clamping by `discSize` (instead of `panelSize`)
/// keeps the wheel centre much closer to the cursor when the user summons
/// near a screen edge — minimising the warp distance that `HaloWindow.summon`
/// applies to the system cursor.
///
/// Degenerate fallback: if `visibleFrame` can't fit the disc along an axis,
/// that axis is centred independently on the visible frame while any fitting
/// axis continues clamping normally around the cursor.
public enum RadialPanelFrame {
    /// Tolerance in points when classifying a panel frame as flush against the
    /// top or bottom visible edge. Rasterized panel frames can land a
    /// half-pixel off the edge after clamping, so hard equality would
    /// mis-classify those as centred.
    public static let edgeAnchorTolerance: CGFloat = 4

    public static func frame(
        forCursor cursor: CGPoint,
        in visibleFrame: CGRect,
        panelSize: CGFloat,
        discSize: CGFloat
    ) -> CGRect {
        let safePanelSize = panelSize.isFinite ? max(0, panelSize) : 0
        let safeDiscSize = discSize.isFinite ? max(0, discSize) : 0
        let size = CGSize(width: safePanelSize, height: safePanelSize)
        guard !visibleFrame.isNull, !visibleFrame.isInfinite,
              visibleFrame.origin.x.isFinite, visibleFrame.origin.y.isFinite,
              visibleFrame.size.width.isFinite, visibleFrame.size.height.isFinite,
              visibleFrame.maxX.isFinite, visibleFrame.maxY.isFinite else {
            return CGRect(origin: .zero, size: size)
        }
        let safeCursor = (cursor.x.isFinite && cursor.y.isFinite)
            ? cursor
            : CGPoint(x: visibleFrame.midX, y: visibleFrame.midY)
        // `overhang` is how far the panel can poke past each visible edge
        // while keeping the disc fully on-screen.
        let overhang = (safePanelSize - safeDiscSize) / 2
        let desiredX = safeCursor.x - safePanelSize / 2
        let desiredY = safeCursor.y - safePanelSize / 2

        let clampedX: CGFloat
        if visibleFrame.width < safeDiscSize {
            clampedX = visibleFrame.midX - safePanelSize / 2
        } else {
            let minX = visibleFrame.minX - overhang
            let maxX = visibleFrame.maxX - safePanelSize + overhang
            if minX.isFinite && maxX.isFinite && minX <= maxX {
                clampedX = min(maxX, max(minX, desiredX))
            } else {
                clampedX = visibleFrame.midX - safePanelSize / 2
            }
        }

        let clampedY: CGFloat
        if visibleFrame.height < safeDiscSize {
            clampedY = visibleFrame.midY - safePanelSize / 2
        } else {
            let minY = visibleFrame.minY - overhang
            let maxY = visibleFrame.maxY - safePanelSize + overhang
            if minY.isFinite && maxY.isFinite && minY <= maxY {
                clampedY = min(maxY, max(minY, desiredY))
            } else {
                clampedY = visibleFrame.midY - safePanelSize / 2
            }
        }

        return CGRect(origin: CGPoint(x: clampedX, y: clampedY), size: size)
    }

    /// Which vertical edge of `visibleFrame` `frame` sits against (Cocoa y-up:
    /// `visibleFrame.maxY` is top, `minY` is bottom). Drives profile-strip
    /// placement and strip-corridor hit-testing.
    public static func edgeAnchor(
        for frame: CGRect,
        in visibleFrame: CGRect,
        tolerance: CGFloat = edgeAnchorTolerance
    ) -> SummonEdgeAnchor {
        guard isValidFiniteRect(visibleFrame),
              !frame.isNull,
              !frame.isInfinite,
              frame.origin.x.isFinite,
              frame.origin.y.isFinite,
              frame.size.width.isFinite,
              frame.size.height.isFinite,
              frame.minY.isFinite,
              frame.maxY.isFinite else {
            return .none
        }
        let safeTolerance = tolerance.isFinite ? max(0, tolerance) : edgeAnchorTolerance
        let flushTop = frame.maxY >= visibleFrame.maxY - safeTolerance
        let flushBottom = frame.minY <= visibleFrame.minY + safeTolerance
        if flushTop && flushBottom {
            // A panel taller than the visible frame touches both edges. Put the
            // profile strip on the side that pokes less past the screen.
            let topOverhang = frame.maxY - visibleFrame.maxY
            let bottomOverhang = visibleFrame.minY - frame.minY
            return topOverhang <= bottomOverhang ? .bottom : .top
        } else if flushTop {
            return .top
        } else if flushBottom {
            return .bottom
        } else {
            return .none
        }
    }

    /// Computes both the clamped panel frame and the matching edge anchor from
    /// a single anchor point in Cocoa screen coordinates (y-up). Shared by
    /// summon, live theme/scale updates, and returning from the ALL grid.
    public static func placement(
        forAnchor anchorPoint: CGPoint,
        in visibleFrame: CGRect,
        panelSize: CGFloat,
        discSize: CGFloat,
        edgeTolerance: CGFloat = edgeAnchorTolerance
    ) -> RadialPanelPlacement {
        let rect = frame(
            forCursor: anchorPoint,
            in: visibleFrame,
            panelSize: panelSize,
            discSize: discSize
        )
        let anchor = edgeAnchor(for: rect, in: visibleFrame, tolerance: edgeTolerance)
        return RadialPanelPlacement(frame: rect, edgeAnchor: anchor)
    }

    /// Applies the session-locked profile-strip vertical clearance shift while
    /// re-clamping `origin.y` so the visible wheel disc (`discSize`) is never
    /// pushed past `visibleFrame.minY` or `visibleFrame.maxY`. When the
    /// viewport is shorter than `discSize` or any input is invalid, returns
    /// `frame` unchanged (preserving `placement(...)`'s vertical centering).
    public static func clampedForLockedEdgeAnchor(
        frame: CGRect,
        edgeAnchor: SummonEdgeAnchor,
        in visibleFrame: CGRect,
        panelSize: CGFloat,
        discSize: CGFloat,
        stripClearance: CGFloat
    ) -> CGRect {
        guard isValidFiniteRect(frame),
              isValidFiniteRect(visibleFrame),
              panelSize.isFinite, panelSize > 0,
              discSize.isFinite, discSize >= 0,
              stripClearance.isFinite, stripClearance >= 0 else {
            return frame
        }
        if visibleFrame.height < discSize {
            return frame
        }
        let overhang = max(0, (panelSize - discSize) / 2)
        let minOriginY = visibleFrame.minY - overhang
        let maxOriginY = visibleFrame.maxY - panelSize + overhang
        guard overhang.isFinite,
              minOriginY.isFinite,
              maxOriginY.isFinite,
              minOriginY <= maxOriginY else {
            return frame
        }

        var adjusted = frame
        if edgeAnchor != .top {
            let topLimit = visibleFrame.maxY + stripClearance
            if topLimit.isFinite, adjusted.maxY > topLimit {
                let delta = adjusted.maxY - topLimit
                if delta.isFinite {
                    adjusted.origin.y -= delta
                }
            }
        } else {
            let bottomLimit = visibleFrame.minY - stripClearance
            if bottomLimit.isFinite, adjusted.minY < bottomLimit {
                let delta = bottomLimit - adjusted.minY
                if delta.isFinite {
                    adjusted.origin.y += delta
                }
            }
        }

        let clampedY = min(max(adjusted.origin.y, minOriginY), maxOriginY)
        guard clampedY.isFinite else { return frame }
        adjusted.origin.y = clampedY
        return adjusted
    }

    private static func isValidFiniteRect(_ rect: CGRect) -> Bool {
        !rect.isNull
            && !rect.isInfinite
            && !rect.isEmpty
            && rect.origin.x.isFinite
            && rect.origin.y.isFinite
            && rect.size.width.isFinite
            && rect.size.height.isFinite
            && rect.size.width > 0
            && rect.size.height > 0
            && rect.minX.isFinite
            && rect.minY.isFinite
            && rect.maxX.isFinite
            && rect.maxY.isFinite
    }

    /// Inclusive point-in-rect check (`[minX, maxX] × [minY, maxY]`) that
    /// rejects non-finite points and null/infinite/empty/overflow rects.
    /// Unlike `CGRect.contains(_:)` (which is half-open on `maxX` and `maxY`),
    /// this catches cursor coordinates resting on a screen's top or right edge.
    public static func containsInclusive(_ rect: CGRect, point: CGPoint) -> Bool {
        guard point.x.isFinite, point.y.isFinite, isValidFiniteRect(rect) else {
            return false
        }
        return point.x >= rect.minX
            && point.x <= rect.maxX
            && point.y >= rect.minY
            && point.y <= rect.maxY
    }

    /// Resolves the screen frame index that best owns `point`:
    /// 1. Half-open `rect.contains(point)` (preserves exact ownership on shared
    ///    borders between adjacent displays).
    /// 2. Inclusive `containsInclusive(rect, point: point)` (catches top `maxY`
    ///    and right `maxX` outer edges).
    /// 3. Nearest valid finite rect by overflow-free clamped Euclidean distance
    ///    (ties break deterministically to the lower index).
    public static func screenIndex(containing point: CGPoint, in screenFrames: [CGRect]) -> Int? {
        guard point.x.isFinite, point.y.isFinite, !screenFrames.isEmpty else {
            return nil
        }
        for (index, rect) in screenFrames.enumerated() where isValidFiniteRect(rect) {
            if rect.contains(point) {
                return index
            }
        }
        for (index, rect) in screenFrames.enumerated() where containsInclusive(rect, point: point) {
            return index
        }
        var bestIndex: Int?
        var bestDistance: CGFloat = .infinity
        for (index, rect) in screenFrames.enumerated() where isValidFiniteRect(rect) {
            let clampedX = min(max(point.x, rect.minX), rect.maxX)
            let clampedY = min(max(point.y, rect.minY), rect.maxY)
            // Scale by 0.25 (exact binary power) before subtracting so even
            // extreme finite coordinates (e.g. 1e200 or ±greatestFiniteMagnitude)
            // never overflow intermediate differences or hypot.
            let distance = hypot(
                point.x * 0.25 - clampedX * 0.25,
                point.y * 0.25 - clampedY * 0.25
            )
            guard distance.isFinite else { continue }
            if bestIndex == nil || distance < bestDistance {
                bestIndex = index
                bestDistance = distance
            }
        }
        return bestIndex
    }
}
