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

// MARK: - Practice chrome accessibility styles

/// Adaptive badge, pill, target-swatch, and feedback-border tokens for the
/// Practice Arena across standard, Increase Contrast, and Reduce Transparency.
public struct PracticeBadgeChromeStyle: Equatable, Sendable {
    public let usesOpaqueBase: Bool
    public let opaqueBaseWhite: Double
    public let opaqueBaseOpacity: Double
    public let tintFillOpacity: Double
    public let neutralFillOpacity: Double
    public let borderOpacity: Double
    public let borderWidth: CGFloat
    public let swatchStrokeOpacity: Double
    public let swatchStrokeWidth: CGFloat
    public let feedbackBorderOpacity: Double
    public let feedbackBorderWidth: CGFloat

    public init(
        usesOpaqueBase: Bool,
        opaqueBaseWhite: Double,
        opaqueBaseOpacity: Double,
        tintFillOpacity: Double,
        neutralFillOpacity: Double,
        borderOpacity: Double,
        borderWidth: CGFloat,
        swatchStrokeOpacity: Double,
        swatchStrokeWidth: CGFloat,
        feedbackBorderOpacity: Double,
        feedbackBorderWidth: CGFloat
    ) {
        self.usesOpaqueBase = usesOpaqueBase
        self.opaqueBaseWhite = opaqueBaseWhite
        self.opaqueBaseOpacity = opaqueBaseOpacity
        self.tintFillOpacity = tintFillOpacity
        self.neutralFillOpacity = neutralFillOpacity
        self.borderOpacity = borderOpacity
        self.borderWidth = borderWidth
        self.swatchStrokeOpacity = swatchStrokeOpacity
        self.swatchStrokeWidth = swatchStrokeWidth
        self.feedbackBorderOpacity = feedbackBorderOpacity
        self.feedbackBorderWidth = feedbackBorderWidth
    }
}

/// Adaptive gridline, stroke, area fill, and metadata ink tokens for
/// `PracticeReactionSparkline` and Practice Arena secondary metadata labels.
public struct PracticeSparklineChromeStyle: Equatable, Sendable {
    public let gridlineOpacity: Double
    public let gridlineWidth: CGFloat
    public let lineStartOpacity: Double
    public let lineWidth: CGFloat
    public let areaTopOpacity: Double
    public let usesSecondaryMetadataInk: Bool

    public init(
        gridlineOpacity: Double,
        gridlineWidth: CGFloat,
        lineStartOpacity: Double,
        lineWidth: CGFloat,
        areaTopOpacity: Double,
        usesSecondaryMetadataInk: Bool
    ) {
        self.gridlineOpacity = gridlineOpacity
        self.gridlineWidth = gridlineWidth
        self.lineStartOpacity = lineStartOpacity
        self.lineWidth = lineWidth
        self.areaTopOpacity = areaTopOpacity
        self.usesSecondaryMetadataInk = usesSecondaryMetadataInk
    }
}

public enum PracticeChromeStyle {
    public static func badge(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> PracticeBadgeChromeStyle {
        let opaqueBaseWhite = isDark ? (highContrast ? 0.12 : 0.16) : 1.0
        if reduceTransparency {
            return PracticeBadgeChromeStyle(
                usesOpaqueBase: true,
                opaqueBaseWhite: opaqueBaseWhite,
                opaqueBaseOpacity: 1.0,
                tintFillOpacity: isDark
                    ? (highContrast ? 0.28 : 0.22)
                    : (highContrast ? 0.22 : 0.16),
                neutralFillOpacity: isDark
                    ? (highContrast ? 0.22 : 0.14)
                    : (highContrast ? 0.18 : 0.10),
                borderOpacity: highContrast ? 0.85 : 0.55,
                borderWidth: highContrast ? 1.5 : 1.0,
                swatchStrokeOpacity: highContrast ? 0.65 : 0.32,
                swatchStrokeWidth: highContrast ? 1.5 : 1.0,
                feedbackBorderOpacity: highContrast ? 0.90 : 0.75,
                feedbackBorderWidth: highContrast ? 1.75 : 1.5
            )
        }
        if highContrast {
            return PracticeBadgeChromeStyle(
                usesOpaqueBase: false,
                opaqueBaseWhite: opaqueBaseWhite,
                opaqueBaseOpacity: 0.0,
                tintFillOpacity: isDark ? 0.22 : 0.18,
                neutralFillOpacity: 0.16,
                borderOpacity: 0.78,
                borderWidth: 1.25,
                swatchStrokeOpacity: 0.55,
                swatchStrokeWidth: 1.5,
                feedbackBorderOpacity: 0.88,
                feedbackBorderWidth: 1.75
            )
        }
        return PracticeBadgeChromeStyle(
            usesOpaqueBase: false,
            opaqueBaseWhite: opaqueBaseWhite,
            opaqueBaseOpacity: 0.0,
            tintFillOpacity: 0.14,
            neutralFillOpacity: 0.08,
            borderOpacity: 0.32,
            borderWidth: 0.75,
            swatchStrokeOpacity: 0.15,
            swatchStrokeWidth: 0.8,
            feedbackBorderOpacity: 0.55,
            feedbackBorderWidth: 1.25
        )
    }

    public static func sparkline(
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> PracticeSparklineChromeStyle {
        switch (highContrast, reduceTransparency) {
        case (false, false):
            return PracticeSparklineChromeStyle(
                gridlineOpacity: 0.06,
                gridlineWidth: 0.5,
                lineStartOpacity: 0.45,
                lineWidth: 2.0,
                areaTopOpacity: 0.20,
                usesSecondaryMetadataInk: false
            )
        case (false, true):
            return PracticeSparklineChromeStyle(
                gridlineOpacity: 0.16,
                gridlineWidth: 0.75,
                lineStartOpacity: 0.65,
                lineWidth: 2.25,
                areaTopOpacity: 0.0,
                usesSecondaryMetadataInk: true
            )
        case (true, false):
            return PracticeSparklineChromeStyle(
                gridlineOpacity: 0.28,
                gridlineWidth: 1.0,
                lineStartOpacity: 0.85,
                lineWidth: 2.5,
                areaTopOpacity: 0.24,
                usesSecondaryMetadataInk: true
            )
        case (true, true):
            return PracticeSparklineChromeStyle(
                gridlineOpacity: 0.34,
                gridlineWidth: 1.0,
                lineStartOpacity: 0.92,
                lineWidth: 2.5,
                areaTopOpacity: 0.0,
                usesSecondaryMetadataInk: true
            )
        }
    }

    public static func allowsCommitRipple(
        reduceMotion: Bool,
        reduceTransparency: Bool
    ) -> Bool {
        !reduceMotion && !reduceTransparency
    }

    /// Adaptive surface chrome tokens for `HaloWheelStageSurface` (shared by
    /// Practice Arena and Settings → Apps & Profiles preview stage). Preserves
    /// the smoked linear gradient, overhead radial sheen, ambient profile tint
    /// glow, top-lit gradient hairline rim, and drop shadow when Reduce
    /// Transparency is off; switches to a flat opaque dark slate plate (aligned
    /// with `AppConstellationView.stageBackground`), zero sheen/glow/shadow,
    /// and a crisp solid border under Reduce Transparency.
    public struct WheelStageSurfaceStyle: Equatable, Sendable {
        public let usesFlatOpaquePlate: Bool
        public let plateRed: Double
        public let plateGreen: Double
        public let plateBlue: Double
        public let showsRadialSheen: Bool
        public let radialSheenOpacity: Double
        public let showsAmbientTintGlow: Bool
        public let ambientTintGlowOpacity: Double
        public let usesSolidBorder: Bool
        public let borderWidth: CGFloat
        public let borderOpacity: Double
        public let borderMidOpacity: Double
        public let borderBottomOpacity: Double
        public let borderUsesLightInk: Bool
        public let borderBottomUsesLightInk: Bool
        public let shadowOpacity: Double
        public let shadowRadius: CGFloat
        public let shadowY: CGFloat

        public init(
            usesFlatOpaquePlate: Bool,
            plateRed: Double,
            plateGreen: Double,
            plateBlue: Double,
            showsRadialSheen: Bool,
            radialSheenOpacity: Double,
            showsAmbientTintGlow: Bool,
            ambientTintGlowOpacity: Double,
            usesSolidBorder: Bool,
            borderWidth: CGFloat,
            borderOpacity: Double,
            borderMidOpacity: Double,
            borderBottomOpacity: Double,
            borderUsesLightInk: Bool,
            borderBottomUsesLightInk: Bool,
            shadowOpacity: Double,
            shadowRadius: CGFloat,
            shadowY: CGFloat
        ) {
            self.usesFlatOpaquePlate = usesFlatOpaquePlate
            self.plateRed = plateRed
            self.plateGreen = plateGreen
            self.plateBlue = plateBlue
            self.showsRadialSheen = showsRadialSheen
            self.radialSheenOpacity = radialSheenOpacity
            self.showsAmbientTintGlow = showsAmbientTintGlow
            self.ambientTintGlowOpacity = ambientTintGlowOpacity
            self.usesSolidBorder = usesSolidBorder
            self.borderWidth = borderWidth
            self.borderOpacity = borderOpacity
            self.borderMidOpacity = borderMidOpacity
            self.borderBottomOpacity = borderBottomOpacity
            self.borderUsesLightInk = borderUsesLightInk
            self.borderBottomUsesLightInk = borderBottomUsesLightInk
            self.shadowOpacity = shadowOpacity
            self.shadowRadius = shadowRadius
            self.shadowY = shadowY
        }
    }

    public static func wheelStageSurface(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> WheelStageSurfaceStyle {
        let plateRed = highContrast ? 0.11 : 0.14
        let plateGreen = highContrast ? 0.12 : 0.155
        let plateBlue = highContrast ? 0.15 : 0.19

        if reduceTransparency {
            let solidOpacity = isDark
                ? (highContrast ? 0.72 : 0.36)
                : (highContrast ? 0.68 : 0.32)
            return WheelStageSurfaceStyle(
                usesFlatOpaquePlate: true,
                plateRed: plateRed,
                plateGreen: plateGreen,
                plateBlue: plateBlue,
                showsRadialSheen: false,
                radialSheenOpacity: 0.0,
                showsAmbientTintGlow: false,
                ambientTintGlowOpacity: 0.0,
                usesSolidBorder: true,
                borderWidth: highContrast ? 1.5 : 1.25,
                borderOpacity: solidOpacity,
                borderMidOpacity: solidOpacity,
                borderBottomOpacity: solidOpacity,
                borderUsesLightInk: isDark,
                borderBottomUsesLightInk: isDark,
                shadowOpacity: 0.0,
                shadowRadius: 0.0,
                shadowY: 0.0
            )
        }

        if highContrast {
            return WheelStageSurfaceStyle(
                usesFlatOpaquePlate: false,
                plateRed: plateRed,
                plateGreen: plateGreen,
                plateBlue: plateBlue,
                showsRadialSheen: true,
                radialSheenOpacity: 0.075,
                showsAmbientTintGlow: true,
                ambientTintGlowOpacity: 0.14,
                usesSolidBorder: false,
                borderWidth: 1.5,
                borderOpacity: isDark ? 0.62 : 0.54,
                borderMidOpacity: isDark ? 0.44 : 0.38,
                borderBottomOpacity: isDark ? 0.40 : 0.48,
                borderUsesLightInk: true,
                borderBottomUsesLightInk: isDark,
                shadowOpacity: 0.14,
                shadowRadius: 10.0,
                shadowY: 4.0
            )
        }

        return WheelStageSurfaceStyle(
            usesFlatOpaquePlate: false,
            plateRed: plateRed,
            plateGreen: plateGreen,
            plateBlue: plateBlue,
            showsRadialSheen: true,
            radialSheenOpacity: 0.075,
            showsAmbientTintGlow: true,
            ambientTintGlowOpacity: 0.14,
            usesSolidBorder: false,
            borderWidth: 1.0,
            borderOpacity: 0.22,
            borderMidOpacity: 0.08,
            borderBottomOpacity: 0.22,
            borderUsesLightInk: true,
            borderBottomUsesLightInk: false,
            shadowOpacity: 0.14,
            shadowRadius: 10.0,
            shadowY: 4.0
        )
    }
}
