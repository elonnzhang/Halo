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
              let minMs = samples.min(),
              let maxMs = samples.max(),
              rect.size.width > 0,
              rect.size.height > 0 else {
            return []
        }
        let span = maxMs - minMs
        let plotWidth = max(1, rect.width - insetX * 2)
        let plotHeight = max(1, rect.height - insetY * 2)
        let countMinusOne = CGFloat(samples.count - 1)

        return samples.enumerated().map { index, ms in
            let x = rect.minX + insetX + plotWidth * CGFloat(index) / countMinusOne
            let y: CGFloat
            if span == 0 {
                y = rect.midY
            } else {
                let normalized = CGFloat(ms - minMs) / CGFloat(span)
                y = (rect.maxY - insetY) - normalized * plotHeight
            }
            return CGPoint(x: x, y: y)
        }
    }
}
