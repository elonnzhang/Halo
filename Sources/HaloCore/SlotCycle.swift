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
        } else if let scroll = scrollAnchor, scroll < slotCount {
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
        guard currentHover == nil else { return false }
        return scrollAnchor.map { $0 < slotCount } ?? false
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
