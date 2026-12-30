import XCTest
@testable import HaloUI

final class SettingsSecondaryChromePolicyTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    func test_standardModePreservesExistingVisualTokensInLightAndDark() {
        for isDark in [false, true] {
            let policy = SettingsSecondaryChromePolicy.resolve(
                isDark: isDark,
                highContrast: false,
                reduceTransparency: false
            )

            // AppGridTile + AppGridSkeletonTile standard mode zero regression.
            XCTAssertFalse(policy.appTile.usesOpaqueBase)
            XCTAssertEqual(policy.appTile.opaqueBaseWhite, isDark ? 0.16 : 1.0, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.normalFillOpacity, 0.045, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.hoveredFillOpacity, 0.085, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.pressedFillOpacity, 0.11, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.normalBorderOpacity, 0.07, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.hoveredBorderOpacity, 0.15, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.pressedBorderOpacity, 0.18, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.normalBorderWidth, 0.6, accuracy: cgAccuracy)
            XCTAssertEqual(policy.appTile.activeBorderWidth, 0.6, accuracy: cgAccuracy)
            XCTAssertEqual(policy.appTile.topMatchNormalFillOpacity, 0.10, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.topMatchHoveredFillOpacity, 0.10, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.topMatchPressedFillOpacity, 0.16, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.topMatchBorderOpacity, 0.75, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.topMatchBorderWidth, 1.5, accuracy: cgAccuracy)
            XCTAssertEqual(policy.appTile.skeletonFillOpacity, 0.035, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.skeletonBorderOpacity, 0.055, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.skeletonBorderWidth, 0.6, accuracy: cgAccuracy)
            XCTAssertEqual(policy.appTile.skeletonPulseStaticOpacity, 0.09, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.skeletonPulseMinOpacity, 0.07, accuracy: accuracy)
            XCTAssertEqual(policy.appTile.skeletonPulseMaxOpacity, 0.14, accuracy: accuracy)

            // Compact pills (TriggerAppChip, Whitelist suppressed, Import meta, Doctor count).
            XCTAssertFalse(policy.compactPill.usesOpaqueBase)
            XCTAssertEqual(policy.compactPill.neutralFillOpacity, 0.08, accuracy: accuracy)
            XCTAssertEqual(policy.compactPill.chipBorderWidth, 0.75, accuracy: cgAccuracy)
            XCTAssertEqual(policy.compactPill.metaBorderWidth, 0.5, accuracy: cgAccuracy)
            XCTAssertEqual(policy.compactPill.badgeBorderWidth, 0.0, accuracy: cgAccuracy)
            XCTAssertEqual(policy.compactPill.borderOpacity, isDark ? 0.12 : 0.085, accuracy: accuracy)
            XCTAssertEqual(policy.compactPill.badgeBorderOpacity, 0.0, accuracy: accuracy)

            // ConfigDoctorSheet green/yellow banners.
            XCTAssertFalse(policy.doctorBanner.usesOpaqueBase)
            XCTAssertEqual(policy.doctorBanner.tintFillOpacity, 0.10, accuracy: accuracy)
            XCTAssertEqual(policy.doctorBanner.healthyBorderOpacity, 0.28, accuracy: accuracy)
            XCTAssertEqual(policy.doctorBanner.warningBorderOpacity, 0.30, accuracy: accuracy)
            XCTAssertEqual(policy.doctorBanner.borderWidth, 0.75, accuracy: cgAccuracy)
        }
    }

    func test_exhaustive8CombinationMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let policy = SettingsSecondaryChromePolicy.resolve(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                    let ctx = "(isDark=\(isDark), hc=\(highContrast), rt=\(reduceTransparency))"

                    let expectedBaseWhite = isDark ? (highContrast ? 0.12 : 0.16) : 1.0
                    XCTAssertEqual(policy.appTile.opaqueBaseWhite, expectedBaseWhite, accuracy: accuracy, ctx)
                    XCTAssertEqual(policy.compactPill.opaqueBaseWhite, expectedBaseWhite, accuracy: accuracy, ctx)
                    XCTAssertEqual(policy.doctorBanner.opaqueBaseWhite, expectedBaseWhite, accuracy: accuracy, ctx)

                    // Opaque backing tracks Reduce Transparency across tiles, pills, and banners.
                    XCTAssertEqual(policy.appTile.usesOpaqueBase, reduceTransparency, ctx)
                    XCTAssertEqual(policy.compactPill.usesOpaqueBase, reduceTransparency, ctx)
                    XCTAssertEqual(policy.doctorBanner.usesOpaqueBase, reduceTransparency, ctx)

                    // Distinct topMatch accent emphasis vs normal tile across all 8 modes.
                    XCTAssertGreaterThan(
                        policy.appTile.topMatchBorderWidth,
                        policy.appTile.normalBorderWidth,
                        "topMatch border must be thicker than normal \(ctx)"
                    )
                    XCTAssertGreaterThan(
                        policy.appTile.topMatchBorderWidth,
                        policy.appTile.activeBorderWidth,
                        "topMatch border must stand out above hovered/pressed normal tiles \(ctx)"
                    )
                    XCTAssertGreaterThan(
                        policy.appTile.topMatchBorderOpacity,
                        policy.appTile.normalBorderOpacity,
                        "topMatch border opacity must exceed normal \(ctx)"
                    )
                    XCTAssertGreaterThan(
                        policy.appTile.topMatchNormalFillOpacity,
                        policy.appTile.normalFillOpacity,
                        "topMatch fill must exceed normal fill \(ctx)"
                    )

                    // Tactile progression: normal < hovered < pressed.
                    XCTAssertLessThan(policy.appTile.normalFillOpacity, policy.appTile.hoveredFillOpacity, ctx)
                    XCTAssertLessThan(policy.appTile.hoveredFillOpacity, policy.appTile.pressedFillOpacity, ctx)
                    XCTAssertLessThan(policy.appTile.normalBorderOpacity, policy.appTile.hoveredBorderOpacity, ctx)
                    XCTAssertLessThan(policy.appTile.hoveredBorderOpacity, policy.appTile.pressedBorderOpacity, ctx)

                    // Skeleton pulse bounds stay ordered.
                    XCTAssertLessThan(policy.appTile.skeletonPulseMinOpacity, policy.appTile.skeletonPulseStaticOpacity, ctx)
                    XCTAssertLessThan(policy.appTile.skeletonPulseStaticOpacity, policy.appTile.skeletonPulseMaxOpacity, ctx)

                    if reduceTransparency {
                        XCTAssertGreaterThanOrEqual(policy.appTile.normalBorderWidth, 1.0, ctx)
                        XCTAssertGreaterThanOrEqual(policy.appTile.activeBorderWidth, 1.25, ctx)
                        XCTAssertGreaterThanOrEqual(policy.appTile.skeletonBorderWidth, 1.0, ctx)
                        XCTAssertGreaterThanOrEqual(policy.compactPill.chipBorderWidth, 1.0, ctx)
                        XCTAssertGreaterThanOrEqual(policy.compactPill.metaBorderWidth, 1.0, ctx)
                        XCTAssertGreaterThanOrEqual(policy.compactPill.badgeBorderWidth, 1.0, ctx)
                        XCTAssertGreaterThan(policy.compactPill.badgeBorderOpacity, 0.0, ctx)
                        XCTAssertGreaterThanOrEqual(policy.doctorBanner.borderWidth, 1.0, ctx)
                    }

                    if highContrast {
                        XCTAssertGreaterThanOrEqual(policy.appTile.normalBorderWidth, 1.25, ctx)
                        XCTAssertGreaterThanOrEqual(policy.appTile.activeBorderWidth, 1.5, ctx)
                        XCTAssertGreaterThanOrEqual(policy.appTile.skeletonBorderWidth, 1.25, ctx)
                        XCTAssertGreaterThanOrEqual(policy.compactPill.chipBorderWidth, 1.25, ctx)
                        XCTAssertGreaterThanOrEqual(policy.compactPill.metaBorderWidth, 1.25, ctx)
                        XCTAssertGreaterThanOrEqual(policy.compactPill.badgeBorderWidth, 1.25, ctx)
                        XCTAssertGreaterThan(policy.compactPill.badgeBorderOpacity, 0.0, ctx)
                        XCTAssertGreaterThanOrEqual(policy.doctorBanner.borderWidth, 1.25, ctx)
                        XCTAssertLessThanOrEqual(policy.doctorBanner.borderWidth, 1.5, ctx)
                    }

                    // All opacities stay within valid [0, 1] bounds.
                    for value in [
                        policy.appTile.opaqueBaseWhite,
                        policy.appTile.normalFillOpacity,
                        policy.appTile.hoveredFillOpacity,
                        policy.appTile.pressedFillOpacity,
                        policy.appTile.normalBorderOpacity,
                        policy.appTile.hoveredBorderOpacity,
                        policy.appTile.pressedBorderOpacity,
                        policy.appTile.topMatchNormalFillOpacity,
                        policy.appTile.topMatchHoveredFillOpacity,
                        policy.appTile.topMatchPressedFillOpacity,
                        policy.appTile.topMatchBorderOpacity,
                        policy.appTile.skeletonFillOpacity,
                        policy.appTile.skeletonBorderOpacity,
                        policy.appTile.skeletonPulseStaticOpacity,
                        policy.appTile.skeletonPulseMinOpacity,
                        policy.appTile.skeletonPulseMaxOpacity,
                        policy.compactPill.opaqueBaseWhite,
                        policy.compactPill.neutralFillOpacity,
                        policy.compactPill.borderOpacity,
                        policy.compactPill.badgeBorderOpacity,
                        policy.doctorBanner.opaqueBaseWhite,
                        policy.doctorBanner.tintFillOpacity,
                        policy.doctorBanner.healthyBorderOpacity,
                        policy.doctorBanner.warningBorderOpacity,
                    ] {
                        XCTAssertTrue((0.0...1.0).contains(value), "Out-of-bounds opacity \(value) \(ctx)")
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_highContrastStrictlyStrengthensBordersOverStandardIncludingBorderlessBadges() {
        for isDark in [false, true] {
            for reduceTransparency in [false, true] {
                let standard = SettingsSecondaryChromePolicy.resolve(
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: reduceTransparency
                )
                let highContrast = SettingsSecondaryChromePolicy.resolve(
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: reduceTransparency
                )

                XCTAssertGreaterThan(highContrast.appTile.normalBorderWidth, standard.appTile.normalBorderWidth)
                XCTAssertGreaterThan(highContrast.appTile.activeBorderWidth, standard.appTile.activeBorderWidth)
                XCTAssertGreaterThan(highContrast.appTile.topMatchBorderWidth, standard.appTile.topMatchBorderWidth)
                XCTAssertGreaterThan(highContrast.appTile.skeletonBorderWidth, standard.appTile.skeletonBorderWidth)
                XCTAssertGreaterThan(highContrast.appTile.normalBorderOpacity, standard.appTile.normalBorderOpacity)
                XCTAssertGreaterThan(highContrast.appTile.topMatchBorderOpacity, standard.appTile.topMatchBorderOpacity)
                XCTAssertGreaterThan(highContrast.appTile.skeletonBorderOpacity, standard.appTile.skeletonBorderOpacity)

                XCTAssertGreaterThan(highContrast.compactPill.chipBorderWidth, standard.compactPill.chipBorderWidth)
                XCTAssertGreaterThan(highContrast.compactPill.metaBorderWidth, standard.compactPill.metaBorderWidth)
                XCTAssertGreaterThan(highContrast.compactPill.badgeBorderWidth, standard.compactPill.badgeBorderWidth)
                XCTAssertGreaterThan(highContrast.compactPill.borderOpacity, standard.compactPill.borderOpacity)
                XCTAssertGreaterThan(highContrast.compactPill.badgeBorderOpacity, standard.compactPill.badgeBorderOpacity)

                XCTAssertGreaterThan(highContrast.doctorBanner.borderWidth, standard.doctorBanner.borderWidth)
                XCTAssertGreaterThan(highContrast.doctorBanner.tintFillOpacity, standard.doctorBanner.tintFillOpacity)
                XCTAssertGreaterThan(highContrast.doctorBanner.healthyBorderOpacity, standard.doctorBanner.healthyBorderOpacity)
                XCTAssertGreaterThan(highContrast.doctorBanner.warningBorderOpacity, standard.doctorBanner.warningBorderOpacity)
            }
        }
    }

    func test_reduceTransparencyStrengthensSurfacesAndBordersOverTranslucent() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                let translucent = SettingsSecondaryChromePolicy.resolve(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: false
                )
                let opaque = SettingsSecondaryChromePolicy.resolve(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )

                XCTAssertFalse(translucent.appTile.usesOpaqueBase)
                XCTAssertTrue(opaque.appTile.usesOpaqueBase)
                XCTAssertFalse(translucent.compactPill.usesOpaqueBase)
                XCTAssertTrue(opaque.compactPill.usesOpaqueBase)
                XCTAssertFalse(translucent.doctorBanner.usesOpaqueBase)
                XCTAssertTrue(opaque.doctorBanner.usesOpaqueBase)

                XCTAssertGreaterThan(opaque.appTile.normalBorderWidth, translucent.appTile.normalBorderWidth)
                XCTAssertGreaterThan(opaque.appTile.activeBorderWidth, translucent.appTile.activeBorderWidth)
                XCTAssertGreaterThan(opaque.appTile.skeletonBorderWidth, translucent.appTile.skeletonBorderWidth)
                XCTAssertGreaterThan(opaque.appTile.normalBorderOpacity, translucent.appTile.normalBorderOpacity)
                XCTAssertGreaterThan(opaque.appTile.topMatchBorderOpacity, translucent.appTile.topMatchBorderOpacity)

                XCTAssertGreaterThan(opaque.compactPill.chipBorderWidth, translucent.compactPill.chipBorderWidth)
                XCTAssertGreaterThan(opaque.compactPill.metaBorderWidth, translucent.compactPill.metaBorderWidth)
                XCTAssertGreaterThan(opaque.compactPill.badgeBorderWidth, translucent.compactPill.badgeBorderWidth)
                XCTAssertGreaterThan(opaque.compactPill.borderOpacity, translucent.compactPill.borderOpacity)
                XCTAssertGreaterThan(opaque.compactPill.badgeBorderOpacity, translucent.compactPill.badgeBorderOpacity)

                XCTAssertGreaterThan(opaque.doctorBanner.borderWidth, translucent.doctorBanner.borderWidth)
                XCTAssertGreaterThan(opaque.doctorBanner.tintFillOpacity, translucent.doctorBanner.tintFillOpacity)
                XCTAssertGreaterThan(opaque.doctorBanner.healthyBorderOpacity, translucent.doctorBanner.healthyBorderOpacity)
                XCTAssertGreaterThan(opaque.doctorBanner.warningBorderOpacity, translucent.doctorBanner.warningBorderOpacity)
            }
        }
    }
}
