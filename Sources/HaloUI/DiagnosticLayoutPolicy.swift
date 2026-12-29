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
