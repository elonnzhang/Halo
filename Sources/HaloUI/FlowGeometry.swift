import CoreGraphics

/// Wrapping row layout for chip-like items: each item keeps its own size,
/// flows left to right and starts a new row when the next one would pass
/// `maxWidth`. Pure geometry so the wrap rules are testable; HaloApp's
/// `FlowLayout` adapts it to SwiftUI.
public enum FlowGeometry {
    public struct Result: Equatable, Sendable {
        /// One frame per input size, in input order, relative to the
        /// container's top-leading corner.
        public let frames: [CGRect]
        /// Bounding size of the placed items.
        public let size: CGSize
    }

    /// Items wider than `maxWidth` are clamped to it and sit alone on their
    /// row. A non-finite `maxWidth` keeps everything on one row.
    public static func layout(
        sizes: [CGSize],
        maxWidth: CGFloat,
        spacing: CGFloat,
        lineSpacing: CGFloat
    ) -> Result {
        let limit: CGFloat = maxWidth.isFinite ? max(maxWidth, 0) : .infinity
        let horizontalSpacing = sanitized(spacing)
        let verticalSpacing = sanitized(lineSpacing)
        // Absorbs float error so a row that fits exactly is not wrapped.
        let tolerance: CGFloat = 0.001

        var frames: [CGRect] = []
        frames.reserveCapacity(sizes.count)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        var hasItemInRow = false

        for raw in sizes {
            let width = min(sanitized(raw.width), limit)
            let height = sanitized(raw.height)
            let nextRight = x + width
            let shouldWrap = hasItemInRow && (limit == 0 || !nextRight.isFinite || nextRight > limit + tolerance)
            if shouldWrap {
                y = saturatingAdd(y, saturatingAdd(rowHeight, verticalSpacing))
                x = 0
                rowHeight = 0
                hasItemInRow = false
            }
            let clampedX = x.isFinite ? x : 0
            let clampedY = y.isFinite ? y : 0
            frames.append(CGRect(x: clampedX, y: clampedY, width: width, height: height))
            usedWidth = max(usedWidth, saturatingAdd(clampedX, width))
            x = saturatingAdd(clampedX, saturatingAdd(width, horizontalSpacing))
            rowHeight = max(rowHeight, height)
            hasItemInRow = true
        }

        let totalHeight = frames.isEmpty ? 0 : saturatingAdd(y, rowHeight)
        return Result(frames: frames, size: CGSize(width: usedWidth, height: totalHeight))
    }

    private static func sanitized(_ value: CGFloat) -> CGFloat {
        value.isFinite ? max(value, 0) : 0
    }

    private static func saturatingAdd(_ lhs: CGFloat, _ rhs: CGFloat) -> CGFloat {
        let sum = lhs + rhs
        return sum.isFinite ? sum : CGFloat.greatestFiniteMagnitude
    }
}
