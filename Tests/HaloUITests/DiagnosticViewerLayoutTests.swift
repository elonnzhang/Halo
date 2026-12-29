import XCTest
@testable import HaloCore
@testable import HaloUI

final class DiagnosticViewerLayoutTests: XCTestCase {
    func testSummaryLayoutPolicyThresholdsAndFallbacks() {
        // Default (with secondary metric): compact at 560 pt inner width, single-row at >= 620 pt.
        XCTAssertTrue(DiagnosticSummaryLayoutPolicy.usesCompactSummaryLayout(availableWidth: 560))
        XCTAssertTrue(
            DiagnosticSummaryLayoutPolicy.usesCompactSummaryLayout(
                availableWidth: DiagnosticSummaryLayoutPolicy.singleRowSummaryMinInnerWidth - 0.5
            )
        )
        XCTAssertFalse(
            DiagnosticSummaryLayoutPolicy.usesCompactSummaryLayout(
                availableWidth: DiagnosticSummaryLayoutPolicy.singleRowSummaryMinInnerWidth
            )
        )
        XCTAssertFalse(DiagnosticSummaryLayoutPolicy.usesCompactSummaryLayout(availableWidth: 720))

        // Primary metric only (hasSecondaryMetric: false): lower 520 pt threshold.
        XCTAssertTrue(
            DiagnosticSummaryLayoutPolicy.usesCompactSummaryLayout(
                availableWidth: 519.5,
                hasSecondaryMetric: false
            )
        )
        XCTAssertFalse(
            DiagnosticSummaryLayoutPolicy.usesCompactSummaryLayout(
                availableWidth: 520,
                hasSecondaryMetric: false
            )
        )
        XCTAssertFalse(
            DiagnosticSummaryLayoutPolicy.usesCompactSummaryLayout(
                availableWidth: 560,
                hasSecondaryMetric: false
            )
        )

        // Safe compact fallback for non-positive and non-finite inputs.
        for invalidWidth: CGFloat in [0, -1, -500, .nan, .infinity, -.infinity] {
            XCTAssertTrue(
                DiagnosticSummaryLayoutPolicy.usesCompactSummaryLayout(availableWidth: invalidWidth),
                "Expected compact fallback for width=\(invalidWidth)"
            )
            XCTAssertTrue(
                DiagnosticSummaryLayoutPolicy.usesCompactSummaryLayout(
                    availableWidth: invalidWidth,
                    hasSecondaryMetric: false
                ),
                "Expected compact fallback for primary-only width=\(invalidWidth)"
            )
        }

        // Minimum scene name width constant stays positive and sensible.
        XCTAssertEqual(DiagnosticSummaryLayoutPolicy.singleRowSummaryMinSceneNameWidth, 60)
    }

    func testLogFooterLayoutPolicyThresholdsAndFallbacks() {
        // Unfiltered + no error badge fits single-row comfortably at 592 pt (threshold 520 pt).
        XCTAssertFalse(
            DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                availableWidth: 592,
                hasErrorBadge: false,
                isFiltered: false
            )
        )
        XCTAssertFalse(
            DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                availableWidth: 520,
                hasErrorBadge: false,
                isFiltered: false
            )
        )
        XCTAssertTrue(
            DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                availableWidth: 519.5,
                hasErrorBadge: false,
                isFiltered: false
            )
        )

        // Filtered-only or error-badge-only switches at 565 pt.
        XCTAssertTrue(
            DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                availableWidth: 564.5,
                hasErrorBadge: true,
                isFiltered: false
            )
        )
        XCTAssertFalse(
            DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                availableWidth: 565,
                hasErrorBadge: true,
                isFiltered: false
            )
        )
        XCTAssertTrue(
            DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                availableWidth: 564.5,
                hasErrorBadge: false,
                isFiltered: true
            )
        )
        XCTAssertFalse(
            DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                availableWidth: 565,
                hasErrorBadge: false,
                isFiltered: true
            )
        )

        // Both filtered AND error badge triggers compact 2-row at 592 pt, single-row at >= 600 pt.
        XCTAssertTrue(
            DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                availableWidth: 592,
                hasErrorBadge: true,
                isFiltered: true
            )
        )
        XCTAssertFalse(
            DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                availableWidth: DiagnosticSummaryLayoutPolicy.singleRowLogFooterMinInnerWidth,
                hasErrorBadge: true,
                isFiltered: true
            )
        )
        XCTAssertFalse(
            DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                availableWidth: 680,
                hasErrorBadge: true,
                isFiltered: true
            )
        )

        // Safe compact fallback for non-positive and non-finite widths.
        for invalidWidth: CGFloat in [0, -10, .nan, .infinity, -.infinity] {
            XCTAssertTrue(
                DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                    availableWidth: invalidWidth,
                    hasErrorBadge: false,
                    isFiltered: false
                )
            )
            XCTAssertTrue(
                DiagnosticSummaryLayoutPolicy.usesCompactLogFooterLayout(
                    availableWidth: invalidWidth,
                    hasErrorBadge: true,
                    isFiltered: true
                )
            )
        }
    }

    func testEffectiveAutoQuotasStayNonNegativeAndInBoundsAcrossModes() {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let records: [UsageRecord] = (0..<10).map { index in
            UsageRecord(
                app: AppRef(bundleID: "com.example.app\(index)", name: "App \(index)"),
                activations: 10 - index,
                lastUsed: now.addingTimeInterval(-Double((index + 1) * 600))
            )
        }

        // Balanced with partial pins
        let balanced = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app0", "com.example.app1", nil, nil, nil, nil, nil, nil],
            records: records,
            now: now
        )
        let balancedQuotas = balanced.effectiveAutoQuotas
        XCTAssertGreaterThanOrEqual(balancedQuotas.mfu, 0)
        XCTAssertGreaterThanOrEqual(balancedQuotas.mru, 0)
        XCTAssertEqual(balancedQuotas.mfu + balancedQuotas.mru, 6)
        XCTAssertLessThanOrEqual(balancedQuotas.mfu + balancedQuotas.mru, balanced.slotCount)

        // Open Dock Apps mode
        let openDock = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app0", nil, nil, nil, nil, nil, nil, nil],
            records: records,
            now: now,
            slotSource: .runningDockApps,
            runningBundleIDs: ["com.example.app2", "com.example.app3"]
        )
        XCTAssertEqual(openDock.effectiveAutoQuotas.mfu, 0)
        XCTAssertEqual(openDock.effectiveAutoQuotas.mru, 0)

        // Spatial Memory Mode
        let spatial = UsageInsights.analyze(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: ["com.example.app0", nil, nil, nil, nil, nil, nil, nil],
            records: records,
            now: now,
            spatialMemoryMode: true
        )
        XCTAssertEqual(spatial.effectiveAutoQuotas.mfu, 0)
        XCTAssertEqual(spatial.effectiveAutoQuotas.mru, 0)

        // All slots pinned
        let allPinned = UsageInsights.analyze(
            slotCount: 4,
            frequencyProfile: .balanced,
            pinnedBundleIDs: [
                "com.example.app0",
                "com.example.app1",
                "com.example.app2",
                "com.example.app3",
            ],
            records: records,
            now: now
        )
        XCTAssertTrue(allPinned.allSlotsPinned)
        XCTAssertEqual(allPinned.effectiveAutoQuotas.mfu, 0)
        XCTAssertEqual(allPinned.effectiveAutoQuotas.mru, 0)
    }
}
