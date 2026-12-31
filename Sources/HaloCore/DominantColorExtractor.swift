import Foundation
import CoreGraphics
#if canImport(CoreImage)
import CoreImage
#endif

/// Extracts the dominant brand color from an app icon.
///
/// Strategy: rasterise the icon at a fixed size, then build a chroma-weighted
/// hue histogram (24 bins of 15°). For each opaque pixel we reject the
/// near-greyscale (chroma < 0.04) and near-extreme-lightness pixels (so the
/// white background of icons like Codex doesn't drown out the brand element),
/// then accumulate weight = chroma × alpha into the pixel's hue bin together
/// with the running RGB sum. The strongest circular adjacent 2-bin window
/// (30° span) wins so gradients straddling a 15° bin edge or the 360°/0° seam
/// aren't split, and its weighted average RGB is what we return.
///
/// Why a histogram instead of CIKMeans: K-means with k=3 collapses small but
/// chromatic elements into the dominant cluster. For icons with a white
/// background and a tiny coloured glyph (Codex, plenty of macOS Tahoe icons)
/// the brand colour ends up as no cluster at all and we get back a near-grey,
/// which after conflict resolution can land arbitrarily far from the icon's
/// real identity. The histogram keeps every chromatic pixel and lets the
/// dominant *hue* win, regardless of its share of total pixels.
public struct DominantColorExtractor {
    public init() {}

    /// Render side length, in pixels. 96 is enough to capture brand colour
    /// while keeping the per-icon cost negligible (~9k pixels).
    public static let renderSide = 96
    private var renderSide: Int { Self.renderSide }

    /// Per-pixel chroma below which a pixel is treated as greyscale and
    /// excluded from the histogram.
    private let pixelChromaFloor = 0.04

    /// Pixels brighter than this are likely the white card behind a brand
    /// glyph; pixels darker than this are likely shadows. Both lose to the
    /// glyph itself.
    private let lightnessLow = 0.20
    private let lightnessHigh = 0.92

    /// Saturated yellows and neon-limes naturally sit at high OKLCH lightness
    /// (`0.92...0.968`) with high chroma, whereas white, cream, and pale tinted
    /// card backgrounds stay below `C <= 0.092`. Pixels at or above this chroma
    /// floor bypass `lightnessHigh` without admitting pale card backdrops.
    private let vividLightChromaFloor = 0.12

    #if canImport(CoreImage)
    public func extract(from ciImage: CIImage) -> IdentityColor? {
        let extent = ciImage.extent
        guard !extent.isEmpty,
              !extent.isInfinite,
              extent.origin.x.isFinite,
              extent.origin.y.isFinite,
              extent.width.isFinite,
              extent.height.isFinite,
              extent.width > 0,
              extent.height > 0
        else { return nil }

        let targetSide = CGFloat(renderSide)
        let scaleX = targetSide / extent.width
        let scaleY = targetSide / extent.height
        guard scaleX.isFinite, scaleY.isFinite, scaleX > 0, scaleY > 0 else { return nil }

        let normalized = ciImage
            .transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        let targetRect = CGRect(x: 0, y: 0, width: targetSide, height: targetSide)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = CIContext(options: [.cacheIntermediates: false])
        guard let cg = context.createCGImage(
            normalized,
            from: targetRect,
            format: .RGBA8,
            colorSpace: srgb
        ) else { return nil }
        return extract(from: cg)
    }
    #endif

    /// Thread-safe extraction directly from a pre-decoded `CGImage`. Safe to
    /// call on any background executor without touching `NSGraphicsContext`.
    public func extract(from cgImage: CGImage) -> IdentityColor? {
        PerfSignpost.measure("DCE.extract") {
            guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                    data: nil,
                    width: renderSide,
                    height: renderSide,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return nil }
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: renderSide, height: renderSide))
            return withExtendedLifetime(ctx) {
                guard let rawData = ctx.data else { return nil }
                let (byteCount, overflow) = ctx.height.multipliedReportingOverflow(by: ctx.bytesPerRow)
                guard !overflow else { return nil }
                let ptr = rawData.assumingMemoryBound(to: UInt8.self)
                return extract(
                    fromRGBA8Bytes: ptr,
                    byteCount: byteCount,
                    width: ctx.width,
                    height: ctx.height,
                    bytesPerRow: ctx.bytesPerRow,
                    bytesPerPixel: 4
                )
            }
        }
    }

    /// Extracts the dominant colour from a bitmap already rasterised in
    /// sRGB premultipliedLast RGBA at `Self.renderSide` (used by HaloUI's
    /// `NSImage` extension so it avoids a duplicate 96→96 redraw and keeps
    /// one `DCE.extract` signpost around rasterise + histogram).
    public func extract(fromPreRasterizedBitmap cg: CGImage) -> IdentityColor? {
        extract(fromBitmap: cg)
    }

    // MARK: - Internals

    private func extract(fromBitmap cg: CGImage) -> IdentityColor? {
        let bytesPerPixel = cg.bitsPerPixel / 8

        guard cg.bitsPerComponent == 8,
              cg.bitsPerPixel == 32,
              bytesPerPixel == 4,
              !cg.bitmapInfo.contains(.floatComponents),
              cg.alphaInfo == .premultipliedLast,
              cg.byteOrderInfo == .orderDefault || cg.byteOrderInfo == .order32Big,
              let provider = cg.dataProvider,
              let data = provider.data,
              let ptr = CFDataGetBytePtr(data)
        else { return nil }

        return withExtendedLifetime(data) {
            extract(
                fromRGBA8Bytes: ptr,
                byteCount: CFDataGetLength(data),
                width: cg.width,
                height: cg.height,
                bytesPerRow: cg.bytesPerRow,
                bytesPerPixel: bytesPerPixel
            )
        }
    }

    func extract(
        fromRGBA8Bytes ptr: UnsafePointer<UInt8>,
        byteCount: Int,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        bytesPerPixel: Int
    ) -> IdentityColor? {
        guard width > 0, height > 0, bytesPerPixel == 4 else { return nil }

        let (rowByteWidth, rowWidthOverflow) = width.multipliedReportingOverflow(by: bytesPerPixel)
        guard !rowWidthOverflow, bytesPerRow >= rowByteWidth else { return nil }

        let (leadingRowsBytes, rowsOverflow) = (height - 1).multipliedReportingOverflow(by: bytesPerRow)
        guard !rowsOverflow else { return nil }

        let (requiredLength, totalOverflow) = leadingRowsBytes.addingReportingOverflow(rowByteWidth)
        guard !totalOverflow, byteCount >= requiredLength else { return nil }

        let binCount = 24
        let binSize = 360.0 / Double(binCount)
        var weight = [Double](repeating: 0, count: binCount)
        var sumR = [Double](repeating: 0, count: binCount)
        var sumG = [Double](repeating: 0, count: binCount)
        var sumB = [Double](repeating: 0, count: binCount)

        for y in 0..<height {
            let row = y * bytesPerRow
            for x in 0..<width {
                let i = row + x * bytesPerPixel
                let a = Double(ptr[i + 3]) / 255.0
                guard a > 0.5 else { continue }
                let r = clamp01(Double(ptr[i + 0]) / 255.0 / a)
                let g = clamp01(Double(ptr[i + 1]) / 255.0 / a)
                let b = clamp01(Double(ptr[i + 2]) / 255.0 / a)

                let id = IdentityColor.fromSRGB(r: r, g: g, b: b)
                guard id.chroma > pixelChromaFloor else { continue }
                guard id.lightness > lightnessLow && (id.lightness < lightnessHigh || id.chroma >= vividLightChromaFloor) else { continue }

                let bin = max(0, min(binCount - 1, Int(id.hue / binSize)))
                let w = id.chroma * a
                weight[bin] += w
                sumR[bin] += r * w
                sumG[bin] += g * w
                sumB[bin] += b * w
            }
        }

        var bestA = -1
        var bestB = -1
        var bestWeight = 0.0
        var bestPrimaryWeight = 0.0

        for b in 0..<binCount {
            let next = (b + 1) % binCount
            let wb = weight[b]
            let wn = weight[next]
            let pairWeight = wb + wn
            guard pairWeight > 0 else { continue }
            let primaryWeight = max(wb, wn)
            if bestA < 0
                || pairWeight > bestWeight
                || (pairWeight == bestWeight && (primaryWeight > bestPrimaryWeight
                    || (primaryWeight == bestPrimaryWeight && wb > weight[bestA])))
            {
                bestA = b
                bestB = next
                bestWeight = pairWeight
                bestPrimaryWeight = primaryWeight
            }
        }

        guard bestA >= 0, bestWeight > 0 else { return nil }

        return IdentityColor.fromSRGB(
            r: (sumR[bestA] + sumR[bestB]) / bestWeight,
            g: (sumG[bestA] + sumG[bestB]) / bestWeight,
            b: (sumB[bestA] + sumB[bestB]) / bestWeight
        )
    }
}

private func clamp01(_ x: Double) -> Double { min(max(x, 0), 1) }
