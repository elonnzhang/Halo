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
        guard side > 0,
              image.size.width.isFinite, image.size.height.isFinite,
              image.size.width > 0, image.size.height > 0,
              let cs = CGColorSpace(name: CGColorSpace.sRGB),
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

        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        let fitted = AppIconResolver.aspectFittedRect(for: image.size, in: bounds)
        let prev = NSGraphicsContext.current
        defer { NSGraphicsContext.current = prev }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: fitted, from: .zero, operation: .copy, fraction: 1.0)
        return ctx.makeImage()
    }
}
