import CoreGraphics
import Foundation

/// Pure adaptive surface, border, and guide-line tokens for Halo Studio's
/// `StudioInspector` (Theme Forge mood pills, forge swatches, shape/backdrop
/// selector tiles, missing-image placeholder) and `StudioHandles` contour
/// editing canvas across Light/Dark, standard/Increased Contrast, and
/// standard/Reduce Transparency appearances.
///
/// Preserves standard translucent visuals unchanged while guaranteeing
/// genuinely opaque surfaces under Reduce Transparency and crisp `.strokeBorder`
/// and guide-line legibility under Reduce Transparency and Increase Contrast.
public struct StudioInspectorChromePolicy: Equatable, Sendable {
    /// Tokens for Theme Forge mood buttons and preset color swatches.
    public struct MoodPillChrome: Equatable, Sendable {
        public let usesOpaqueBase: Bool
        public let opaqueBaseWhite: Double
        public let unselectedFillOverlayOpacity: Double
        public let selectedFillOpacity: Double
        public let unselectedBorderWidth: CGFloat
        public let unselectedBorderOpacity: Double
        public let selectedBorderWidth: CGFloat
        public let selectedBorderOpacity: Double
        public let swatchUsesOpaqueBase: Bool
        public let swatchBorderWidth: CGFloat
        public let swatchBorderOpacity: Double

        public init(
            usesOpaqueBase: Bool,
            opaqueBaseWhite: Double,
            unselectedFillOverlayOpacity: Double,
            selectedFillOpacity: Double,
            unselectedBorderWidth: CGFloat,
            unselectedBorderOpacity: Double,
            selectedBorderWidth: CGFloat,
            selectedBorderOpacity: Double,
            swatchUsesOpaqueBase: Bool,
            swatchBorderWidth: CGFloat,
            swatchBorderOpacity: Double
        ) {
            self.usesOpaqueBase = usesOpaqueBase
            self.opaqueBaseWhite = opaqueBaseWhite
            self.unselectedFillOverlayOpacity = unselectedFillOverlayOpacity
            self.selectedFillOpacity = selectedFillOpacity
            self.unselectedBorderWidth = unselectedBorderWidth
            self.unselectedBorderOpacity = unselectedBorderOpacity
            self.selectedBorderWidth = selectedBorderWidth
            self.selectedBorderOpacity = selectedBorderOpacity
            self.swatchUsesOpaqueBase = swatchUsesOpaqueBase
            self.swatchBorderWidth = swatchBorderWidth
            self.swatchBorderOpacity = swatchBorderOpacity
        }
    }

    /// Tokens for preset/shape/backdrop `tile(...)` thumbnails and the
    /// missing-image backdrop placeholder.
    public struct SelectorTileChrome: Equatable, Sendable {
        public let usesOpaqueBase: Bool
        public let opaqueBaseWhite: Double
        public let backgroundFillOpacity: Double
        public let missingImageBaseWhite: Double
        public let missingImageFillOpacity: Double
        public let unselectedBorderWidth: CGFloat
        public let unselectedBorderOpacity: Double
        public let selectedBorderWidth: CGFloat
        public let selectedBorderOpacity: Double

        public init(
            usesOpaqueBase: Bool,
            opaqueBaseWhite: Double,
            backgroundFillOpacity: Double,
            missingImageBaseWhite: Double,
            missingImageFillOpacity: Double,
            unselectedBorderWidth: CGFloat,
            unselectedBorderOpacity: Double,
            selectedBorderWidth: CGFloat,
            selectedBorderOpacity: Double
        ) {
            self.usesOpaqueBase = usesOpaqueBase
            self.opaqueBaseWhite = opaqueBaseWhite
            self.backgroundFillOpacity = backgroundFillOpacity
            self.missingImageBaseWhite = missingImageBaseWhite
            self.missingImageFillOpacity = missingImageFillOpacity
            self.unselectedBorderWidth = unselectedBorderWidth
            self.unselectedBorderOpacity = unselectedBorderOpacity
            self.selectedBorderWidth = selectedBorderWidth
            self.selectedBorderOpacity = selectedBorderOpacity
        }
    }

    /// Tokens for `StudioHandles`' interactive contour editing canvas, outer
    /// border, and handle guide lines.
    public struct ContourCanvasChrome: Equatable, Sendable {
        public let usesOpaqueBase: Bool
        public let opaqueBaseWhite: Double
        public let translucentFillOpacity: Double
        public let borderWidth: CGFloat
        public let borderOpacity: Double
        public let guideLineOpacity: Double
        public let guideLineWidth: CGFloat

        public init(
            usesOpaqueBase: Bool,
            opaqueBaseWhite: Double,
            translucentFillOpacity: Double,
            borderWidth: CGFloat,
            borderOpacity: Double,
            guideLineOpacity: Double,
            guideLineWidth: CGFloat
        ) {
            self.usesOpaqueBase = usesOpaqueBase
            self.opaqueBaseWhite = opaqueBaseWhite
            self.translucentFillOpacity = translucentFillOpacity
            self.borderWidth = borderWidth
            self.borderOpacity = borderOpacity
            self.guideLineOpacity = guideLineOpacity
            self.guideLineWidth = guideLineWidth
        }
    }

    /// Fill tokens for the Backdrop `.dim` selector thumbnail so its white
    /// `moon.fill` glyph meets WCAG-AAA contrast across Light/Dark,
    /// standard/Increased Contrast, and standard/Reduce Transparency modes
    /// while still darkening smoothly across the Dimming slider range (`0...0.85`).
    public struct DimBackdropPreviewStyle: Equatable, Sendable {
        public let usesOpaquePlate: Bool
        public let plateWhite: Double
        /// Translucent black scrim opacity when `usesOpaquePlate == false`.
        /// Set to `1.0` (unused by the opaque plate path) when `usesOpaquePlate == true`.
        public let scrimOpacity: Double

        public init(usesOpaquePlate: Bool, plateWhite: Double, scrimOpacity: Double) {
            self.usesOpaquePlate = usesOpaquePlate
            self.plateWhite = plateWhite
            self.scrimOpacity = scrimOpacity
        }
    }

    public static func dimBackdropPreview(
        dim: Double,
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> DimBackdropPreviewStyle {
        let safeDim = dim.isFinite ? min(max(dim, 0.0), 0.85) : 0.25
        let t = safeDim / 0.85
        if reduceTransparency {
            let plateWhite = highContrast
                ? (0.22 - 0.19 * t)
                : (0.28 - 0.24 * t)
            return DimBackdropPreviewStyle(
                usesOpaquePlate: true,
                plateWhite: plateWhite,
                scrimOpacity: 1.0
            )
        }
        let scrimOpacity = highContrast
            ? (0.72 + 0.24 * t)
            : (0.62 + 0.30 * t)
        return DimBackdropPreviewStyle(
            usesOpaquePlate: false,
            plateWhite: 0.0,
            scrimOpacity: scrimOpacity
        )
    }

    public let moodPill: MoodPillChrome
    public let selectorTile: SelectorTileChrome
    public let contourCanvas: ContourCanvasChrome

    public init(
        moodPill: MoodPillChrome,
        selectorTile: SelectorTileChrome,
        contourCanvas: ContourCanvasChrome
    ) {
        self.moodPill = moodPill
        self.selectorTile = selectorTile
        self.contourCanvas = contourCanvas
    }

    public static func resolve(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> StudioInspectorChromePolicy {
        let moodBaseWhite = isDark ? (highContrast ? 0.12 : 0.16) : 1.0
        let tileBaseWhite = isDark ? (highContrast ? 0.08 : 0.10) : (highContrast ? 0.90 : 0.92)
        let missingBaseWhite = isDark ? (highContrast ? 0.12 : 0.14) : (highContrast ? 0.85 : 0.88)
        let canvasBaseWhite = isDark ? (highContrast ? 0.08 : 0.10) : (highContrast ? 0.90 : 0.93)

        let moodPill: MoodPillChrome
        let selectorTile: SelectorTileChrome
        let contourCanvas: ContourCanvasChrome

        switch (highContrast, reduceTransparency) {
        case (false, false):
            moodPill = MoodPillChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: moodBaseWhite,
                unselectedFillOverlayOpacity: 0.0,
                selectedFillOpacity: 0.18,
                unselectedBorderWidth: 0.75,
                unselectedBorderOpacity: isDark ? 0.12 : 0.085,
                selectedBorderWidth: 1.0,
                selectedBorderOpacity: 0.55,
                swatchUsesOpaqueBase: false,
                swatchBorderWidth: 0.75,
                swatchBorderOpacity: 0.32
            )
            selectorTile = SelectorTileChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: tileBaseWhite,
                backgroundFillOpacity: 0.12,
                missingImageBaseWhite: missingBaseWhite,
                missingImageFillOpacity: 0.16,
                unselectedBorderWidth: 0.75,
                unselectedBorderOpacity: isDark ? 0.12 : 0.085,
                selectedBorderWidth: 2.0,
                selectedBorderOpacity: 1.0
            )
            contourCanvas = ContourCanvasChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: canvasBaseWhite,
                translucentFillOpacity: 0.10,
                borderWidth: 0.0,
                borderOpacity: 0.0,
                guideLineOpacity: 0.35,
                guideLineWidth: 1.0
            )

        case (false, true):
            moodPill = MoodPillChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: moodBaseWhite,
                unselectedFillOverlayOpacity: isDark ? 0.06 : 0.04,
                selectedFillOpacity: isDark ? 0.26 : 0.20,
                unselectedBorderWidth: 1.0,
                unselectedBorderOpacity: isDark ? 0.30 : 0.24,
                selectedBorderWidth: 1.5,
                selectedBorderOpacity: 0.80,
                swatchUsesOpaqueBase: true,
                swatchBorderWidth: 1.0,
                swatchBorderOpacity: isDark ? 0.52 : 0.45
            )
            selectorTile = SelectorTileChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: tileBaseWhite,
                backgroundFillOpacity: 0.12,
                missingImageBaseWhite: missingBaseWhite,
                missingImageFillOpacity: 0.16,
                unselectedBorderWidth: 1.0,
                unselectedBorderOpacity: isDark ? 0.34 : 0.28,
                selectedBorderWidth: 2.0,
                selectedBorderOpacity: 1.0
            )
            contourCanvas = ContourCanvasChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: canvasBaseWhite,
                translucentFillOpacity: 0.10,
                borderWidth: 1.0,
                borderOpacity: isDark ? 0.34 : 0.28,
                guideLineOpacity: isDark ? 0.52 : 0.55,
                guideLineWidth: 1.0
            )

        case (true, false):
            moodPill = MoodPillChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: moodBaseWhite,
                unselectedFillOverlayOpacity: 0.0,
                selectedFillOpacity: 0.28,
                unselectedBorderWidth: 1.25,
                unselectedBorderOpacity: isDark ? 0.50 : 0.44,
                selectedBorderWidth: 1.5,
                selectedBorderOpacity: 1.0,
                swatchUsesOpaqueBase: false,
                swatchBorderWidth: 1.25,
                swatchBorderOpacity: isDark ? 0.75 : 0.65
            )
            selectorTile = SelectorTileChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: tileBaseWhite,
                backgroundFillOpacity: 0.12,
                missingImageBaseWhite: missingBaseWhite,
                missingImageFillOpacity: 0.16,
                unselectedBorderWidth: 1.25,
                unselectedBorderOpacity: isDark ? 0.60 : 0.48,
                selectedBorderWidth: 2.0,
                selectedBorderOpacity: 1.0
            )
            contourCanvas = ContourCanvasChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: canvasBaseWhite,
                translucentFillOpacity: 0.10,
                borderWidth: 1.25,
                borderOpacity: isDark ? 0.60 : 0.50,
                guideLineOpacity: isDark ? 0.68 : 0.72,
                guideLineWidth: 1.25
            )

        case (true, true):
            moodPill = MoodPillChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: moodBaseWhite,
                unselectedFillOverlayOpacity: isDark ? 0.08 : 0.05,
                selectedFillOpacity: isDark ? 0.36 : 0.32,
                unselectedBorderWidth: 1.5,
                unselectedBorderOpacity: isDark ? 0.60 : 0.52,
                selectedBorderWidth: 2.0,
                selectedBorderOpacity: 1.0,
                swatchUsesOpaqueBase: true,
                swatchBorderWidth: 1.5,
                swatchBorderOpacity: isDark ? 0.85 : 0.78
            )
            selectorTile = SelectorTileChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: tileBaseWhite,
                backgroundFillOpacity: 0.12,
                missingImageBaseWhite: missingBaseWhite,
                missingImageFillOpacity: 0.16,
                unselectedBorderWidth: 1.5,
                unselectedBorderOpacity: isDark ? 0.72 : 0.60,
                selectedBorderWidth: 2.5,
                selectedBorderOpacity: 1.0
            )
            contourCanvas = ContourCanvasChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: canvasBaseWhite,
                translucentFillOpacity: 0.10,
                borderWidth: 1.25,
                borderOpacity: isDark ? 0.72 : 0.62,
                guideLineOpacity: isDark ? 0.78 : 0.82,
                guideLineWidth: 1.5
            )
        }

        return StudioInspectorChromePolicy(
            moodPill: moodPill,
            selectorTile: selectorTile,
            contourCanvas: contourCanvas
        )
    }
}
