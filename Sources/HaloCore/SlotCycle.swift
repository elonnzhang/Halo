import Foundation

/// Pure helpers for slot-cycling logic. Lives in HaloCore so XCTest can
/// hit it without dragging in SwiftUI / AppKit. Consumed by
/// `HaloState.advanceSelection` and any future caller that needs to
/// resolve "given this delta, this current hover, this scroll anchor —
/// which slot should be highlighted next?".
public enum SlotCycle {
    /// Anchor priority: cursor hover wins; otherwise the scroll anchor
    /// (e.g. from the highlight-frontmost-on-summon feature) if it's
    /// inside the visible slot count; otherwise slot 0. The anchor is
    /// returned alongside the chosen index so the caller can decide
    /// whether to consume it (one-shot) or keep it.
    public static func nextIndex(
        delta: Int,
        slotCount: Int,
        currentHover: Int?,
        scrollAnchor: Int?
    ) -> Int {
        guard slotCount > 0 else { return 0 }
        let anchor: Int
        if let hover = currentHover {
            anchor = hover
        } else if let scroll = scrollAnchor, (0..<slotCount).contains(scroll) {
            anchor = scroll
        } else {
            anchor = 0
        }
        return addingMod(anchor, delta, modulus: slotCount)
    }

    /// True when `nextIndex` consumed the scroll anchor — i.e. there was
    /// no cursor hover but a usable scroll anchor was present. Callers
    /// clear the anchor after the first scroll within a summon.
    public static func consumedScrollAnchor(
        currentHover: Int?,
        scrollAnchor: Int?,
        slotCount: Int
    ) -> Bool {
        guard currentHover == nil, slotCount > 0 else { return false }
        return scrollAnchor.map { (0..<slotCount).contains($0) } ?? false
    }

    /// Wrap-around target slot for nudging `index` by `delta` steps in a
    /// ring of `slotCount` slots. Returns `nil` when `slotCount <= 1`,
    /// `index` is out of bounds, `delta == 0`, or the wrapped target
    /// lands back on `index` (e.g. a full-turn multiple of `slotCount`).
    public static func adjacentSlot(from index: Int, delta: Int, slotCount: Int) -> Int? {
        guard slotCount > 1,
              (0..<slotCount).contains(index),
              delta != 0
        else { return nil }
        let target = addingMod(index, delta, modulus: slotCount)
        return target == index ? nil : target
    }

    /// Computes `(anchor + delta) mod n` in `0..<n` without intermediate `Int`
    /// overflow for any `anchor`, `delta`, and `n > 0` (including `Int.max` / `Int.min`).
    private static func addingMod(_ anchor: Int, _ delta: Int, modulus n: Int) -> Int {
        let a = normalizedMod(anchor, modulus: n)
        let b = normalizedMod(delta, modulus: n)
        let gap = n - b
        return a >= gap ? (a - gap) : (a + b)
    }

    /// Normalizes `value % n` into `0..<n` without overflow for any `n > 0`.
    private static func normalizedMod(_ value: Int, modulus n: Int) -> Int {
        let rem = value % n
        return rem >= 0 ? rem : rem + n
    }
}

/// Pure scroll-wheel step accumulator shared by the live wheel and Practice
/// Arena so both surfaces deliver identical trackpad deadband, fractional
/// remainder preservation, discrete mouse-wheel scaling, flick clamping, and
/// phase-end reset behavior.
public struct SlotScrollAccumulator: Sendable, Equatable {
    /// Pixel-equivalent deadband per emitted slot step (spec §2.3).
    public var threshold: Double
    /// Multiplier converting discrete (non-precise) wheel lines to pixel-equivalents.
    public var discreteScale: Double
    /// Upper bound on emitted steps from a single scroll event.
    public var maxStepsPerEvent: Int
    /// Fractional pixel-equivalents carried across smooth scroll ticks.
    public private(set) var remainder: Double = 0

    public init(
        threshold: Double = 32.0,
        discreteScale: Double = 8.0,
        maxStepsPerEvent: Int = 24
    ) {
        self.threshold = threshold
        self.discreteScale = discreteScale
        self.maxStepsPerEvent = maxStepsPerEvent
    }

    public mutating func reset() {
        remainder = 0
    }

    /// Accumulates `delta` and returns the signed integer step count in
    /// `delta`'s coordinate system (`+` for positive deltas, `-` for negative
    /// deltas), clamped to `-maxStepsPerEvent...maxStepsPerEvent`.
    ///
    /// Non-zero deltas on a phase-end event are consumed first, then
    /// `remainder` is reset to `0`.
    public mutating func consume(
        delta: Double,
        hasPreciseDeltas: Bool,
        isPhaseEnd: Bool
    ) -> Int {
        guard threshold > 0, threshold.isFinite,
              discreteScale > 0, discreteScale.isFinite,
              maxStepsPerEvent > 0
        else {
            if isPhaseEnd { reset() }
            return 0
        }
        guard delta.isFinite else {
            if isPhaseEnd { reset() }
            return 0
        }
        let scaled = hasPreciseDeltas ? delta : delta * discreteScale
        guard scaled.isFinite else {
            if isPhaseEnd { reset() }
            return 0
        }
        let nextAccum = remainder + scaled
        guard nextAccum.isFinite else {
            reset()
            return 0
        }
        remainder = nextAccum
        let rawSteps = (remainder / threshold).rounded(.towardZero)
        var boundedSteps = 0
        if rawSteps != 0 {
            if let exactSteps = Int(exactly: rawSteps),
               exactSteps != Int.min,
               abs(exactSteps) <= maxStepsPerEvent {
                boundedSteps = exactSteps
                remainder = remainder.truncatingRemainder(dividingBy: threshold)
            } else {
                boundedSteps = rawSteps > 0 ? maxStepsPerEvent : -maxStepsPerEvent
                remainder = 0
            }
        }
        if isPhaseEnd {
            reset()
        }
        return boundedSteps
    }
}
