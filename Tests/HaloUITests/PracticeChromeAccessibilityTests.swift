import XCTest
@testable import HaloUI

final class PracticeChromeAccessibilityTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    // MARK: - PracticeChromeStyle.badge (8-combination matrix)

    func test_badgeStyle_exhaustive8CaseMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let style = PracticeChromeStyle.badge(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                    let ctx = "(isDark=\(isDark), hc=\(highContrast), rt=\(reduceTransparency))"

                    let expectedWhite = isDark ? (highContrast ? 0.12 : 0.16) : 1.0
                    XCTAssertEqual(style.opaqueBaseWhite, expectedWhite, accuracy: accuracy, ctx)

                    if reduceTransparency {
                        XCTAssertTrue(style.usesOpaqueBase, "Reduce Transparency badge must have opaque base \(ctx)")
                        XCTAssertEqual(style.opaqueBaseOpacity, 1.0, accuracy: accuracy, ctx)
                        XCTAssertEqual(
                            style.tintFillOpacity,
                            isDark ? (highContrast ? 0.28 : 0.22) : (highContrast ? 0.22 : 0.16),
                            accuracy: accuracy,
                            ctx
                        )
                        XCTAssertEqual(
                            style.neutralFillOpacity,
                            isDark ? (highContrast ? 0.22 : 0.14) : (highContrast ? 0.18 : 0.10),
                            accuracy: accuracy,
                            ctx
                        )
                        XCTAssertEqual(style.borderOpacity, highContrast ? 0.85 : 0.55, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.borderWidth, highContrast ? 1.5 : 1.0, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.swatchStrokeOpacity, highContrast ? 0.65 : 0.32, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.swatchStrokeWidth, highContrast ? 1.5 : 1.0, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.feedbackBorderOpacity, highContrast ? 0.90 : 0.75, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.feedbackBorderWidth, highContrast ? 1.75 : 1.5, accuracy: cgAccuracy, ctx)
                    } else if highContrast {
                        XCTAssertFalse(style.usesOpaqueBase, ctx)
                        XCTAssertEqual(style.opaqueBaseOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.tintFillOpacity, isDark ? 0.22 : 0.18, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.neutralFillOpacity, 0.16, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.borderOpacity, 0.78, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.borderWidth, 1.25, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.swatchStrokeOpacity, 0.55, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.swatchStrokeWidth, 1.5, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.feedbackBorderOpacity, 0.88, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.feedbackBorderWidth, 1.75, accuracy: cgAccuracy, ctx)
                    } else {
                        XCTAssertFalse(style.usesOpaqueBase, ctx)
                        XCTAssertEqual(style.opaqueBaseOpacity, 0.0, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.tintFillOpacity, 0.14, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.neutralFillOpacity, 0.08, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.borderOpacity, 0.32, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.borderWidth, 0.75, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.swatchStrokeOpacity, 0.15, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.swatchStrokeWidth, 0.8, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(style.feedbackBorderOpacity, 0.55, accuracy: accuracy, ctx)
                        XCTAssertEqual(style.feedbackBorderWidth, 1.25, accuracy: cgAccuracy, ctx)
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_badgeStyle_contrastAndTransparencyMonotonicity() {
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                let std = PracticeChromeStyle.badge(
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: reduceTransparency
                )
                let hc = PracticeChromeStyle.badge(
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: reduceTransparency
                )
                XCTAssertGreaterThan(hc.tintFillOpacity, std.tintFillOpacity)
                XCTAssertGreaterThan(hc.neutralFillOpacity, std.neutralFillOpacity)
                XCTAssertGreaterThan(hc.borderOpacity, std.borderOpacity)
                XCTAssertGreaterThan(hc.borderWidth, std.borderWidth)
                XCTAssertGreaterThan(hc.swatchStrokeOpacity, std.swatchStrokeOpacity)
                XCTAssertGreaterThan(hc.swatchStrokeWidth, std.swatchStrokeWidth)
                XCTAssertGreaterThan(hc.feedbackBorderOpacity, std.feedbackBorderOpacity)
                XCTAssertGreaterThan(hc.feedbackBorderWidth, std.feedbackBorderWidth)
            }

            for highContrast in [false, true] {
                let translucent = PracticeChromeStyle.badge(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: false
                )
                let opaque = PracticeChromeStyle.badge(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )
                XCTAssertFalse(translucent.usesOpaqueBase)
                XCTAssertTrue(opaque.usesOpaqueBase)
                XCTAssertGreaterThan(opaque.opaqueBaseOpacity, translucent.opaqueBaseOpacity)
                XCTAssertGreaterThan(opaque.borderOpacity, translucent.borderOpacity)
                XCTAssertGreaterThan(opaque.borderWidth, translucent.borderWidth)
                XCTAssertGreaterThan(opaque.swatchStrokeOpacity, translucent.swatchStrokeOpacity)
                XCTAssertGreaterThanOrEqual(opaque.swatchStrokeWidth, translucent.swatchStrokeWidth)
                XCTAssertGreaterThan(opaque.feedbackBorderOpacity, translucent.feedbackBorderOpacity)
                XCTAssertGreaterThanOrEqual(opaque.feedbackBorderWidth, translucent.feedbackBorderWidth)
            }
        }
    }

    func test_badgeStyle_standardModeZeroRegression() {
        for isDark in [false, true] {
            let std = PracticeChromeStyle.badge(
                isDark: isDark,
                highContrast: false,
                reduceTransparency: false
            )
            XCTAssertFalse(std.usesOpaqueBase)
            XCTAssertEqual(std.tintFillOpacity, 0.14, accuracy: accuracy)
            XCTAssertEqual(std.neutralFillOpacity, 0.08, accuracy: accuracy)
            XCTAssertEqual(std.borderOpacity, 0.32, accuracy: accuracy)
            XCTAssertEqual(std.borderWidth, 0.75, accuracy: cgAccuracy)
            XCTAssertEqual(std.swatchStrokeOpacity, 0.15, accuracy: accuracy)
            XCTAssertEqual(std.swatchStrokeWidth, 0.8, accuracy: cgAccuracy)
            XCTAssertEqual(std.feedbackBorderOpacity, 0.55, accuracy: accuracy)
            XCTAssertEqual(std.feedbackBorderWidth, 1.25, accuracy: cgAccuracy)
        }
    }

    // MARK: - PracticeChromeStyle.sparkline (4-combination matrix)

    func test_sparklineStyle_exhaustive4CaseMatrix() {
        let std = PracticeChromeStyle.sparkline(highContrast: false, reduceTransparency: false)
        XCTAssertEqual(std.gridlineOpacity, 0.06, accuracy: accuracy)
        XCTAssertEqual(std.gridlineWidth, 0.5, accuracy: cgAccuracy)
        XCTAssertEqual(std.lineStartOpacity, 0.45, accuracy: accuracy)
        XCTAssertEqual(std.lineWidth, 2.0, accuracy: cgAccuracy)
        XCTAssertEqual(std.areaTopOpacity, 0.20, accuracy: accuracy)
        XCTAssertFalse(std.usesSecondaryMetadataInk)

        let rt = PracticeChromeStyle.sparkline(highContrast: false, reduceTransparency: true)
        XCTAssertEqual(rt.gridlineOpacity, 0.16, accuracy: accuracy)
        XCTAssertEqual(rt.gridlineWidth, 0.75, accuracy: cgAccuracy)
        XCTAssertEqual(rt.lineStartOpacity, 0.65, accuracy: accuracy)
        XCTAssertEqual(rt.lineWidth, 2.25, accuracy: cgAccuracy)
        XCTAssertEqual(rt.areaTopOpacity, 0.0, accuracy: accuracy)
        XCTAssertTrue(rt.usesSecondaryMetadataInk)

        let hc = PracticeChromeStyle.sparkline(highContrast: true, reduceTransparency: false)
        XCTAssertEqual(hc.gridlineOpacity, 0.28, accuracy: accuracy)
        XCTAssertEqual(hc.gridlineWidth, 1.0, accuracy: cgAccuracy)
        XCTAssertEqual(hc.lineStartOpacity, 0.85, accuracy: accuracy)
        XCTAssertEqual(hc.lineWidth, 2.5, accuracy: cgAccuracy)
        XCTAssertEqual(hc.areaTopOpacity, 0.24, accuracy: accuracy)
        XCTAssertTrue(hc.usesSecondaryMetadataInk)

        let hcRT = PracticeChromeStyle.sparkline(highContrast: true, reduceTransparency: true)
        XCTAssertEqual(hcRT.gridlineOpacity, 0.34, accuracy: accuracy)
        XCTAssertEqual(hcRT.gridlineWidth, 1.0, accuracy: cgAccuracy)
        XCTAssertEqual(hcRT.lineStartOpacity, 0.92, accuracy: accuracy)
        XCTAssertEqual(hcRT.lineWidth, 2.5, accuracy: cgAccuracy)
        XCTAssertEqual(hcRT.areaTopOpacity, 0.0, accuracy: accuracy)
        XCTAssertTrue(hcRT.usesSecondaryMetadataInk)
    }

    func test_sparklineStyle_monotonicityAndZeroAreaFillUnderReduceTransparency() {
        let std = PracticeChromeStyle.sparkline(highContrast: false, reduceTransparency: false)
        let rt = PracticeChromeStyle.sparkline(highContrast: false, reduceTransparency: true)
        let hc = PracticeChromeStyle.sparkline(highContrast: true, reduceTransparency: false)
        let hcRT = PracticeChromeStyle.sparkline(highContrast: true, reduceTransparency: true)

        XCTAssertLessThan(std.gridlineOpacity, rt.gridlineOpacity)
        XCTAssertLessThan(rt.gridlineOpacity, hc.gridlineOpacity)
        XCTAssertLessThan(hc.gridlineOpacity, hcRT.gridlineOpacity)

        XCTAssertLessThan(std.gridlineWidth, rt.gridlineWidth)
        XCTAssertLessThan(rt.gridlineWidth, hc.gridlineWidth)
        XCTAssertEqual(hc.gridlineWidth, hcRT.gridlineWidth, accuracy: cgAccuracy)

        XCTAssertLessThan(std.lineStartOpacity, rt.lineStartOpacity)
        XCTAssertLessThan(rt.lineStartOpacity, hc.lineStartOpacity)
        XCTAssertLessThan(hc.lineStartOpacity, hcRT.lineStartOpacity)

        XCTAssertLessThan(std.lineWidth, rt.lineWidth)
        XCTAssertLessThan(rt.lineWidth, hc.lineWidth)
        XCTAssertEqual(hc.lineWidth, hcRT.lineWidth, accuracy: cgAccuracy)

        // Reduce Transparency removes translucent area fill completely.
        XCTAssertEqual(rt.areaTopOpacity, 0.0, accuracy: accuracy)
        XCTAssertEqual(hcRT.areaTopOpacity, 0.0, accuracy: accuracy)
        XCTAssertGreaterThan(hc.areaTopOpacity, std.areaTopOpacity)

        // Metadata ink elevates whenever either HC or RT is active.
        XCTAssertFalse(std.usesSecondaryMetadataInk)
        XCTAssertTrue(rt.usesSecondaryMetadataInk)
        XCTAssertTrue(hc.usesSecondaryMetadataInk)
        XCTAssertTrue(hcRT.usesSecondaryMetadataInk)
    }
}
