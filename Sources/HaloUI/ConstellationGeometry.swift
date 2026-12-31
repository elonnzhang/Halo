import CoreGraphics
import Foundation
import HaloCore

// MARK: - App Constellation geometry

/// One app plotted on the 7-day App Constellation.
///
/// Runner-ups hold no wheel slot, so they carry `isSlotted == false`,
/// `slotIndex == nil`, and `source == .empty`; `isSlotted` is the authority
/// for which orbit a node belongs to.
public struct ConstellationNodeInput: Equatable, Sendable {
    public let id: String
    public let label: String
    public let activations7d: Int
    /// Activations normalized against the busiest tracked app (`0...1`).
    public let normalizedScore: Double
    /// Share of all 7-day activations (`0...1`).
    public let activationShare: Double
    public let source: SlotSource
    public let isSlotted: Bool
    public let slotIndex: Int?
    public let color: IdentityColor

    public init(
        id: String,
        label: String,
        activations7d: Int,
        normalizedScore: Double,
        activationShare: Double,
        source: SlotSource,
        isSlotted: Bool,
        slotIndex: Int?,
        color: IdentityColor
    ) {
        self.id = id
        self.label = label
        self.activations7d = activations7d
        self.normalizedScore = normalizedScore
        self.activationShare = activationShare
        self.source = source
        self.isSlotted = isSlotted
        self.slotIndex = slotIndex
        self.color = color
    }
}

/// A placed constellation node: `center` is in the canvas' top-left-origin
/// coordinate space; `orbit` is `0` (inner, wheel slots) or `1` (outer, runner-ups).
public struct ConstellationNodeLayout: Identifiable, Equatable, Sendable {
    public let input: ConstellationNodeInput
    public let center: CGPoint
    public let radius: CGFloat
    public let orbit: Int

    public var id: String { input.id }

    public init(input: ConstellationNodeInput, center: CGPoint, radius: CGFloat, orbit: Int) {
        self.input = input
        self.center = center
        self.radius = radius
        self.orbit = orbit
    }
}

/// Pure, deterministic layout and hit-testing for `AppConstellationView`.
///
/// Both orbits are concentric ellipses that use the card's wide aspect.
/// Nodes are spaced at equal arc length (not equal angle) so a flat ellipse
/// doesn't bunch nodes at its left and right ends. The inner orbit starts at
/// 12 o'clock and runs clockwise in slot order, matching the wheel; the outer
/// orbit is offset by half a step so the two rings interleave.
public enum ConstellationGeometry {
    public static let maxNodes = 24
    public static let minNodeRadius: CGFloat = 10
    public static let maxNodeRadius: CGFloat = 20
    /// Clear space kept between any node's edge and the canvas edge.
    public static let edgeInset: CGFloat = 2
    /// Widest outer-orbit aspect ratio (semi-major / semi-minor).
    static let maxOrbitAspect: CGFloat = 3.4
    /// Inner orbit semi-axes as a fraction of the outer orbit's. The minor
    /// axis shrinks more so the rings keep a node's width apart at 12 and
    /// 6 o'clock, where a flat ellipse brings them closest.
    static let innerOrbitScale = CGSize(width: 0.55, height: 0.42)
    /// Minimum clear gap wanted between two neighbouring node edges.
    static let neighborGap: CGFloat = 2
    /// Positive floor for uniform orbit radius scaling on degenerate tiny canvases.
    private static let minOrbitRadiusScale: CGFloat = 0.1
    private static let arcSamples = 360

    // MARK: Radius

    /// Area-proportional radius in `minNodeRadius...maxNodeRadius`, strictly
    /// increasing in `score`. Non-finite scores count as 0; scores clamp to `0...1`.
    public static func nodeRadius(for score: Double) -> CGFloat {
        let s = CGFloat(score.isFinite ? max(0, min(1, score)) : 0)
        let lo = minNodeRadius * minNodeRadius
        let hi = maxNodeRadius * maxNodeRadius
        return (lo + (hi - lo) * s).squareRoot()
    }

    // MARK: Orbits

    /// Semi-axes of the inner and outer orbit ellipses for a canvas, both
    /// centred on the canvas midpoint. Zero when the canvas is too small.
    public static func orbitAxes(in size: CGSize) -> (inner: CGSize, outer: CGSize) {
        guard isUsable(size) else { return (.zero, .zero) }
        let reach = maxNodeRadius + edgeInset
        let maxHalfWidth = max(0, size.width / 2 - reach)
        let outerB = max(0, size.height / 2 - reach)
        let aspectLimitedA: CGFloat
        if outerB > CGFloat.greatestFiniteMagnitude / maxOrbitAspect {
            aspectLimitedA = maxHalfWidth
        } else {
            aspectLimitedA = max(outerB, outerB * maxOrbitAspect)
        }
        let outerA = max(0, min(maxHalfWidth, aspectLimitedA))
        let outer = CGSize(width: outerA, height: outerB)
        let inner = CGSize(width: outerA * innerOrbitScale.width, height: outerB * innerOrbitScale.height)
        return (inner, outer)
    }

    // MARK: Layout

    /// Canonical list of up to `maxNodes` nodes that will be plotted on the
    /// constellation: every meaningful slotted app (by slot index) followed by
    /// runner-ups (by 7-day activations). Nodes with an empty `id`, or neither
    /// a slot nor any activation, are skipped; duplicate ids keep their first
    /// slotted occurrence.
    public static func plottedNodes(from nodes: [ConstellationNodeInput]) -> [ConstellationNodeInput] {
        var seen: Set<String> = []
        var slotted: [ConstellationNodeInput] = []
        var runnerUps: [ConstellationNodeInput] = []
        let meaningful = nodes.filter { !$0.id.isEmpty && ($0.isSlotted || $0.activations7d > 0) }
        for node in meaningful where node.isSlotted && seen.insert(node.id).inserted {
            slotted.append(node)
        }
        for node in meaningful where !node.isSlotted && seen.insert(node.id).inserted {
            runnerUps.append(node)
        }

        slotted.sort { lhs, rhs in
            let l = lhs.slotIndex ?? Int.max
            let r = rhs.slotIndex ?? Int.max
            if l != r { return l < r }
            return lhs.id < rhs.id
        }
        runnerUps.sort { lhs, rhs in
            if lhs.activations7d != rhs.activations7d { return lhs.activations7d > rhs.activations7d }
            let ls = sanitized(lhs.normalizedScore)
            let rs = sanitized(rhs.normalizedScore)
            if ls != rs { return ls > rs }
            return lhs.id < rhs.id
        }

        let innerNodes = Array(slotted.prefix(maxNodes))
        let outerNodes = Array(runnerUps.prefix(maxNodes - innerNodes.count))
        return innerNodes + outerNodes
    }

    /// Places up to `maxNodes` nodes: every slotted app (by slot index) on the
    /// inner orbit, then runner-ups (by 7-day activations) on the outer orbit.
    /// Nodes with an empty `id`, or neither a slot nor any activation, are
    /// skipped; duplicate ids keep their first slotted occurrence.
    public static func layout(nodes: [ConstellationNodeInput], in size: CGSize) -> [ConstellationNodeLayout] {
        guard isUsable(size) else { return [] }

        let plotted = plottedNodes(from: nodes)
        let innerNodes = plotted.filter(\.isSlotted)
        let outerNodes = plotted.filter { !$0.isSlotted }

        let axes = orbitAxes(in: size)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)

        var inner = place(innerNodes, orbit: 0, axes: axes.inner, center: center, phase: 0, size: size)
        inner = fitOrbitRadii(inner, in: size)
        var outer = place(outerNodes, orbit: 1, axes: axes.outer, center: center, phase: 0.5, size: size)
        outer = relaxOuter(outer, avoiding: inner, axes: axes.outer, center: center, size: size)
        outer = fitOrbitRadii(outer, avoiding: inner, in: size)
        return inner + outer
    }

    // MARK: Hit testing

    /// The node whose centre is closest to `point`, provided `point` lies
    /// within `radius + padding` of it. Ties go to the earlier node.
    public static func hitTest(
        point: CGPoint,
        nodes: [ConstellationNodeLayout],
        padding: CGFloat = 6
    ) -> ConstellationNodeLayout? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let safePadding: CGFloat = padding.isFinite ? max(0, padding) : 0
        var best: ConstellationNodeLayout?
        var bestDistance = CGFloat.infinity
        for node in nodes {
            guard node.center.x.isFinite,
                  node.center.y.isFinite,
                  node.radius.isFinite,
                  node.radius >= 0 else { continue }
            let d = hypot(point.x - node.center.x, point.y - node.center.y)
            guard d.isFinite else { continue }
            if d <= node.radius + safePadding, d < bestDistance {
                best = node
                bestDistance = d
            }
        }
        return best
    }

    // MARK: Private helpers

    private static func isUsable(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    private static func sanitized(_ score: Double) -> Double {
        score.isFinite ? max(0, min(1, score)) : 0
    }

    /// Spaces `nodes` at equal arc length around the ellipse, starting at
    /// 12 o'clock (plus `phase` steps) and running clockwise.
    private static func place(
        _ nodes: [ConstellationNodeInput],
        orbit: Int,
        axes: CGSize,
        center: CGPoint,
        phase: CGFloat,
        size: CGSize
    ) -> [ConstellationNodeLayout] {
        guard !nodes.isEmpty else { return [] }
        let table = ArcTable(axes: axes, samples: arcSamples)
        let count = CGFloat(nodes.count)
        return nodes.enumerated().map { index, node in
            let fraction = (CGFloat(index) + phase) / count
            let radius = nodeRadius(for: node.normalizedScore)
            let point = table.point(atFraction: fraction, center: center, axes: axes)
            return ConstellationNodeLayout(
                input: node,
                center: clamp(point, radius: radius, in: size),
                radius: radius,
                orbit: orbit
            )
        }
    }

    /// Lightweight anti-overlap: an outer node that crowds an inner node or
    /// its own neighbours slides a little along its orbit (a fixed,
    /// deterministic set of offsets) to the first position that is clear, or
    /// to the candidate maximizing minimum clearance if no offset clears all
    /// neighbours completely.
    private static func relaxOuter(
        _ outer: [ConstellationNodeLayout],
        avoiding inner: [ConstellationNodeLayout],
        axes: CGSize,
        center: CGPoint,
        size: CGSize
    ) -> [ConstellationNodeLayout] {
        guard !outer.isEmpty else { return outer }
        let table = ArcTable(axes: axes, samples: arcSamples)
        let count = CGFloat(outer.count)
        let offsets: [CGFloat] = [0, 0.15, -0.15, 0.3, -0.3, 0.45, -0.45]
        var placed = outer

        for index in placed.indices {
            let node = placed[index]
            let base = (CGFloat(index) + 0.5) / count
            let others = inner + placed.enumerated().filter { $0.offset != index }.map(\.element)
            guard overlaps(node, others) else { continue }
            let initialClearance = minClearance(node, others)
            var bestCandidate = node
            var bestClearance = initialClearance
            var foundClear = false
            for offset in offsets.dropFirst() {
                let point = table.point(atFraction: base + offset / count, center: center, axes: axes)
                let candidate = ConstellationNodeLayout(
                    input: node.input,
                    center: clamp(point, radius: node.radius, in: size),
                    radius: node.radius,
                    orbit: node.orbit
                )
                if !overlaps(candidate, others) {
                    placed[index] = candidate
                    foundClear = true
                    break
                }
                let clearance = minClearance(candidate, others)
                if clearance > bestClearance {
                    bestClearance = clearance
                    bestCandidate = candidate
                }
            }
            if !foundClear && bestClearance > initialClearance {
                placed[index] = bestCandidate
            }
        }
        return placed
    }

    private static func minClearance(
        _ node: ConstellationNodeLayout,
        _ others: [ConstellationNodeLayout]
    ) -> CGFloat {
        guard !others.isEmpty else { return .greatestFiniteMagnitude }
        var minimum: CGFloat = .greatestFiniteMagnitude
        for other in others {
            let clearance = hypot(node.center.x - other.center.x, node.center.y - other.center.y)
                - (node.radius + other.radius)
            if clearance < minimum {
                minimum = clearance
            }
        }
        return minimum
    }

    /// Uniformly scales down an orbit's node radii only when at least one pair
    /// actually overlaps (`d < r_a + r_b`, or crowds an already-fitted fixed
    /// inner node with `d < r_node + r_fixed`). Uncrowded non-overlapping
    /// orbits return unchanged (bit-identical); overlapping orbits scale down
    /// to clear `neighborGap` while preserving strict score→radius monotonicity
    /// and keeping every center clamped inside `size`.
    internal static func fitOrbitRadii(
        _ nodes: [ConstellationNodeLayout],
        avoiding fixed: [ConstellationNodeLayout] = [],
        in size: CGSize
    ) -> [ConstellationNodeLayout] {
        guard !nodes.isEmpty else { return nodes }
        if nodes.count < 2 && fixed.isEmpty { return nodes }

        var hasOverlap = false
        var scale: CGFloat = 1

        if nodes.count >= 2 {
            for i in 0..<(nodes.count - 1) {
                let a = nodes[i]
                for j in (i + 1)..<nodes.count {
                    let b = nodes[j]
                    let d = hypot(a.center.x - b.center.x, a.center.y - b.center.y)
                    guard d.isFinite else { continue }
                    let rSum = a.radius + b.radius
                    guard rSum > 0 else { continue }
                    if d < rSum {
                        hasOverlap = true
                    }
                    let needed = rSum + neighborGap
                    if d < needed {
                        let pairScale: CGFloat
                        if d > neighborGap {
                            pairScale = (d - neighborGap) / rSum
                        } else if d > 0 {
                            pairScale = d / rSum
                        } else {
                            pairScale = 0
                        }
                        scale = min(scale, pairScale)
                    }
                }
            }
        }

        if !fixed.isEmpty {
            for node in nodes where node.radius > 0 {
                for other in fixed {
                    let d = hypot(node.center.x - other.center.x, node.center.y - other.center.y)
                    guard d.isFinite else { continue }
                    if d < node.radius + other.radius {
                        hasOverlap = true
                    }
                    let needed = node.radius + other.radius + neighborGap
                    if d < needed {
                        let pairScale: CGFloat
                        if d > other.radius + neighborGap {
                            pairScale = (d - other.radius - neighborGap) / node.radius
                        } else if d > other.radius {
                            pairScale = (d - other.radius) / node.radius
                        } else {
                            pairScale = 0
                        }
                        scale = min(scale, pairScale)
                    }
                }
            }
        }

        guard hasOverlap else { return nodes }

        let clampedScale = max(minOrbitRadiusScale, min(1, scale))
        return nodes.map { node in
            let scaledRadius = node.radius * clampedScale
            return ConstellationNodeLayout(
                input: node.input,
                center: clamp(node.center, radius: scaledRadius, in: size),
                radius: scaledRadius,
                orbit: node.orbit
            )
        }
    }

    private static func overlaps(_ node: ConstellationNodeLayout, _ others: [ConstellationNodeLayout]) -> Bool {
        others.contains { other in
            hypot(node.center.x - other.center.x, node.center.y - other.center.y)
                < node.radius + other.radius + neighborGap
        }
    }

    /// Keeps a node of `radius` fully inside the canvas (less `edgeInset`);
    /// falls back to the canvas midpoint on an axis too small to fit it.
    private static func clamp(_ point: CGPoint, radius: CGFloat, in size: CGSize) -> CGPoint {
        func axis(_ value: CGFloat, _ length: CGFloat) -> CGFloat {
            let lo = radius + edgeInset
            let hi = length - radius - edgeInset
            guard lo <= hi else { return length / 2 }
            let v = value.isFinite ? value : length / 2
            return min(hi, max(lo, v))
        }
        return CGPoint(x: axis(point.x, size.width), y: axis(point.y, size.height))
    }

    /// Cumulative arc length of an ellipse sampled from 12 o'clock clockwise
    /// (screen coordinates, y down), used to invert fraction → parameter.
    private struct ArcTable {
        let cumulative: [CGFloat]
        let samples: Int

        init(axes: CGSize, samples: Int) {
            self.samples = samples
            let w = axes.width.isFinite && axes.width > 0 ? axes.width : 0
            let h = axes.height.isFinite && axes.height > 0 ? axes.height : 0
            let scale = max(w, h)
            guard scale > 0, scale.isFinite else {
                cumulative = Array(repeating: 0, count: samples + 1)
                return
            }
            let normalizedAxes = CGSize(width: w / scale, height: h / scale)
            var lengths: [CGFloat] = [0]
            lengths.reserveCapacity(samples + 1)
            var previous = ArcTable.unitPoint(at: 0, axes: normalizedAxes)
            var total: CGFloat = 0
            for i in 1...samples {
                let p = ArcTable.unitPoint(at: CGFloat(i) / CGFloat(samples), axes: normalizedAxes)
                total += hypot(p.x - previous.x, p.y - previous.y)
                lengths.append(total)
                previous = p
            }
            cumulative = lengths
        }

        static func unitPoint(at t: CGFloat, axes: CGSize) -> CGPoint {
            guard t.isFinite, axes.width.isFinite, axes.height.isFinite else { return .zero }
            let angle = -CGFloat.pi / 2 + t * 2 * CGFloat.pi
            return CGPoint(x: axes.width * cos(angle), y: axes.height * sin(angle))
        }

        func point(atFraction raw: CGFloat, center: CGPoint, axes: CGSize) -> CGPoint {
            guard raw.isFinite else { return center }
            var fraction = raw.truncatingRemainder(dividingBy: 1)
            if fraction < 0 { fraction += 1 }
            let total = cumulative.last ?? 0
            let t: CGFloat
            if total > 0, total.isFinite {
                let target = fraction * total
                var lo = 0
                var hi = samples
                while hi - lo > 1 {
                    let mid = (lo + hi) / 2
                    if cumulative[mid] <= target { lo = mid } else { hi = mid }
                }
                let span = cumulative[hi] - cumulative[lo]
                let local = span > 0 ? (target - cumulative[lo]) / span : 0
                t = (CGFloat(lo) + local) / CGFloat(samples)
            } else {
                t = fraction
            }
            let unit = ArcTable.unitPoint(at: t, axes: axes)
            return CGPoint(x: center.x + unit.x, y: center.y + unit.y)
        }
    }
}
