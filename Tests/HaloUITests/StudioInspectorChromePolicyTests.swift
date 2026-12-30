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
}
