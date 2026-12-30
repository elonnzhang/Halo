import XCTest
@testable import HaloUI

final class StudioInspectorChromePolicyTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    func test_standardModePreservesExistingVisualTokensInLightAndDark() {
        for isDark in [false, true] {
            let policy = StudioInspectorChromePolicy.resolve(
                isDark: isDark,
                highContrast: false,
                reduceTransparency: false
            )

            // Mood pills & forge swatches zero regression.
            XCTAssertFalse(policy.moodPill.usesOpaqueBase)
            XCTAssertFalse(policy.moodPill.swatchUsesOpaqueBase)
            XCTAssertEqual(policy.moodPill.opaqueBaseWhite, isDark ? 0.16 : 1.0, accuracy: accuracy)
            XCTAssertEqual(policy.moodPill.unselectedFillOverlayOpacity, 0.0, accuracy: accuracy)
            XCTAssertEqual(policy.moodPill.selectedFillOpacity, 0.18, accuracy: accuracy)
            XCTAssertEqual(policy.moodPill.unselectedBorderWidth, 0.75, accuracy: cgAccuracy)
            XCTAssertEqual(policy.moodPill.unselectedBorderOpacity, isDark ? 0.12 : 0.085, accuracy: accuracy)
            XCTAssertEqual(policy.moodPill.selectedBorderWidth, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(policy.moodPill.selectedBorderOpacity, 0.55, accuracy: accuracy)
            XCTAssertEqual(policy.moodPill.swatchBorderWidth, 0.75, accuracy: cgAccuracy)
            XCTAssertEqual(policy.moodPill.swatchBorderOpacity, 0.32, accuracy: accuracy)

            // Selector tiles & missing-image placeholder zero regression.
            XCTAssertFalse(policy.selectorTile.usesOpaqueBase)
            XCTAssertEqual(policy.selectorTile.backgroundFillOpacity, 0.12, accuracy: accuracy)
            XCTAssertEqual(policy.selectorTile.missingImageFillOpacity, 0.16, accuracy: accuracy)
            XCTAssertEqual(policy.selectorTile.unselectedBorderWidth, 0.75, accuracy: cgAccuracy)
            XCTAssertEqual(policy.selectorTile.unselectedBorderOpacity, isDark ? 0.12 : 0.085, accuracy: accuracy)
            XCTAssertEqual(policy.selectorTile.selectedBorderWidth, 2.0, accuracy: cgAccuracy)
            XCTAssertEqual(policy.selectorTile.selectedBorderOpacity, 1.0, accuracy: accuracy)

            // StudioHandles contour editing canvas zero regression.
            XCTAssertFalse(policy.contourCanvas.usesOpaqueBase)
            XCTAssertEqual(policy.contourCanvas.translucentFillOpacity, 0.10, accuracy: accuracy)
            XCTAssertEqual(policy.contourCanvas.borderWidth, 0.0, accuracy: cgAccuracy)
            XCTAssertEqual(policy.contourCanvas.borderOpacity, 0.0, accuracy: accuracy)
            XCTAssertEqual(policy.contourCanvas.guideLineOpacity, 0.35, accuracy: accuracy)
            XCTAssertEqual(policy.contourCanvas.guideLineWidth, 1.0, accuracy: cgAccuracy)
        }
    }

    func test_exhaustive8CombinationMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let policy = StudioInspectorChromePolicy.resolve(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                    let ctx = "(isDark=\(isDark), hc=\(highContrast), rt=\(reduceTransparency))"

                    // Opaque backing tracks Reduce Transparency across all Studio chrome surfaces.
                    XCTAssertEqual(policy.moodPill.usesOpaqueBase, reduceTransparency, ctx)
                    XCTAssertEqual(policy.moodPill.swatchUsesOpaqueBase, reduceTransparency, ctx)
                    XCTAssertEqual(policy.selectorTile.usesOpaqueBase, reduceTransparency, ctx)
                    XCTAssertEqual(policy.contourCanvas.usesOpaqueBase, reduceTransparency, ctx)

                    // Adaptive opaque base polarity: dark stays dark (< 0.25), light stays bright (> 0.80).
                    if isDark {
                        XCTAssertLessThan(policy.moodPill.opaqueBaseWhite, 0.25, ctx)
                        XCTAssertLessThan(policy.selectorTile.opaqueBaseWhite, 0.25, ctx)
                        XCTAssertLessThan(policy.selectorTile.missingImageBaseWhite, 0.25, ctx)
                        XCTAssertLessThan(policy.contourCanvas.opaqueBaseWhite, 0.25, ctx)
                    } else {
                        XCTAssertGreaterThan(policy.moodPill.opaqueBaseWhite, 0.80, ctx)
                        XCTAssertGreaterThan(policy.selectorTile.opaqueBaseWhite, 0.80, ctx)
                        XCTAssertGreaterThan(policy.selectorTile.missingImageBaseWhite, 0.80, ctx)
                        XCTAssertGreaterThan(policy.contourCanvas.opaqueBaseWhite, 0.80, ctx)
                    }

                    // Selected vs unselected distinction across all 8 modes.
                    XCTAssertGreaterThan(
                        policy.moodPill.selectedBorderWidth,
                        policy.moodPill.unselectedBorderWidth,
                        "Selected mood pill border must exceed unselected \(ctx)"
                    )
                    XCTAssertGreaterThan(
                        policy.moodPill.selectedBorderOpacity,
                        policy.moodPill.unselectedBorderOpacity,
                        "Selected mood pill border opacity must exceed unselected \(ctx)"
                    )
                    XCTAssertGreaterThan(
                        policy.selectorTile.selectedBorderWidth,
                        policy.selectorTile.unselectedBorderWidth,
                        "Selected selector tile border must exceed unselected \(ctx)"
                    )
                    XCTAssertGreaterThan(
                        policy.selectorTile.selectedBorderOpacity,
                        policy.selectorTile.unselectedBorderOpacity,
                        "Selected selector tile border opacity must exceed unselected \(ctx)"
                    )

                    if highContrast || reduceTransparency {
                        XCTAssertGreaterThanOrEqual(policy.moodPill.unselectedBorderWidth, 1.0, ctx)
                        XCTAssertGreaterThanOrEqual(policy.moodPill.swatchBorderWidth, 1.0, ctx)
                        XCTAssertGreaterThanOrEqual(policy.selectorTile.unselectedBorderWidth, 1.0, ctx)
                        XCTAssertGreaterThanOrEqual(policy.contourCanvas.borderWidth, 1.0, ctx)
                        XCTAssertLessThanOrEqual(policy.contourCanvas.borderWidth, 1.25, ctx)
                        XCTAssertGreaterThan(policy.contourCanvas.borderOpacity, 0.0, ctx)
                        XCTAssertGreaterThan(
                            policy.contourCanvas.guideLineOpacity,
                            0.35,
                            "Bezier guide line opacity must be boosted under HC/RT \(ctx)"
                        )
                    } else {
                        XCTAssertEqual(policy.contourCanvas.borderWidth, 0.0, accuracy: cgAccuracy, ctx)
                        XCTAssertEqual(policy.contourCanvas.guideLineOpacity, 0.35, accuracy: accuracy, ctx)
                    }

                    if highContrast {
                        XCTAssertGreaterThanOrEqual(policy.moodPill.unselectedBorderWidth, 1.25, ctx)
                        XCTAssertGreaterThanOrEqual(policy.selectorTile.unselectedBorderWidth, 1.25, ctx)
                        XCTAssertEqual(policy.contourCanvas.borderWidth, 1.25, accuracy: cgAccuracy, ctx)
                        XCTAssertGreaterThanOrEqual(policy.contourCanvas.guideLineOpacity, 0.68, ctx)
                    }

                    // All opacities & white components stay within [0, 1].
                    for value in [
                        policy.moodPill.opaqueBaseWhite,
                        policy.moodPill.unselectedFillOverlayOpacity,
                        policy.moodPill.selectedFillOpacity,
                        policy.moodPill.unselectedBorderOpacity,
                        policy.moodPill.selectedBorderOpacity,
                        policy.moodPill.swatchBorderOpacity,
                        policy.selectorTile.opaqueBaseWhite,
                        policy.selectorTile.backgroundFillOpacity,
                        policy.selectorTile.missingImageBaseWhite,
                        policy.selectorTile.missingImageFillOpacity,
                        policy.selectorTile.unselectedBorderOpacity,
                        policy.selectorTile.selectedBorderOpacity,
                        policy.contourCanvas.opaqueBaseWhite,
                        policy.contourCanvas.translucentFillOpacity,
                        policy.contourCanvas.borderOpacity,
                        policy.contourCanvas.guideLineOpacity,
                    ] {
                        XCTAssertTrue((0.0...1.0).contains(value), "Out-of-bounds value \(value) \(ctx)")
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_highContrastStrictlyStrengthensBordersAndGuideLinesOverStandard() {
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                let standard = StudioInspectorChromePolicy.resolve(
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: reduceTransparency
                )
                let highContrast = StudioInspectorChromePolicy.resolve(
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: reduceTransparency
                )

                XCTAssertGreaterThan(highContrast.moodPill.unselectedBorderWidth, standard.moodPill.unselectedBorderWidth)
                XCTAssertGreaterThan(highContrast.moodPill.unselectedBorderOpacity, standard.moodPill.unselectedBorderOpacity)
                XCTAssertGreaterThan(highContrast.moodPill.selectedFillOpacity, standard.moodPill.selectedFillOpacity)
                XCTAssertGreaterThan(highContrast.moodPill.selectedBorderWidth, standard.moodPill.selectedBorderWidth)
                XCTAssertGreaterThan(highContrast.moodPill.swatchBorderWidth, standard.moodPill.swatchBorderWidth)
                XCTAssertGreaterThan(highContrast.moodPill.swatchBorderOpacity, standard.moodPill.swatchBorderOpacity)

                XCTAssertGreaterThan(highContrast.selectorTile.unselectedBorderWidth, standard.selectorTile.unselectedBorderWidth)
                XCTAssertGreaterThan(highContrast.selectorTile.unselectedBorderOpacity, standard.selectorTile.unselectedBorderOpacity)

                XCTAssertGreaterThan(highContrast.contourCanvas.borderWidth, standard.contourCanvas.borderWidth)
                XCTAssertGreaterThan(highContrast.contourCanvas.borderOpacity, standard.contourCanvas.borderOpacity)
                XCTAssertGreaterThan(highContrast.contourCanvas.guideLineOpacity, standard.contourCanvas.guideLineOpacity)
                XCTAssertGreaterThan(highContrast.contourCanvas.guideLineWidth, standard.contourCanvas.guideLineWidth)
            }
        }
    }

    func test_reduceTransparencyStrengthensSurfacesBordersAndGuideLinesOverTranslucent() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                let translucent = StudioInspectorChromePolicy.resolve(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: false
                )
                let opaque = StudioInspectorChromePolicy.resolve(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )

                XCTAssertFalse(translucent.moodPill.usesOpaqueBase)
                XCTAssertTrue(opaque.moodPill.usesOpaqueBase)
                XCTAssertFalse(translucent.selectorTile.usesOpaqueBase)
                XCTAssertTrue(opaque.selectorTile.usesOpaqueBase)
                XCTAssertFalse(translucent.contourCanvas.usesOpaqueBase)
                XCTAssertTrue(opaque.contourCanvas.usesOpaqueBase)

                XCTAssertGreaterThan(opaque.moodPill.unselectedBorderWidth, translucent.moodPill.unselectedBorderWidth)
                XCTAssertGreaterThan(opaque.moodPill.unselectedBorderOpacity, translucent.moodPill.unselectedBorderOpacity)
                XCTAssertGreaterThan(opaque.moodPill.selectedFillOpacity, translucent.moodPill.selectedFillOpacity)
                XCTAssertGreaterThan(opaque.moodPill.swatchBorderWidth, translucent.moodPill.swatchBorderWidth)
                XCTAssertGreaterThan(opaque.moodPill.swatchBorderOpacity, translucent.moodPill.swatchBorderOpacity)

                XCTAssertGreaterThan(opaque.selectorTile.unselectedBorderWidth, translucent.selectorTile.unselectedBorderWidth)
                XCTAssertGreaterThan(opaque.selectorTile.unselectedBorderOpacity, translucent.selectorTile.unselectedBorderOpacity)

                XCTAssertGreaterThanOrEqual(opaque.contourCanvas.borderWidth, translucent.contourCanvas.borderWidth)
                XCTAssertGreaterThan(opaque.contourCanvas.borderOpacity, translucent.contourCanvas.borderOpacity)
                XCTAssertGreaterThan(opaque.contourCanvas.guideLineOpacity, translucent.contourCanvas.guideLineOpacity)
            }
        }
    }

    // MARK: - Dim backdrop thumbnail preview

    private func sRGBRelativeLuminance(_ white: Double) -> Double {
        let c = min(max(white, 0.0), 1.0)
        return c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
    }

    private func wcagContrastWithWhite(surfaceWhite: Double) -> Double {
        let luminance = sRGBRelativeLuminance(surfaceWhite)
        return (1.0 + 0.05) / (luminance + 0.05)
    }

    func test_dimBackdropPreviewMeetsWCAGAAAContrastAcrossAllModesAndDimValues() {
        let dims: [Double] = [0.0, 0.14, 0.25, 0.50, 0.85]
        var casesChecked = 0
        var worstContrast = Double.infinity

        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    let tileBaseWhite: Double = isDark ? 0.16 : (reduceTransparency ? 0.92 : 0.845)
                    for dim in dims {
                        casesChecked += 1
                        let preview = StudioInspectorChromePolicy.dimBackdropPreview(
                            dim: dim,
                            isDark: isDark,
                            highContrast: highContrast,
                            reduceTransparency: reduceTransparency
                        )
                        let ctx = "(isDark=\(isDark), hc=\(highContrast), rt=\(reduceTransparency), dim=\(dim))"

                        XCTAssertEqual(preview.usesOpaquePlate, reduceTransparency, ctx)
                        XCTAssertTrue((0.0...1.0).contains(preview.plateWhite), ctx)
                        XCTAssertTrue((0.0...1.0).contains(preview.scrimOpacity), ctx)

                        let compositedWhite: Double
                        if preview.usesOpaquePlate {
                            // Opaque plate completely occludes the underlying tile surface.
                            XCTAssertEqual(preview.scrimOpacity, 1.0, accuracy: accuracy, ctx)
                            compositedWhite = preview.plateWhite
                        } else {
                            XCTAssertEqual(preview.plateWhite, 0.0, accuracy: accuracy, ctx)
                            compositedWhite = tileBaseWhite * (1.0 - preview.scrimOpacity)
                        }

                        let contrast = wcagContrastWithWhite(surfaceWhite: compositedWhite)
                        worstContrast = min(worstContrast, contrast)
                        XCTAssertGreaterThanOrEqual(
                            contrast,
                            7.0,
                            "White moon.fill contrast \(String(format: "%.2f", contrast)):1 fell below WCAG-AAA 7.0:1 \(ctx)"
                        )
                    }
                }
            }
        }

        XCTAssertEqual(casesChecked, 8 * dims.count)
        XCTAssertGreaterThanOrEqual(worstContrast, 7.0)
    }

    func test_dimBackdropPreviewIsStrictlyMonotonicWithDimSlider() {
        let dims: [Double] = [0.0, 0.14, 0.25, 0.50, 0.85]
        for isDark in [false, true] {
            for highContrast in [false, true] {
                // Under Reduce Transparency, opaque plate darkens strictly as dim increases.
                let rtStyles = dims.map {
                    StudioInspectorChromePolicy.dimBackdropPreview(
                        dim: $0,
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: true
                    )
                }
                for (lo, hi) in zip(rtStyles, rtStyles.dropFirst()) {
                    XCTAssertTrue(lo.usesOpaquePlate && hi.usesOpaquePlate)
                    XCTAssertGreaterThan(lo.plateWhite, hi.plateWhite)
                }

                // Under standard transparency, black scrim opacity increases strictly as dim increases.
                let translucentStyles = dims.map {
                    StudioInspectorChromePolicy.dimBackdropPreview(
                        dim: $0,
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: false
                    )
                }
                for (lo, hi) in zip(translucentStyles, translucentStyles.dropFirst()) {
                    XCTAssertFalse(lo.usesOpaquePlate || hi.usesOpaquePlate)
                    XCTAssertLessThan(lo.scrimOpacity, hi.scrimOpacity)
                }

                // High contrast produces a darker preview than standard at identical dim.
                if !highContrast {
                    for dim in dims {
                        let stdRT = StudioInspectorChromePolicy.dimBackdropPreview(
                            dim: dim, isDark: isDark, highContrast: false, reduceTransparency: true
                        )
                        let hcRT = StudioInspectorChromePolicy.dimBackdropPreview(
                            dim: dim, isDark: isDark, highContrast: true, reduceTransparency: true
                        )
                        XCTAssertLessThan(hcRT.plateWhite, stdRT.plateWhite)

                        let stdTR = StudioInspectorChromePolicy.dimBackdropPreview(
                            dim: dim, isDark: isDark, highContrast: false, reduceTransparency: false
                        )
                        let hcTR = StudioInspectorChromePolicy.dimBackdropPreview(
                            dim: dim, isDark: isDark, highContrast: true, reduceTransparency: false
                        )
                        XCTAssertGreaterThan(hcTR.scrimOpacity, stdTR.scrimOpacity)
                    }
                }
            }
        }
    }

    func test_dimBackdropPreviewSanitizesNonFiniteAndOutOfRangeDimValues() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    let defaultDim = StudioInspectorChromePolicy.dimBackdropPreview(
                        dim: 0.25, isDark: isDark, highContrast: highContrast, reduceTransparency: reduceTransparency
                    )
                    let zeroDim = StudioInspectorChromePolicy.dimBackdropPreview(
                        dim: 0.0, isDark: isDark, highContrast: highContrast, reduceTransparency: reduceTransparency
                    )
                    let maxDim = StudioInspectorChromePolicy.dimBackdropPreview(
                        dim: 0.85, isDark: isDark, highContrast: highContrast, reduceTransparency: reduceTransparency
                    )

                    for nonFinite in [Double.nan, -Double.infinity, Double.infinity] {
                        let resolved = StudioInspectorChromePolicy.dimBackdropPreview(
                            dim: nonFinite,
                            isDark: isDark,
                            highContrast: highContrast,
                            reduceTransparency: reduceTransparency
                        )
                        XCTAssertEqual(resolved, defaultDim)
                        XCTAssertTrue(resolved.plateWhite.isFinite && resolved.scrimOpacity.isFinite)
                    }

                    XCTAssertEqual(
                        StudioInspectorChromePolicy.dimBackdropPreview(
                            dim: -1.0, isDark: isDark, highContrast: highContrast, reduceTransparency: reduceTransparency
                        ),
                        zeroDim
                    )
                    XCTAssertEqual(
                        StudioInspectorChromePolicy.dimBackdropPreview(
                            dim: 5.0, isDark: isDark, highContrast: highContrast, reduceTransparency: reduceTransparency
                        ),
                        maxDim
                    )
                }
            }
        }
    }
}
