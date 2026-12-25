import AppKit
import CoreGraphics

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
/// Both caches are thread-safe `NSCache` instances with explicit limits.
public enum AppIconResolver {
    /// Pixel side length for pre-decoded honeycomb bitmaps (Retina 2× for 80pt icons).
    public static let bitmapPixelSide: Int = 160

    nonisolated(unsafe) private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 256
        return c
    }()

    nonisolated(unsafe) private static let cgCache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.countLimit = 256
        c.totalCostLimit = 36 * 1024 * 1024 // ~36 MB ceiling
        return c
    }()

    public static func icon(for bundleID: String) -> NSImage? {
        let key = bundleID as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(image, forKey: key)
        return image
    }

    /// Return a pre-decoded fixed-resolution `CGImage` ready for zero-stall
    /// GPU drawing in `Canvas`. Falls back to synchronous rasterization on
    /// first access and caches the result.
    ///
    /// Safe off the main thread, and the ALL grid only calls it there
    /// (`GridState` decode batches): both tiers are `NSCache`, which is
    /// thread-safe; `NSWorkspace` URL and icon lookups are thread-safe; and
    /// `rasterize` draws the shared, never-mutated `NSImage` into a private
    /// `CGContext`, installing it only as the calling thread's
    /// `NSGraphicsContext`. Two threads racing on the same cold icon both
    /// decode it and the last cache write wins, which is harmless.
    public static func cgIcon(for bundleID: String, url: URL? = nil) -> CGImage? {
        let key = bundleID as NSString
        if let cached = cgCache.object(forKey: key) {
            return cached
        }
        let nsImage: NSImage
        if let cachedNS = cache.object(forKey: key) {
            // Copy before off-main rasterization so concurrent draws never
            // mutate the shared NSImage representation cache across threads.
            nsImage = (cachedNS.copy() as? NSImage) ?? cachedNS
        } else if let resolvedURL = url ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let loaded = NSWorkspace.shared.icon(forFile: resolvedURL.path)
            cache.setObject(loaded, forKey: key)
            nsImage = (loaded.copy() as? NSImage) ?? loaded
        } else {
            return nil
        }
        guard let cg = rasterize(nsImage, pixelSide: bitmapPixelSide) else { return nil }
        cgCache.setObject(cg, forKey: key, cost: bitmapPixelSide * bitmapPixelSide * 4)
        return cg
    }

    /// Non-blocking cache lookup for rendering hot paths.
    public static func cachedCGIcon(for bundleID: String) -> CGImage? {
        cgCache.object(forKey: bundleID as NSString)
    }

    public static func frontmostIcon() -> NSImage? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let id = app.bundleIdentifier
        else { return nil }
        return icon(for: id)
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
        cache.removeAllObjects()
        cgCache.removeAllObjects()
    }

    public static func _cacheCountLimit() -> Int { cache.countLimit }
}
