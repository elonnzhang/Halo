import CoreGraphics
import Foundation
import HaloCore

/// Pure layout math for the onboarding illustrations: the ring the intro
/// icons assemble into, the scattered points they fly in from, the mini
/// honeycomb in the ALL demo, and the finish-step particle burst. All
/// offsets are relative to the illustration's centre (y grows downward,
/// matching SwiftUI `.offset`).
public enum OnboardingGeometry {
    /// `count` points evenly spaced on a circle, slot 0 at 12 o'clock and
    /// increasing clockwise, the same convention as the live wheel.
    public static func ringOffsets(count: Int, radius: CGFloat) -> [CGPoint] {
        guard count > 0 else { return [] }
        return (0..<count).map { i in
            let angle = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(count)
            return CGPoint(x: radius * cos(angle), y: radius * sin(angle))
        }
    }

    /// Start points for the fly-in: each icon begins further out along a
    /// direction rotated away from its ring slot, so the assembly reads as
    /// a swirl that settles rather than a straight zoom. Deterministic.
    public static func scatterOffsets(count: Int, radius: CGFloat, spread: CGFloat = 2.6) -> [CGPoint] {
        guard count > 0 else { return [] }
        return (0..<count).map { i in
            let base = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(count)
            // Alternate the swirl direction and distance so neighbours
            // don't travel in lockstep.
            let twist = (i.isMultiple(of: 2) ? 1.0 : -1.0) * Double.pi * 0.38
            let distance = Double(radius * spread) * (i.isMultiple(of: 3) ? 1.18 : 1.0)
            let angle = base + twist
            return CGPoint(x: distance * cos(angle), y: distance * sin(angle))
        }
    }

    /// Centre-out hexagonal cells (pointy-top axial layout) for the mini
    /// ALL honeycomb: ring 0 is one cell, ring k adds 6k cells. Returns
    /// exactly `count` offsets ordered ring by ring.
    public static func honeycombOffsets(count: Int, spacing: CGFloat) -> [CGPoint] {
        guard count > 0 else { return [] }
        var result: [CGPoint] = [.zero]
        // Axial neighbour directions, walked in order around a ring.
        let directions: [(Int, Int)] = [(1, 0), (1, -1), (0, -1), (-1, 0), (-1, 1), (0, 1)]
        var ring = 1
        while result.count < count {
            // Start each ring `ring` steps along direction 4 (-1, +1),
            // then walk its six sides.
            var q = -ring
            var r = ring
            for side in 0..<6 {
                for _ in 0..<ring {
                    guard result.count < count else { break }
                    result.append(axialToOffset(q: q, r: r, spacing: spacing))
                    q += directions[side].0
                    r += directions[side].1
                }
            }
            ring += 1
        }
        return result
    }

    /// Ring index of the honeycomb cell at `index` (0 for the centre).
    /// Used to stagger the bloom centre-out.
    public static func honeycombRing(of index: Int) -> Int {
        guard index > 0 else { return 0 }
        var ring = 0
        var total = 1
        while total <= index {
            ring += 1
            total += 6 * ring
        }
        return ring
    }

    /// Particle end points for the finish burst: `count` directions around
    /// the circle, each with a deterministic distance in
    /// `[minRadius, maxRadius]` so the burst looks organic but renders the
    /// same every time (and stays testable).
    public static func burstOffsets(count: Int, minRadius: CGFloat, maxRadius: CGFloat) -> [CGPoint] {
        guard count > 0 else { return [] }
        let lo = min(minRadius, maxRadius)
        let hi = max(minRadius, maxRadius)
        return (0..<count).map { i in
            // Golden-angle spin decorrelates neighbouring particles.
            let angle = Double(i) * 2.399963229728653
            let t = fract(Double(i) * 0.618033988749895)
            let distance = Double(lo) + Double(hi - lo) * t
            return CGPoint(x: distance * cos(angle), y: distance * sin(angle))
        }
    }

    /// `fitDiameter` for a practice `RadialView` embedded in an onboarding
    /// step. The view lays itself out as a square of up to this diameter,
    /// so it must fit the container's shorter side (minus `inset` on each
    /// edge) or it spills over the header and status rows around it.
    public static func fittedWheelDiameter(containerSize: CGSize, inset: CGFloat = 4) -> CGFloat {
        let side = min(containerSize.width, containerSize.height) - 2 * max(0, inset)
        guard side.isFinite else { return 0 }
        return max(0, side)
    }

    /// Slot count safe to assign to `HaloState.slotCount`, whose setter
    /// traps outside `1...maxSlots`. An empty snapshot (no apps yet, or no
    /// app delegate) reports 0 slots; the wheel still needs one.
    public static func safeSlotCount(_ count: Int, maxSlots: Int = WheelSlotResolver.maxDynamicSlotCount) -> Int {
        min(max(1, count), max(1, maxSlots))
    }

    private static func axialToOffset(q: Int, r: Int, spacing: CGFloat) -> CGPoint {
        let x = Double(spacing) * (Double(q) + Double(r) / 2)
        let y = Double(spacing) * (3.0.squareRoot() / 2) * Double(r)
        return CGPoint(x: x, y: y)
    }

    private static func fract(_ value: Double) -> Double {
        value - value.rounded(.down)
    }
}
