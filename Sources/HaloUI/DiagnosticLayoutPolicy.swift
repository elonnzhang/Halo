import CoreGraphics
import Foundation

/// Pure responsive-layout thresholds for `DiagnosticViewerSheet`'s Insights
/// summary card and Activity Log footer bar.
///
/// The SwiftUI sheet pairs `ViewThatFits(in: .horizontal)` with these
/// constraints so single-row layouts never win by squashing the active scene
/// name or crowding status/action controls, falling back cleanly to compact
/// two-row layouts at narrow widths or under wider localizations.
public enum DiagnosticSummaryLayoutPolicy: Sendable {
    /// Minimum card inner width required for the 5-column Insights summary card
    /// (Active scene, Ranking, 7-Day Activations, Tracked Apps, actions) to
    /// fit cleanly on one row without wrapping metric titles.
    public static let singleRowSummaryMinInnerWidth: CGFloat = 620

    /// Minimum footer inner width required for the Activity Log footer bar to
    /// fit on one row when both a filtered count summary and an error badge
    /// are visible alongside `halo.log` and the trailing action buttons.
    public static let singleRowLogFooterMinInnerWidth: CGFloat = 600

    /// Minimum horizontal width reserved for the active scene name inside the
    /// wide single-row summary candidate so `ViewThatFits` cannot select the
    /// single-row layout by compressing a scene name into a stub.
    public static let singleRowSummaryMinSceneNameWidth: CGFloat = 60

    private static let singleRowSummaryPrimaryOnlyMinInnerWidth: CGFloat = 520
    private static let singleRowLogFooterUnfilteredMinInnerWidth: CGFloat = 520
    private static let singleRowLogFooterPartialMetaMinInnerWidth: CGFloat = 565

    /// Returns `true` when the Insights summary card should use the compact
    /// two-row layout for `availableWidth`.
    ///
    /// Non-finite or non-positive widths safely fall back to compact (`true`).
    public static func usesCompactSummaryLayout(
        availableWidth: CGFloat,
        hasSecondaryMetric: Bool = true
    ) -> Bool {
        guard availableWidth.isFinite, availableWidth > 0 else {
            return true
        }
        let threshold: CGFloat = hasSecondaryMetric
            ? singleRowSummaryMinInnerWidth
            : singleRowSummaryPrimaryOnlyMinInnerWidth
        return availableWidth < threshold
    }

    /// Returns `true` when the Activity Log footer bar should stack metadata
    /// above trailing actions for `availableWidth`.
    ///
    /// Non-finite or non-positive widths safely fall back to compact (`true`).
    public static func usesCompactLogFooterLayout(
        availableWidth: CGFloat,
        hasErrorBadge: Bool,
        isFiltered: Bool
    ) -> Bool {
        guard availableWidth.isFinite, availableWidth > 0 else {
            return true
        }
        let threshold: CGFloat
        if hasErrorBadge && isFiltered {
            threshold = singleRowLogFooterMinInnerWidth
        } else if hasErrorBadge || isFiltered {
            threshold = singleRowLogFooterPartialMetaMinInnerWidth
        } else {
            threshold = singleRowLogFooterUnfilteredMinInnerWidth
        }
        return availableWidth < threshold
    }
}

/// Pure concurrency and foreground-initiation guards for `DiagnosticViewerSheet`
/// exports (full diagnostic log export and anonymized debug snapshot export).
public enum DiagnosticExportConcurrencyPolicy: Sendable {
    public static func isAnyExportBusy(
        isLogExporting: Bool,
        isSnapshotExporting: Bool
    ) -> Bool {
        isLogExporting || isSnapshotExporting
    }

    public static func canInitiateFullLogExport(
        isWindowOpen: Bool,
        isSheetVisible: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasActiveModalWindow: Bool,
        isPresentingSavePanel: Bool,
        isLogExporting: Bool,
        isSnapshotExporting: Bool,
        isConfirmingClearUsage: Bool
    ) -> Bool {
        isWindowOpen
            && isSheetVisible
            && !isMiniaturized
            && !isSystemSuspended
            && !hasActiveModalWindow
            && !isPresentingSavePanel
            && !isAnyExportBusy(
                isLogExporting: isLogExporting,
                isSnapshotExporting: isSnapshotExporting
            )
            && !isConfirmingClearUsage
    }

    public static func canInitiateSnapshotExport(
        isWindowOpen: Bool,
        isSheetVisible: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasActiveModalWindow: Bool,
        isPresentingSavePanel: Bool,
        isLogExporting: Bool,
        isSnapshotExporting: Bool,
        isConfirmingClearUsage: Bool
    ) -> Bool {
        canInitiateFullLogExport(
            isWindowOpen: isWindowOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            hasActiveModalWindow: hasActiveModalWindow,
            isPresentingSavePanel: isPresentingSavePanel,
            isLogExporting: isLogExporting,
            isSnapshotExporting: isSnapshotExporting,
            isConfirmingClearUsage: isConfirmingClearUsage
        )
    }
}

/// Pure adaptive surface and border tokens for `DiagnosticViewerSheet` across
/// Light/Dark, standard/Increased Contrast, and standard/Reduce Transparency
/// appearances.
///
/// Preserves translucent standard-mode visuals unchanged while guaranteeing
/// genuinely opaque surfaces and crisp `.strokeBorder` edge elevation under
/// Reduce Transparency and Increase Contrast.
public enum DiagnosticChromePolicy: Sendable {
    public struct Style: Equatable, Sendable {
        /// Adaptive opaque monochrome white component used behind RT badges,
        /// capsules, and tracks (`0.16` dark, `0.12` HC dark, `1.0` light).
        public let opaqueBaseWhite: Double

        /// Opacity applied to `Color(nsColor: .textBackgroundColor)` behind the
        /// Activity Log scroll canvas (`0.55` standard, `1.0` RT).
        public let logCanvasOpacity: Double

        /// Whether the log search field uses an opaque system control
        /// background (`true` under Reduce Transparency).
        public let searchFieldUsesOpaqueControlBackground: Bool
        public let searchFieldBorderWidth: CGFloat
        public let searchFieldBorderOpacity: Double

        /// Neutral capsules (`modeBadge` and `runnerUpsSection` count pill).
        public let neutralCapsuleUsesOpaqueBase: Bool
        public let neutralCapsuleFillOpacity: Double
        public let neutralCapsuleBorderWidth: CGFloat
        public let neutralCapsuleBorderOpacity: Double

        /// Tinted status badges (`sourceBadge` and inactive `errorBadge`).
        public let tintedBadgeUsesOpaqueBase: Bool
        public let tintedBadgeBorderWidth: CGFloat
        public let tintedBadgeBorderOpacity: Double
        public let tintedBadgeOverlayOpacity: Double

        /// Activity Log error-row highlight (`logRow`).
        public let errorRowUsesOpaqueBase: Bool
        public let errorRowTintOpacity: Double
        public let errorRowBorderWidth: CGFloat
        public let errorRowBorderOpacity: Double

        /// Insights activation bar track & foreground bar (`activationBar`).
        public let activationTrackOpacity: Double
        public let activationTrackBorderWidth: CGFloat
        public let activationTrackBorderOpacity: Double
        public let activationBarOpacity: Double

        public init(
            opaqueBaseWhite: Double,
            logCanvasOpacity: Double,
            searchFieldUsesOpaqueControlBackground: Bool,
            searchFieldBorderWidth: CGFloat,
            searchFieldBorderOpacity: Double,
            neutralCapsuleUsesOpaqueBase: Bool,
            neutralCapsuleFillOpacity: Double,
            neutralCapsuleBorderWidth: CGFloat,
            neutralCapsuleBorderOpacity: Double,
            tintedBadgeUsesOpaqueBase: Bool,
            tintedBadgeBorderWidth: CGFloat,
            tintedBadgeBorderOpacity: Double,
            tintedBadgeOverlayOpacity: Double,
            errorRowUsesOpaqueBase: Bool,
            errorRowTintOpacity: Double,
            errorRowBorderWidth: CGFloat,
            errorRowBorderOpacity: Double,
            activationTrackOpacity: Double,
            activationTrackBorderWidth: CGFloat,
            activationTrackBorderOpacity: Double,
            activationBarOpacity: Double
        ) {
            self.opaqueBaseWhite = opaqueBaseWhite
            self.logCanvasOpacity = logCanvasOpacity
            self.searchFieldUsesOpaqueControlBackground = searchFieldUsesOpaqueControlBackground
            self.searchFieldBorderWidth = searchFieldBorderWidth
            self.searchFieldBorderOpacity = searchFieldBorderOpacity
            self.neutralCapsuleUsesOpaqueBase = neutralCapsuleUsesOpaqueBase
            self.neutralCapsuleFillOpacity = neutralCapsuleFillOpacity
            self.neutralCapsuleBorderWidth = neutralCapsuleBorderWidth
            self.neutralCapsuleBorderOpacity = neutralCapsuleBorderOpacity
            self.tintedBadgeUsesOpaqueBase = tintedBadgeUsesOpaqueBase
            self.tintedBadgeBorderWidth = tintedBadgeBorderWidth
            self.tintedBadgeBorderOpacity = tintedBadgeBorderOpacity
            self.tintedBadgeOverlayOpacity = tintedBadgeOverlayOpacity
            self.errorRowUsesOpaqueBase = errorRowUsesOpaqueBase
            self.errorRowTintOpacity = errorRowTintOpacity
            self.errorRowBorderWidth = errorRowBorderWidth
            self.errorRowBorderOpacity = errorRowBorderOpacity
            self.activationTrackOpacity = activationTrackOpacity
            self.activationTrackBorderWidth = activationTrackBorderWidth
            self.activationTrackBorderOpacity = activationTrackBorderOpacity
            self.activationBarOpacity = activationBarOpacity
        }
    }

    public static func style(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> Style {
        let opaqueBaseWhite = isDark ? (highContrast ? 0.12 : 0.16) : 1.0
        let logCanvasOpacity = reduceTransparency ? 1.0 : 0.55

        let searchFieldBorderWidth: CGFloat
        let searchFieldBorderOpacity: Double
        let neutralCapsuleFillOpacity: Double
        let neutralCapsuleBorderWidth: CGFloat
        let neutralCapsuleBorderOpacity: Double
        let tintedBadgeBorderWidth: CGFloat
        let tintedBadgeBorderOpacity: Double
        let tintedBadgeOverlayOpacity: Double
        let errorRowTintOpacity: Double
        let errorRowBorderWidth: CGFloat
        let errorRowBorderOpacity: Double
        let activationTrackOpacity: Double
        let activationTrackBorderWidth: CGFloat
        let activationTrackBorderOpacity: Double
        let activationBarOpacity: Double

        switch (highContrast, reduceTransparency) {
        case (false, false):
            searchFieldBorderWidth = 0.75
            searchFieldBorderOpacity = 0.09

            neutralCapsuleFillOpacity = 0.08
            neutralCapsuleBorderWidth = 0.0
            neutralCapsuleBorderOpacity = 0.0

            tintedBadgeBorderWidth = 0.0
            tintedBadgeBorderOpacity = 0.0
            tintedBadgeOverlayOpacity = 0.14

            errorRowTintOpacity = 0.08
            errorRowBorderWidth = 0.0
            errorRowBorderOpacity = 0.0

            activationTrackOpacity = 0.08
            activationTrackBorderWidth = 0.0
            activationTrackBorderOpacity = 0.0
            activationBarOpacity = 0.75

        case (false, true):
            searchFieldBorderWidth = 1.0
            searchFieldBorderOpacity = isDark ? 0.30 : 0.26

            neutralCapsuleFillOpacity = isDark ? 0.10 : 0.06
            neutralCapsuleBorderWidth = 1.0
            neutralCapsuleBorderOpacity = isDark ? 0.28 : 0.22

            tintedBadgeBorderWidth = 1.0
            tintedBadgeBorderOpacity = isDark ? 0.45 : 0.40
            tintedBadgeOverlayOpacity = isDark ? 0.22 : 0.16

            errorRowTintOpacity = isDark ? 0.18 : 0.12
            errorRowBorderWidth = 0.75
            errorRowBorderOpacity = isDark ? 0.42 : 0.34

            activationTrackOpacity = 0.20
            activationTrackBorderWidth = 0.5
            activationTrackBorderOpacity = isDark ? 0.30 : 0.24
            activationBarOpacity = 0.95

        case (true, false):
            searchFieldBorderWidth = 1.25
            searchFieldBorderOpacity = isDark ? 0.55 : 0.48

            neutralCapsuleFillOpacity = isDark ? 0.14 : 0.10
            neutralCapsuleBorderWidth = 1.0
            neutralCapsuleBorderOpacity = isDark ? 0.50 : 0.44

            tintedBadgeBorderWidth = 1.0
            tintedBadgeBorderOpacity = 0.65
            tintedBadgeOverlayOpacity = isDark ? 0.20 : 0.16

            errorRowTintOpacity = isDark ? 0.18 : 0.14
            errorRowBorderWidth = 1.0
            errorRowBorderOpacity = isDark ? 0.65 : 0.55

            activationTrackOpacity = 0.28
            activationTrackBorderWidth = 0.75
            activationTrackBorderOpacity = isDark ? 0.50 : 0.44
            activationBarOpacity = 1.0

        case (true, true):
            searchFieldBorderWidth = 1.5
            searchFieldBorderOpacity = isDark ? 0.62 : 0.56

            neutralCapsuleFillOpacity = isDark ? 0.16 : 0.10
            neutralCapsuleBorderWidth = 1.25
            neutralCapsuleBorderOpacity = isDark ? 0.60 : 0.52

            tintedBadgeBorderWidth = 1.25
            tintedBadgeBorderOpacity = 0.78
            tintedBadgeOverlayOpacity = isDark ? 0.26 : 0.20

            errorRowTintOpacity = isDark ? 0.24 : 0.16
            errorRowBorderWidth = 1.25
            errorRowBorderOpacity = isDark ? 0.78 : 0.68

            activationTrackOpacity = 0.34
            activationTrackBorderWidth = 1.0
            activationTrackBorderOpacity = isDark ? 0.60 : 0.52
            activationBarOpacity = 1.0
        }

        return Style(
            opaqueBaseWhite: opaqueBaseWhite,
            logCanvasOpacity: logCanvasOpacity,
            searchFieldUsesOpaqueControlBackground: reduceTransparency,
            searchFieldBorderWidth: searchFieldBorderWidth,
            searchFieldBorderOpacity: searchFieldBorderOpacity,
            neutralCapsuleUsesOpaqueBase: reduceTransparency,
            neutralCapsuleFillOpacity: neutralCapsuleFillOpacity,
            neutralCapsuleBorderWidth: neutralCapsuleBorderWidth,
            neutralCapsuleBorderOpacity: neutralCapsuleBorderOpacity,
            tintedBadgeUsesOpaqueBase: reduceTransparency,
            tintedBadgeBorderWidth: tintedBadgeBorderWidth,
            tintedBadgeBorderOpacity: tintedBadgeBorderOpacity,
            tintedBadgeOverlayOpacity: tintedBadgeOverlayOpacity,
            errorRowUsesOpaqueBase: reduceTransparency,
            errorRowTintOpacity: errorRowTintOpacity,
            errorRowBorderWidth: errorRowBorderWidth,
            errorRowBorderOpacity: errorRowBorderOpacity,
            activationTrackOpacity: activationTrackOpacity,
            activationTrackBorderWidth: activationTrackBorderWidth,
            activationTrackBorderOpacity: activationTrackBorderOpacity,
            activationBarOpacity: activationBarOpacity
        )
    }
}
