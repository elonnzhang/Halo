import CoreGraphics

/// Pure coordinate projection for the Practice Arena reaction-time trend
/// sparkline. Kept separate from views so edge cases (flat series, degenerate
/// bounds, single sample) stay directly unit-tested.
public enum PracticeSparklineGeometry {
    public static let insetX: CGFloat = 6
    public static let insetY: CGFloat = 6

    /// Plots median reaction times chronologically on X and milliseconds on Y
    /// (lower ms near the bottom, higher ms near the top, matching standard
    /// latency charts). Returns empty for fewer than 2 samples or non-positive
    /// plot dimensions.
    public static func points(for samples: [Int], in rect: CGRect) -> [CGPoint] {
        guard samples.count >= 2,
              !rect.isNull,
              !rect.isInfinite,
              rect.origin.x.isFinite,
              rect.origin.y.isFinite,
              rect.size.width.isFinite,
              rect.size.height.isFinite,
              rect.size.width > 0,
              rect.size.height > 0,
              rect.minX.isFinite,
              rect.minY.isFinite,
              rect.maxX.isFinite,
              rect.maxY.isFinite,
              rect.midY.isFinite,
              let minMs = samples.min(),
              let maxMs = samples.max() else {
            return []
        }

        let minValue = Double(minMs)
        let span = Double(maxMs) - minValue
        let effectiveInsetX = min(insetX, rect.width / 2)
        let effectiveInsetY = min(insetY, rect.height / 2)
        let plotWidth = max(0, rect.width - effectiveInsetX * 2)
        let plotHeight = max(0, rect.height - effectiveInsetY * 2)
        let countMinusOne = CGFloat(samples.count - 1)

        return samples.enumerated().map { index, ms in
            let xFraction = CGFloat(index) / countMinusOne
            let rawX = rect.minX + effectiveInsetX + plotWidth * xFraction
            let x = min(rect.maxX, max(rect.minX, rawX))
            let rawY: CGFloat
            if span == 0 {
                rawY = rect.midY
            } else {
                let normalized = CGFloat(max(0, min(1, (Double(ms) - minValue) / span)))
                rawY = (rect.maxY - effectiveInsetY) - normalized * plotHeight
            }
            let y = min(rect.maxY, max(rect.minY, rawY))
            return CGPoint(x: x, y: y)
        }
    }
}
