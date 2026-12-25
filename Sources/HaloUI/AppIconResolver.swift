import AppKit
import CoreGraphics
import os

/// Process-lifetime icon cache.
///
/// Maintains two tiers:
/// 1. `cache`: `NSImage` references from `NSWorkspace.icon(forFile:)` for
///    SwiftUI `Image(nsImage:)` consumers (wheel, settings, selection pill).
/// 2. `cgCache`: pre-rasterized 160×160 px premultiplied BGRA `CGImage`
///    bitmaps in native Metal pixel layout so the ALL honeycomb `Canvas`
///    blits 140+ icons at 120 Hz with zero main-thread ICNS decode or
///    resampling stalls.
///
/// Both caches use a lock-protected bounded LRU store instead of `NSCache`:
/// under macOS VM memory pressure (`WARN` / `CRITICAL`), `NSCache` (`libcache`)
/// can evict cost-bearing `CGImage` entries immediately on insertion, which
/// causes the 120 Hz ALL `Canvas` to thrash in a repeated decode loop and
/// flakes background-decode tests on loaded hosts.
public enum AppIconResolver {
    /// Pixel side length for pre-decoded honeycomb bitmaps (Retina 2× for 80pt icons).
    public static let bitmapPixelSide: Int = 160

    /// Lock-protected, deterministic LRU cache bounded by entry count and
    /// optional total cost. Uses `OSAllocatedUnfairLock` so priority
    /// inheritance protects `@MainActor` `.userInteractive` readers from
    /// `.utility` background decode writers.
    final class BoundedCache<Value>: @unchecked Sendable {
        private struct Entry {
            var value: Value
            var cost: Int
            var lastAccess: UInt64
        }

        private struct State {
            var entries: [String: Entry] = [:]
            var totalCost: Int = 0
            var clock: UInt64 = 0
        }

        let countLimit: Int
        let totalCostLimit: Int
        private let lock = OSAllocatedUnfairLock(uncheckedState: State())

        init(countLimit: Int, totalCostLimit: Int = 0) {
            self.countLimit = countLimit
            self.totalCostLimit = totalCostLimit
        }

        func value(forKey key: String) -> Value? {
            lock.withLockUnchecked { state in
                guard let index = state.entries.index(forKey: key) else { return nil }
                state.clock &+= 1
                state.entries.values[index].lastAccess = state.clock
                return state.entries.values[index].value
            }
        }

        func setValue(_ value: Value, forKey key: String, cost: Int = 0) {
            let clampedCost = max(0, cost)
            var displaced: [Value] = []
            lock.withLockUnchecked { state in
                state.clock &+= 1
                if let existing = state.entries.removeValue(forKey: key) {
                    state.totalCost -= existing.cost
                    displaced.append(existing.value)
                }
                if totalCostLimit > 0, clampedCost > totalCostLimit {
                    return
                }
                state.entries[key] = Entry(
                    value: value,
                    cost: clampedCost,
                    lastAccess: state.clock
                )
                state.totalCost += clampedCost
                evictIfNeeded(&state, keeping: key, evicted: &displaced)
            }
            withExtendedLifetime(displaced) {}
        }

        /// Insert `value` only when `key` is not already cached. Keeps an
        /// existing `@MainActor` `NSImage` identity intact while still letting
        /// background pre-warm paths populate cold entries safely.
        func setValueIfAbsent(_ value: Value, forKey key: String, cost: Int = 0) {
            let clampedCost = max(0, cost)
            var displaced: [Value] = []
            lock.withLockUnchecked { state in
                guard state.entries[key] == nil else { return }
                if totalCostLimit > 0, clampedCost > totalCostLimit {
                    return
                }
                state.clock &+= 1
                state.entries[key] = Entry(
                    value: value,
                    cost: clampedCost,
                    lastAccess: state.clock
                )
                state.totalCost += clampedCost
                evictIfNeeded(&state, keeping: key, evicted: &displaced)
            }
            withExtendedLifetime(displaced) {}
        }

        func removeAll() {
            var removed: [Value] = []
            lock.withLockUnchecked { state in
                removed = state.entries.values.map(\.value)
                state.entries.removeAll(keepingCapacity: false)
                state.totalCost = 0
            }
            withExtendedLifetime(removed) {}
        }

        var count: Int {
            lock.withLockUnchecked { $0.entries.count }
        }

        var totalCost: Int {
            lock.withLockUnchecked { $0.totalCost }
        }

        private func evictIfNeeded(
            _ state: inout State,
            keeping protectedKey: String,
            evicted: inout [Value]
        ) {
            while needsEviction(state) {
                guard let victim = state.entries
                    .lazy
                    .filter({ $0.key != protectedKey })
                    .min(by: { $0.value.lastAccess < $1.value.lastAccess })
                else { break }
                if let removed = state.entries.removeValue(forKey: victim.key) {
                    state.totalCost -= removed.cost
                    evicted.append(removed.value)
                }
            }
        }

        private func needsEviction(_ state: State) -> Bool {
            if countLimit > 0, state.entries.count > countLimit {
                return true
            }
            if totalCostLimit > 0, state.totalCost > totalCostLimit {
                return true
            }
            return false
        }
    }

    private static let cache = BoundedCache<NSImage>(countLimit: 256)

    private static let cgCache = BoundedCache<CGImage>(
        countLimit: 256,
        totalCostLimit: 36 * 1024 * 1024 // ~36 MB ceiling
    )

    public static func icon(for bundleID: String) -> NSImage? {
        if let cached = cache.value(forKey: bundleID) {
            return cached
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache.setValue(image, forKey: bundleID)
        return image
    }

    /// Return a pre-decoded fixed-resolution `CGImage` ready for zero-stall
    /// GPU drawing in `Canvas`. Falls back to synchronous rasterization on
    /// first access and caches the result.
    ///
    /// Safe off the main thread, and the ALL grid only calls it there
    /// (`GridState` decode batches): both tiers are lock-protected bounded
    /// caches; `NSWorkspace` URL and icon lookups are thread-safe; and
    /// `cgIcon` loads a thread-private `NSImage`, rasterizes it into a
    /// private `CGContext` (installing it only as the calling thread's
    /// `NSGraphicsContext`), and only publishes `loaded` into `cache` via
    /// `setValueIfAbsent` after rasterization completes — avoiding both an
    /// `NSImage.copy()` and any cross-thread `_reps` race while SwiftUI
    /// views draw from `cache`. Two threads racing on the same cold icon
    /// both decode it and the last `cgCache` write wins, which is harmless.
    public static func cgIcon(for bundleID: String, url: URL? = nil) -> CGImage? {
        if let cached = cgCache.value(forKey: bundleID) {
            return cached
        }
        guard let resolvedURL = url ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return nil }
        let loaded = NSWorkspace.shared.icon(forFile: resolvedURL.path)
        guard let cg = rasterize(loaded, pixelSide: bitmapPixelSide) else { return nil }
        cache.setValueIfAbsent(loaded, forKey: bundleID)
        cgCache.setValue(cg, forKey: bundleID, cost: bitmapPixelSide * bitmapPixelSide * 4)
        return cg
    }

    /// Non-blocking cache lookup for rendering hot paths.
    public static func cachedCGIcon(for bundleID: String) -> CGImage? {
        cgCache.value(forKey: bundleID)
    }

    public static func frontmostIcon() -> NSImage? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let id = app.bundleIdentifier
        else { return nil }
        return icon(for: id)
    }

    /// Warm the `NSImage` cache off-main without rasterizing 160×160 `CGImage` bitmaps.
    public static func prefetchIcon(bundleID: String, url: URL? = nil) {
        if cache.value(forKey: bundleID) != nil { return }
        guard let resolvedURL = url ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let loaded = NSWorkspace.shared.icon(forFile: resolvedURL.path)
        cache.setValueIfAbsent(loaded, forKey: bundleID)
    }

    /// Force-load and cache an `NSImage` + pre-decoded `CGImage`.
    public static func prefetch(bundleID: String, url: URL? = nil) {
        _ = cgIcon(for: bundleID, url: url)
    }

    /// Rasterize an `NSImage` into a premultiplied BGRA sRGB `CGImage`
    /// matching Apple Silicon Metal's native texture format.
    private static func rasterize(_ image: NSImage, pixelSide: Int) -> CGImage? {
        let size = NSSize(width: pixelSide, height: pixelSide)
        // Prefer pulling the exact CGImage representation first when available,
        // then draw into a clean premultiplied BGRA bitmap so every icon has
        // identical GPU texture format and crisp scaling.
        var rect = NSRect(origin: .zero, size: size)
        let sourceCG = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)

        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: pixelSide,
                height: pixelSide,
                bitsPerComponent: 8,
                bytesPerRow: pixelSide * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return sourceCG }

        ctx.interpolationQuality = .high
        let drawRect = CGRect(x: 0, y: 0, width: pixelSide, height: pixelSide)
        if let sourceCG {
            // Preserve aspect ratio if an icon rep isn't strictly square.
            let sw = CGFloat(sourceCG.width)
            let sh = CGFloat(sourceCG.height)
            if sw > 0, sh > 0 {
                let scale = min(drawRect.width / sw, drawRect.height / sh)
                let w = sw * scale
                let h = sh * scale
                let fitted = CGRect(
                    x: (drawRect.width - w) / 2,
                    y: (drawRect.height - h) / 2,
                    width: w,
                    height: h
                )
                ctx.draw(sourceCG, in: fitted)
            } else {
                ctx.draw(sourceCG, in: drawRect)
            }
        } else {
            let prev = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            image.draw(in: drawRect, from: .zero, operation: .copy, fraction: 1.0)
            NSGraphicsContext.current = prev
        }
        return ctx.makeImage()
    }

    /// Test seam.
    public static func _resetCacheForTests() {
        cache.removeAll()
        cgCache.removeAll()
    }

    public static func _cacheCountLimit() -> Int { cache.countLimit }
}
