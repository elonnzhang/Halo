import AppKit
import HaloCore

public extension DominantColorExtractor {
    /// Rasterises `image` into a `renderSide × renderSide` sRGB bitmap and
    /// extracts the dominant colour directly, keeping both steps inside a
    /// single `DCE.extract` signpost with no duplicate 96→96 redraw.
    func extract(from image: NSImage) -> IdentityColor? {
        PerfSignpost.measure("DCE.extract") {
            guard let cg = Self.rasterize(image: image, side: Self.renderSide) else { return nil }
            return extract(fromPreRasterizedBitmap: cg)
        }
    }

    private static func rasterize(image: NSImage, side: Int) -> CGImage? {
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        let prev = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: CGRect(x: 0, y: 0, width: side, height: side),
                   from: .zero,
                   operation: .copy,
                   fraction: 1.0)
        NSGraphicsContext.current = prev
        return ctx.makeImage()
    }
}
