import CoreGraphics
import Foundation

/// Pure adaptive surface and border tokens for `ActionsTab` and
/// `ActionEditorSheet` across Light/Dark, standard/Increased Contrast, and
/// standard/Reduce Transparency appearances.
///
/// Preserves translucent standard-mode visuals unchanged while guaranteeing
/// opaque backgrounds and crisp `.strokeBorder` edge elevation under Reduce
/// Transparency and Increase Contrast.
public enum ActionsChromePolicy: Sendable {
    public struct Style: Equatable, Sendable {
        /// Adaptive opaque monochrome white component used behind RT cards,
        /// symbol tiles, and status pills (`0.16` dark, `0.12` HC dark, `1.0` light).
        public let opaqueBaseWhite: Double

        /// Grouped cards and action rows (`chipExplainer`, `rowBackground`, `rowStroke`).
        public let cardUsesOpaqueSurface: Bool
        public let cardBorderWidth: CGFloat
        public let cardBorderOpacity: Double

        /// Multi-line AppleScript `TextEditor` container in `ActionEditorSheet`.
        public let scriptEditorUsesOpaqueBackground: Bool
        public let scriptEditorBorderWidth: CGFloat
        public let scriptEditorBorderOpacity: Double

        /// Quick-pick SF Symbol tiles in `ActionEditorSheet.sfSymbolSection`.
        public let symbolTileUsesOpaqueBase: Bool
        public let symbolTileBorderWidth: CGFloat
        public let symbolTileSelectedBorderWidth: CGFloat
        public let symbolTileSelectedOverlayOpacity: Double
        public let symbolTileBorderOpacity: Double
        public let symbolTileSelectedBorderOpacity: Double

        /// Live Test feedback status pill in `ActionEditorSheet.testStatusPill`.
        public let testStatusPillUsesOpaqueBase: Bool
        public let testStatusPillOverlayOpacity: Double
        public let testStatusPillBorderWidth: CGFloat
        public let testStatusPillBorderOpacity: Double

        /// Circular preview rings inside `ActionsTab.chipPreview`.
        public let chipPreviewRingWidth: CGFloat
        public let chipPreviewRingOpacity: Double

        public init(
            opaqueBaseWhite: Double,
            cardUsesOpaqueSurface: Bool,
            cardBorderWidth: CGFloat,
            cardBorderOpacity: Double,
            scriptEditorUsesOpaqueBackground: Bool,
            scriptEditorBorderWidth: CGFloat,
            scriptEditorBorderOpacity: Double,
            symbolTileUsesOpaqueBase: Bool,
            symbolTileBorderWidth: CGFloat,
            symbolTileSelectedBorderWidth: CGFloat,
            symbolTileSelectedOverlayOpacity: Double,
            symbolTileBorderOpacity: Double,
            symbolTileSelectedBorderOpacity: Double,
            testStatusPillUsesOpaqueBase: Bool,
            testStatusPillOverlayOpacity: Double,
            testStatusPillBorderWidth: CGFloat,
            testStatusPillBorderOpacity: Double,
            chipPreviewRingWidth: CGFloat,
            chipPreviewRingOpacity: Double
        ) {
            self.opaqueBaseWhite = opaqueBaseWhite
            self.cardUsesOpaqueSurface = cardUsesOpaqueSurface
            self.cardBorderWidth = cardBorderWidth
            self.cardBorderOpacity = cardBorderOpacity
            self.scriptEditorUsesOpaqueBackground = scriptEditorUsesOpaqueBackground
            self.scriptEditorBorderWidth = scriptEditorBorderWidth
            self.scriptEditorBorderOpacity = scriptEditorBorderOpacity
            self.symbolTileUsesOpaqueBase = symbolTileUsesOpaqueBase
            self.symbolTileBorderWidth = symbolTileBorderWidth
            self.symbolTileSelectedBorderWidth = symbolTileSelectedBorderWidth
            self.symbolTileSelectedOverlayOpacity = symbolTileSelectedOverlayOpacity
            self.symbolTileBorderOpacity = symbolTileBorderOpacity
            self.symbolTileSelectedBorderOpacity = symbolTileSelectedBorderOpacity
            self.testStatusPillUsesOpaqueBase = testStatusPillUsesOpaqueBase
            self.testStatusPillOverlayOpacity = testStatusPillOverlayOpacity
            self.testStatusPillBorderWidth = testStatusPillBorderWidth
            self.testStatusPillBorderOpacity = testStatusPillBorderOpacity
            self.chipPreviewRingWidth = chipPreviewRingWidth
            self.chipPreviewRingOpacity = chipPreviewRingOpacity
        }
    }

    public static func style(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> Style {
        let opaqueBaseWhite = isDark ? (highContrast ? 0.12 : 0.16) : 1.0

        let cardBorderWidth: CGFloat
        let cardBorderOpacity: Double
        let scriptEditorBorderWidth: CGFloat
        let scriptEditorBorderOpacity: Double
        let symbolTileBorderWidth: CGFloat
        let symbolTileSelectedBorderWidth: CGFloat
        let symbolTileSelectedOverlayOpacity: Double
        let symbolTileBorderOpacity: Double
        let symbolTileSelectedBorderOpacity: Double
        let testStatusPillOverlayOpacity: Double
        let testStatusPillBorderWidth: CGFloat
        let testStatusPillBorderOpacity: Double
        let chipPreviewRingWidth: CGFloat
        let chipPreviewRingOpacity: Double

        switch (highContrast, reduceTransparency) {
        case (false, false):
            cardBorderWidth = 0.75
            cardBorderOpacity = isDark ? 0.12 : 0.085

            scriptEditorBorderWidth = 1.0
            scriptEditorBorderOpacity = isDark ? 0.12 : 0.085

            symbolTileBorderWidth = 0.75
            symbolTileSelectedBorderWidth = 1.25
            symbolTileSelectedOverlayOpacity = 0.14
            symbolTileBorderOpacity = isDark ? 0.12 : 0.085
            symbolTileSelectedBorderOpacity = 0.55

            testStatusPillOverlayOpacity = 0.12
            testStatusPillBorderWidth = 0.0
            testStatusPillBorderOpacity = 0.0

            chipPreviewRingWidth = 1.0
            chipPreviewRingOpacity = 0.35

        case (false, true):
            cardBorderWidth = 1.0
            cardBorderOpacity = isDark ? 0.28 : 0.22

            scriptEditorBorderWidth = 1.0
            scriptEditorBorderOpacity = isDark ? 0.30 : 0.26

            symbolTileBorderWidth = 1.0
            symbolTileSelectedBorderWidth = 1.5
            symbolTileSelectedOverlayOpacity = isDark ? 0.24 : 0.18
            symbolTileBorderOpacity = isDark ? 0.30 : 0.24
            symbolTileSelectedBorderOpacity = 0.75

            testStatusPillOverlayOpacity = isDark ? 0.22 : 0.16
            testStatusPillBorderWidth = 1.0
            testStatusPillBorderOpacity = isDark ? 0.50 : 0.45

            chipPreviewRingWidth = 1.25
            chipPreviewRingOpacity = 0.60

        case (true, false):
            cardBorderWidth = 1.25
            cardBorderOpacity = isDark ? 0.48 : 0.42

            scriptEditorBorderWidth = 1.5
            scriptEditorBorderOpacity = isDark ? 0.48 : 0.42

            symbolTileBorderWidth = 1.25
            symbolTileSelectedBorderWidth = 1.75
            symbolTileSelectedOverlayOpacity = 0.22
            symbolTileBorderOpacity = isDark ? 0.48 : 0.42
            symbolTileSelectedBorderOpacity = 0.90

            testStatusPillOverlayOpacity = 0.18
            testStatusPillBorderWidth = 1.25
            testStatusPillBorderOpacity = 0.68

            chipPreviewRingWidth = 1.5
            chipPreviewRingOpacity = 0.78

        case (true, true):
            cardBorderWidth = 1.5
            cardBorderOpacity = isDark ? 0.58 : 0.50

            scriptEditorBorderWidth = 1.5
            scriptEditorBorderOpacity = isDark ? 0.58 : 0.50

            symbolTileBorderWidth = 1.5
            symbolTileSelectedBorderWidth = 2.0
            symbolTileSelectedOverlayOpacity = isDark ? 0.30 : 0.24
            symbolTileBorderOpacity = isDark ? 0.58 : 0.50
            symbolTileSelectedBorderOpacity = 1.0

            testStatusPillOverlayOpacity = isDark ? 0.28 : 0.22
            testStatusPillBorderWidth = 1.5
            testStatusPillBorderOpacity = 0.80

            chipPreviewRingWidth = 1.75
            chipPreviewRingOpacity = 0.90
        }

        return Style(
            opaqueBaseWhite: opaqueBaseWhite,
            cardUsesOpaqueSurface: reduceTransparency,
            cardBorderWidth: cardBorderWidth,
            cardBorderOpacity: cardBorderOpacity,
            scriptEditorUsesOpaqueBackground: reduceTransparency,
            scriptEditorBorderWidth: scriptEditorBorderWidth,
            scriptEditorBorderOpacity: scriptEditorBorderOpacity,
            symbolTileUsesOpaqueBase: reduceTransparency,
            symbolTileBorderWidth: symbolTileBorderWidth,
            symbolTileSelectedBorderWidth: symbolTileSelectedBorderWidth,
            symbolTileSelectedOverlayOpacity: symbolTileSelectedOverlayOpacity,
            symbolTileBorderOpacity: symbolTileBorderOpacity,
            symbolTileSelectedBorderOpacity: symbolTileSelectedBorderOpacity,
            testStatusPillUsesOpaqueBase: reduceTransparency,
            testStatusPillOverlayOpacity: testStatusPillOverlayOpacity,
            testStatusPillBorderWidth: testStatusPillBorderWidth,
            testStatusPillBorderOpacity: testStatusPillBorderOpacity,
            chipPreviewRingWidth: chipPreviewRingWidth,
            chipPreviewRingOpacity: chipPreviewRingOpacity
        )
    }
}
