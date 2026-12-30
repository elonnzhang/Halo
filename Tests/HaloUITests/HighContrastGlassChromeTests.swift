import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class HighContrastGlassChromeTests: XCTestCase {
    // MARK: - ProfileTabBar.chromeStyle

    func test_profileTabBar_chromeStyle_preservesDefaultsWhenHighContrastOff() {
        let dark = ProfileTabBar.chromeStyle(highContrast: false, isDark: true)
        XCTAssertEqual(dark.glassBackingOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(dark.fallbackBackingOpacity, 0.38, accuracy: 0.0001)
        XCTAssertEqual(dark.borderOpacity, 0.10, accuracy: 0.0001)
        XCTAssertEqual(dark.borderWidth, 0.6, accuracy: 0.0001)
        XCTAssertTrue(dark.borderUsesLightInk)
        XCTAssertEqual(dark.inactiveLabelOpacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(dark.defaultActiveTintOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(dark.activePillBorderWidth, 0.0, accuracy: 0.0001)
        XCTAssertEqual(dark.activePillBorderOpacity, 0.0, accuracy: 0.0001)

        let light = ProfileTabBar.chromeStyle(highContrast: false, isDark: false)
        XCTAssertEqual(light.glassBackingOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(light.fallbackBackingOpacity, 0.46, accuracy: 0.0001)
        XCTAssertEqual(light.borderOpacity, 0.32, accuracy: 0.0001)
        XCTAssertEqual(light.borderWidth, 0.6, accuracy: 0.0001)
        XCTAssertTrue(light.borderUsesLightInk)
        XCTAssertEqual(light.inactiveLabelOpacity, 0.62, accuracy: 0.0001)
        XCTAssertEqual(light.defaultActiveTintOpacity, 0.78, accuracy: 0.0001)
        XCTAssertEqual(light.activePillBorderWidth, 0.0, accuracy: 0.0001)
        XCTAssertEqual(light.activePillBorderOpacity, 0.0, accuracy: 0.0001)
    }

    func test_profileTabBar_chromeStyle_highContrastBoostsBackingBorderAndInactiveInk() {
        for isDark in [true, false] {
            let standard = ProfileTabBar.chromeStyle(highContrast: false, isDark: isDark)
            let hc = ProfileTabBar.chromeStyle(highContrast: true, isDark: isDark)

            XCTAssertGreaterThan(
                hc.glassBackingOpacity,
                standard.glassBackingOpacity,
                "High Contrast ProfileTabBar must add a sibling backing plate on Liquid Glass (isDark=\(isDark))"
            )
            XCTAssertGreaterThanOrEqual(hc.glassBackingOpacity, 0.70)
            XCTAssertGreaterThan(
                hc.fallbackBackingOpacity,
                standard.fallbackBackingOpacity,
                "High Contrast ProfileTabBar must strengthen fallback backing opacity (isDark=\(isDark))"
            )
            XCTAssertGreaterThanOrEqual(hc.fallbackBackingOpacity, 0.75)

            XCTAssertGreaterThan(hc.borderWidth, standard.borderWidth)
            XCTAssertGreaterThanOrEqual(hc.borderWidth, 1.25)
            XCTAssertLessThanOrEqual(hc.borderWidth, 1.5)
            XCTAssertGreaterThan(hc.borderOpacity, standard.borderOpacity)
            XCTAssertEqual(
                hc.borderUsesLightInk,
                isDark,
                "High Contrast ProfileTabBar border ink must contrast against its backing (isDark=\(isDark))"
            )

            XCTAssertGreaterThan(
                hc.inactiveLabelOpacity,
                standard.inactiveLabelOpacity,
                "High Contrast ProfileTabBar must boost inactive pill text contrast (isDark=\(isDark))"
            )
            XCTAssertGreaterThanOrEqual(hc.inactiveLabelOpacity, 0.88)

            XCTAssertGreaterThan(hc.defaultActiveTintOpacity, standard.defaultActiveTintOpacity)
            XCTAssertGreaterThan(hc.activePillBorderWidth, standard.activePillBorderWidth)
            XCTAssertGreaterThan(hc.activePillBorderOpacity, standard.activePillBorderOpacity)
        }
    }

    // MARK: - GlassChipBackground.chromeStyle

    func test_glassChipBackground_chromeStyle_preservesDefaultsWhenHighContrastOff() {
        let dark = GlassChipBackground.chromeStyle(highContrast: false, isDark: true)
        XCTAssertEqual(dark.glassBackingOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(dark.legacyBackingOpacity, 0.06, accuracy: 0.0001)
        XCTAssertFalse(dark.backingIsDark)
        XCTAssertEqual(dark.rimTopOpacity, 0.26, accuracy: 0.0001)
        XCTAssertEqual(dark.rimBottomOpacity, 0.06, accuracy: 0.0001)
        XCTAssertEqual(dark.legacyRimTopOpacity, 0.28, accuracy: 0.0001)
        XCTAssertEqual(dark.legacyRimBottomOpacity, 0.04, accuracy: 0.0001)
        XCTAssertEqual(dark.borderWidth, 0.6, accuracy: 0.0001)

        let light = GlassChipBackground.chromeStyle(highContrast: false, isDark: false)
        XCTAssertEqual(light.glassBackingOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(light.legacyBackingOpacity, 0.05, accuracy: 0.0001)
        XCTAssertTrue(light.backingIsDark)
        XCTAssertEqual(light.rimTopOpacity, 0.16, accuracy: 0.0001)
        XCTAssertEqual(light.rimBottomOpacity, 0.04, accuracy: 0.0001)
        XCTAssertEqual(light.legacyRimTopOpacity, 0.20, accuracy: 0.0001)
        XCTAssertEqual(light.legacyRimBottomOpacity, 0.04, accuracy: 0.0001)
        XCTAssertEqual(light.borderWidth, 0.6, accuracy: 0.0001)
    }

    func test_glassChipBackground_chromeStyle_highContrastBoostsGlassAndLegacyBacking() {
        for isDark in [true, false] {
            let standard = GlassChipBackground.chromeStyle(highContrast: false, isDark: isDark)
            let hc = GlassChipBackground.chromeStyle(highContrast: true, isDark: isDark)
            let compactRestingFloor: Double = isDark ? 0.82 : 0.92

            XCTAssertEqual(
                hc.backingIsDark,
                isDark,
                "High Contrast label chip backing must match dark/light ink polarity (isDark=\(isDark))"
            )
            XCTAssertGreaterThan(hc.glassBackingOpacity, standard.glassBackingOpacity)
            XCTAssertGreaterThanOrEqual(
                hc.glassBackingOpacity,
                compactRestingFloor,
                "Hovered High Contrast Liquid Glass labelChip must be at least as readable as resting compactSlotLabel (isDark=\(isDark))"
            )
            XCTAssertGreaterThan(hc.legacyBackingOpacity, standard.legacyBackingOpacity)
            XCTAssertGreaterThanOrEqual(
                hc.legacyBackingOpacity,
                compactRestingFloor,
                "Hovered High Contrast legacy labelChip must be at least as readable as resting compactSlotLabel (isDark=\(isDark))"
            )

            XCTAssertGreaterThan(hc.borderWidth, standard.borderWidth)
            XCTAssertGreaterThanOrEqual(hc.borderWidth, 1.2)
            XCTAssertGreaterThan(hc.rimTopOpacity, standard.rimTopOpacity)
            XCTAssertGreaterThan(hc.rimBottomOpacity, standard.rimBottomOpacity)
            XCTAssertGreaterThan(hc.legacyRimTopOpacity, standard.legacyRimTopOpacity)
            XCTAssertGreaterThan(hc.legacyRimBottomOpacity, standard.legacyRimBottomOpacity)
        }
    }

    // MARK: - HoneycombLensView.emptyStateChromeStyle

    func test_honeycombLensView_emptyStateChromeStyle_preservesDefaultsWhenHighContrastOff() {
        for isDark in [true, false] {
            let standard = HoneycombLensView.emptyStateChromeStyle(highContrast: false, isDark: isDark)
            XCTAssertEqual(standard.iconOpacity, 0.38, accuracy: 0.0001)
            XCTAssertEqual(standard.titleOpacity, 0.86, accuracy: 0.0001)
            XCTAssertEqual(standard.queryOpacity, 0.68, accuracy: 0.0001)
            XCTAssertEqual(standard.secondaryMessageOpacity, 0.48, accuracy: 0.0001)
            XCTAssertEqual(standard.actionForegroundOpacity, 0.92, accuracy: 0.0001)
            XCTAssertEqual(standard.shortcutBadgeInkOpacity, 0.62, accuracy: 0.0001)
            XCTAssertEqual(standard.shortcutBadgeFillOpacity, 0.12, accuracy: 0.0001)
            XCTAssertEqual(standard.actionGlassBackingOpacity, 0.0, accuracy: 0.0001)
            XCTAssertEqual(standard.actionFallbackBackingOpacity, 0.12, accuracy: 0.0001)
            XCTAssertEqual(standard.actionBorderOpacity, 0.18, accuracy: 0.0001)
            XCTAssertEqual(standard.actionBorderWidth, 0.6, accuracy: 0.0001)
        }
    }

    func test_honeycombLensView_emptyStateChromeStyle_highContrastBoostsInkAndAlignsWithCapsuleChrome() {
        for isDark in [true, false] {
            let standard = HoneycombLensView.emptyStateChromeStyle(highContrast: false, isDark: isDark)
            let hc = HoneycombLensView.emptyStateChromeStyle(highContrast: true, isDark: isDark)
            let capsule = HoneycombGridView.capsuleChromeStyle(
                highContrast: true,
                isDark: isDark,
                isActive: true
            )

            XCTAssertGreaterThan(hc.iconOpacity, standard.iconOpacity)
            XCTAssertGreaterThan(hc.titleOpacity, standard.titleOpacity)
            XCTAssertGreaterThan(hc.queryOpacity, standard.queryOpacity)
            XCTAssertGreaterThan(hc.secondaryMessageOpacity, standard.secondaryMessageOpacity)
            XCTAssertGreaterThanOrEqual(
                hc.secondaryMessageOpacity,
                0.85,
                "High Contrast empty-search secondary message must never drop to faint ink (isDark=\(isDark))"
            )
            XCTAssertGreaterThan(hc.actionForegroundOpacity, standard.actionForegroundOpacity)
            XCTAssertGreaterThan(hc.shortcutBadgeInkOpacity, standard.shortcutBadgeInkOpacity)
            XCTAssertGreaterThanOrEqual(
                hc.shortcutBadgeInkOpacity,
                0.85,
                "High Contrast empty-search shortcut keycap must stay crisp (isDark=\(isDark))"
            )
            XCTAssertGreaterThan(hc.shortcutBadgeFillOpacity, standard.shortcutBadgeFillOpacity)

            XCTAssertEqual(hc.actionGlassBackingOpacity, capsule.glassBackingOpacity, accuracy: 0.0001)
            XCTAssertGreaterThan(hc.actionGlassBackingOpacity, standard.actionGlassBackingOpacity)
            XCTAssertEqual(hc.actionFallbackBackingOpacity, capsule.fallbackBackingOpacity, accuracy: 0.0001)
            XCTAssertGreaterThan(hc.actionFallbackBackingOpacity, standard.actionFallbackBackingOpacity)
            XCTAssertEqual(hc.actionBorderOpacity, capsule.borderOpacity, accuracy: 0.0001)
            XCTAssertGreaterThan(hc.actionBorderOpacity, standard.actionBorderOpacity)
            XCTAssertEqual(hc.actionBorderWidth, capsule.borderWidth, accuracy: 0.0001)
            XCTAssertGreaterThan(hc.actionBorderWidth, standard.actionBorderWidth)
        }
    }

    // MARK: - AppConstellationView.chromeStyle

    func test_appConstellationView_chromeStyle_preservesDefaultsWhenHighContrastOff() {
        for isDark in [true, false] {
            let standard = AppConstellationView.chromeStyle(highContrast: false, isDark: isDark)
            XCTAssertEqual(standard.innerOrbitOpacity, 0.10, accuracy: 0.0001)
            XCTAssertEqual(standard.outerOrbitOpacity, 0.09, accuracy: 0.0001)
            XCTAssertEqual(standard.orbitLineWidth, 0.75, accuracy: 0.0001)
            XCTAssertEqual(standard.stageBorderTopOpacity, 0.22, accuracy: 0.0001)
            XCTAssertEqual(standard.stageBorderMidOpacity, 0.08, accuracy: 0.0001)
            XCTAssertEqual(standard.stageBorderBottomOpacity, 0.22, accuracy: 0.0001)
            XCTAssertFalse(standard.stageBorderBottomUsesLightInk)
            XCTAssertEqual(standard.stageBorderWidth, 1.0, accuracy: 0.0001)
            XCTAssertEqual(standard.footerBackgroundOpacity, 0.18, accuracy: 0.0001)
            XCTAssertEqual(standard.footerDividerOpacity, 0.07, accuracy: 0.0001)
            XCTAssertEqual(standard.footerDividerHeight, 0.75, accuracy: 0.0001)
            XCTAssertEqual(standard.selectionHaloOpacity, 0.85, accuracy: 0.0001)
            XCTAssertEqual(standard.selectionHaloWidth, 1.5, accuracy: 0.0001)
            XCTAssertEqual(standard.secondaryTextOpacity, 0.62, accuracy: 0.0001)
            XCTAssertEqual(standard.legendInnerRingOpacity, 0.45, accuracy: 0.0001)
            XCTAssertEqual(standard.legendOuterRingOpacity, 0.40, accuracy: 0.0001)
            XCTAssertEqual(standard.legendRingWidth, 1.0, accuracy: 0.0001)
            XCTAssertEqual(standard.sourceBadgeBorderOpacity, 0.0, accuracy: 0.0001)
            XCTAssertEqual(standard.sourceBadgeBorderWidth, 0.0, accuracy: 0.0001)
        }
    }

    func test_appConstellationView_chromeStyle_highContrastSharpensOrbitsBordersDividersAndSelection() {
        for isDark in [true, false] {
            let standard = AppConstellationView.chromeStyle(highContrast: false, isDark: isDark)
            let hc = AppConstellationView.chromeStyle(highContrast: true, isDark: isDark)

            XCTAssertGreaterThan(hc.innerOrbitOpacity, standard.innerOrbitOpacity)
            XCTAssertGreaterThanOrEqual(hc.innerOrbitOpacity, 0.30)
            XCTAssertGreaterThan(hc.outerOrbitOpacity, standard.outerOrbitOpacity)
            XCTAssertGreaterThanOrEqual(hc.outerOrbitOpacity, 0.28)
            XCTAssertGreaterThan(hc.orbitLineWidth, standard.orbitLineWidth)

            XCTAssertGreaterThan(hc.stageBorderTopOpacity, standard.stageBorderTopOpacity)
            XCTAssertGreaterThan(hc.stageBorderMidOpacity, standard.stageBorderMidOpacity)
            XCTAssertGreaterThan(hc.stageBorderBottomOpacity, standard.stageBorderBottomOpacity)
            XCTAssertEqual(hc.stageBorderBottomUsesLightInk, isDark)
            XCTAssertGreaterThan(hc.stageBorderWidth, standard.stageBorderWidth)

            XCTAssertGreaterThan(hc.footerBackgroundOpacity, standard.footerBackgroundOpacity)
            XCTAssertGreaterThan(hc.footerDividerOpacity, standard.footerDividerOpacity)
            XCTAssertGreaterThanOrEqual(hc.footerDividerOpacity, 0.30)
            XCTAssertGreaterThan(hc.footerDividerHeight, standard.footerDividerHeight)

            XCTAssertGreaterThan(hc.selectionHaloOpacity, standard.selectionHaloOpacity)
            XCTAssertEqual(hc.selectionHaloOpacity, 1.0, accuracy: 0.0001)
            XCTAssertGreaterThan(hc.selectionHaloWidth, standard.selectionHaloWidth)

            XCTAssertGreaterThan(hc.secondaryTextOpacity, standard.secondaryTextOpacity)
            XCTAssertGreaterThanOrEqual(hc.secondaryTextOpacity, 0.88)
            XCTAssertGreaterThan(hc.legendInnerRingOpacity, standard.legendInnerRingOpacity)
            XCTAssertGreaterThan(hc.legendOuterRingOpacity, standard.legendOuterRingOpacity)
            XCTAssertGreaterThan(hc.legendRingWidth, standard.legendRingWidth)
            XCTAssertGreaterThan(hc.sourceBadgeBorderOpacity, standard.sourceBadgeBorderOpacity)
            XCTAssertGreaterThanOrEqual(hc.sourceBadgeBorderOpacity, 0.65)
            XCTAssertGreaterThan(hc.sourceBadgeBorderWidth, standard.sourceBadgeBorderWidth)
            XCTAssertGreaterThanOrEqual(hc.sourceBadgeBorderWidth, 1.0)
        }
    }

    func test_appConstellationView_chromeStyle_highContrastDifferentiatesDarkAndLightPolarity() {
        let hcDark = AppConstellationView.chromeStyle(highContrast: true, isDark: true)
        let hcLight = AppConstellationView.chromeStyle(highContrast: true, isDark: false)

        XCTAssertNotEqual(hcDark, hcLight)
        XCTAssertTrue(hcDark.stageBorderBottomUsesLightInk)
        XCTAssertFalse(hcLight.stageBorderBottomUsesLightInk)

        XCTAssertEqual(hcDark.innerOrbitOpacity, 0.34, accuracy: 0.0001)
        XCTAssertEqual(hcLight.innerOrbitOpacity, 0.38, accuracy: 0.0001)
        XCTAssertEqual(hcDark.outerOrbitOpacity, 0.30, accuracy: 0.0001)
        XCTAssertEqual(hcLight.outerOrbitOpacity, 0.34, accuracy: 0.0001)
        XCTAssertEqual(hcDark.orbitLineWidth, 1.25, accuracy: 0.0001)
        XCTAssertEqual(hcLight.orbitLineWidth, 1.25, accuracy: 0.0001)

        XCTAssertEqual(hcDark.stageBorderTopOpacity, 0.62, accuracy: 0.0001)
        XCTAssertEqual(hcLight.stageBorderTopOpacity, 0.54, accuracy: 0.0001)
        XCTAssertEqual(hcDark.stageBorderMidOpacity, 0.44, accuracy: 0.0001)
        XCTAssertEqual(hcLight.stageBorderMidOpacity, 0.38, accuracy: 0.0001)
        XCTAssertEqual(hcDark.stageBorderBottomOpacity, 0.40, accuracy: 0.0001)
        XCTAssertEqual(hcLight.stageBorderBottomOpacity, 0.48, accuracy: 0.0001)
        XCTAssertEqual(hcDark.stageBorderWidth, 1.5, accuracy: 0.0001)
        XCTAssertEqual(hcLight.stageBorderWidth, 1.5, accuracy: 0.0001)

        XCTAssertEqual(hcDark.footerBackgroundOpacity, 0.34, accuracy: 0.0001)
        XCTAssertEqual(hcLight.footerBackgroundOpacity, 0.38, accuracy: 0.0001)
        XCTAssertEqual(hcDark.footerDividerOpacity, 0.34, accuracy: 0.0001)
        XCTAssertEqual(hcLight.footerDividerOpacity, 0.38, accuracy: 0.0001)
        XCTAssertEqual(hcDark.footerDividerHeight, 1.0, accuracy: 0.0001)
        XCTAssertEqual(hcLight.footerDividerHeight, 1.0, accuracy: 0.0001)

        XCTAssertEqual(hcDark.selectionHaloWidth, 2.25, accuracy: 0.0001)
        XCTAssertEqual(hcLight.selectionHaloWidth, 2.25, accuracy: 0.0001)
        XCTAssertEqual(hcDark.secondaryTextOpacity, 0.88, accuracy: 0.0001)
        XCTAssertEqual(hcLight.secondaryTextOpacity, 0.90, accuracy: 0.0001)
        XCTAssertEqual(hcDark.legendInnerRingOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(hcLight.legendInnerRingOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(hcDark.legendOuterRingOpacity, 0.80, accuracy: 0.0001)
        XCTAssertEqual(hcLight.legendOuterRingOpacity, 0.80, accuracy: 0.0001)
        XCTAssertEqual(hcDark.legendRingWidth, 1.25, accuracy: 0.0001)
        XCTAssertEqual(hcLight.legendRingWidth, 1.25, accuracy: 0.0001)
    }

    func test_appConstellationView_sourceColorComponents_meetWCAGContrastOnDarkStageAndBadgeFill() {
        // Lightest actual rendered footer surface: top of the smoked stage gradient
        // (0.13, 0.145, 0.175) darkened by footerBackgroundOpacity (0.18 std -> #1E2128,
        // 0.34 HC Dark -> #181A20). Using the actual rendered surface prevents looser thresholds.
        let stdFooterAlpha = AppConstellationView.chromeStyle(highContrast: false, isDark: true).footerBackgroundOpacity
        let hcFooterAlpha = AppConstellationView.chromeStyle(highContrast: true, isDark: true).footerBackgroundOpacity
        let stdFooterBG = (
            r: 0.13 * (1.0 - stdFooterAlpha),
            g: 0.145 * (1.0 - stdFooterAlpha),
            b: 0.175 * (1.0 - stdFooterAlpha)
        )
        let hcFooterBG = (
            r: 0.13 * (1.0 - hcFooterAlpha),
            g: 0.145 * (1.0 - hcFooterAlpha),
            b: 0.175 * (1.0 - hcFooterAlpha)
        )
        let stdFooterLum = IdentityColor.relativeLuminance(srgbR: stdFooterBG.r, srgbG: stdFooterBG.g, srgbB: stdFooterBG.b)
        let hcFooterLum = IdentityColor.relativeLuminance(srgbR: hcFooterBG.r, srgbG: hcFooterBG.g, srgbB: hcFooterBG.b)

        func composite(_ fg: (r: Double, g: Double, b: Double), alpha: Double, over bg: (r: Double, g: Double, b: Double)) -> Double {
            let r = fg.r * alpha + bg.r * (1.0 - alpha)
            let g = fg.g * alpha + bg.g * (1.0 - alpha)
            let b = fg.b * alpha + bg.b * (1.0 - alpha)
            return IdentityColor.relativeLuminance(srgbR: r, srgbG: g, srgbB: b)
        }

        let cases: [(source: SlotSource, isSlotted: Bool, label: String)] = [
            (.pinned, true, "pinned"),
            (.mfu, true, "mfu"),
            (.mru, true, "mru"),
            (.openApp, true, "openApp"),
            (.empty, true, "empty-slotted"),
            (.pinned, false, "runner-up (unslotted pinned)"),
            (.empty, false, "runner-up (unslotted empty)"),
        ]

        for entry in cases {
            let std = AppConstellationView.sourceColorComponents(
                for: entry.source,
                isSlotted: entry.isSlotted,
                highContrast: false
            )
            let hc = AppConstellationView.sourceColorComponents(
                for: entry.source,
                isSlotted: entry.isSlotted,
                highContrast: true
            )

            let stdLum = IdentityColor.relativeLuminance(srgbR: std.r, srgbG: std.g, srgbB: std.b)
            let hcLum = IdentityColor.relativeLuminance(srgbR: hc.r, srgbG: hc.g, srgbB: hc.b)

            // Standard mode: WCAG-AA (>= 4.5:1) against the rendered dark footer and 0.16 badge fill.
            let stdVsFooter = IdentityColor.wcagContrastRatio(stdLum, stdFooterLum)
            let stdVsPill = IdentityColor.wcagContrastRatio(stdLum, composite(std, alpha: 0.16, over: stdFooterBG))
            XCTAssertGreaterThanOrEqual(
                stdVsFooter,
                4.5,
                "\(entry.label) standard contrast vs rendered footer must meet WCAG-AA (got \(stdVsFooter))"
            )
            XCTAssertGreaterThanOrEqual(
                stdVsPill,
                4.5,
                "\(entry.label) standard contrast vs 0.16 badge fill must meet WCAG-AA (got \(stdVsPill))"
            )

            // High Contrast mode: WCAG-AAA (>= 7.0:1) against rendered footer and >= 4.5:1 against badge fill.
            let hcVsFooter = IdentityColor.wcagContrastRatio(hcLum, hcFooterLum)
            let hcVsPill = IdentityColor.wcagContrastRatio(hcLum, composite(hc, alpha: 0.16, over: hcFooterBG))
            XCTAssertGreaterThanOrEqual(
                hcVsFooter,
                7.0,
                "\(entry.label) high-contrast ratio vs rendered footer must meet WCAG-AAA (got \(hcVsFooter))"
            )
            XCTAssertGreaterThanOrEqual(
                hcVsPill,
                4.5,
                "\(entry.label) high-contrast ratio vs 0.16 badge fill over #111316 must meet WCAG-AA (got \(hcVsPill))"
            )
            XCTAssertGreaterThan(
                hcLum,
                stdLum,
                "\(entry.label) high-contrast tint must be brighter than standard on the dark stage"
            )
        }
    }

    // MARK: - ArcWindowCapsule.chromeStyle

    func test_arcWindowCapsule_chromeStyle_preservesDefaultsWhenHighContrastOff() {
        let idleNormal = ArcWindowCapsule.chromeStyle(
            highContrast: false,
            isSelected: false,
            isMinimized: false
        )
        XCTAssertEqual(idleNormal.borderWidth, 0.75, accuracy: 0.0001)
        XCTAssertEqual(idleNormal.foregroundOpacity, 1.0, accuracy: 0.0001)

        let selectedNormal = ArcWindowCapsule.chromeStyle(
            highContrast: false,
            isSelected: true,
            isMinimized: false
        )
        XCTAssertEqual(selectedNormal.borderWidth, 1.2, accuracy: 0.0001)
        XCTAssertEqual(selectedNormal.foregroundOpacity, 1.0, accuracy: 0.0001)

        let idleMinimized = ArcWindowCapsule.chromeStyle(
            highContrast: false,
            isSelected: false,
            isMinimized: true
        )
        XCTAssertEqual(idleMinimized.borderWidth, 0.75, accuracy: 0.0001)
        XCTAssertEqual(idleMinimized.foregroundOpacity, 0.72, accuracy: 0.0001)

        let selectedMinimized = ArcWindowCapsule.chromeStyle(
            highContrast: false,
            isSelected: true,
            isMinimized: true
        )
        XCTAssertEqual(selectedMinimized.borderWidth, 1.2, accuracy: 0.0001)
        XCTAssertEqual(selectedMinimized.foregroundOpacity, 1.0, accuracy: 0.0001)
    }

    func test_arcWindowCapsule_chromeStyle_highContrastStrengthensBordersAndMinimizedOpacity() {
        let hcIdleNormal = ArcWindowCapsule.chromeStyle(
            highContrast: true,
            isSelected: false,
            isMinimized: false
        )
        XCTAssertEqual(hcIdleNormal.borderWidth, 1.25, accuracy: 0.0001)
        XCTAssertEqual(hcIdleNormal.foregroundOpacity, 1.0, accuracy: 0.0001)

        let hcSelectedNormal = ArcWindowCapsule.chromeStyle(
            highContrast: true,
            isSelected: true,
            isMinimized: false
        )
        XCTAssertEqual(hcSelectedNormal.borderWidth, 1.5, accuracy: 0.0001)
        XCTAssertEqual(hcSelectedNormal.foregroundOpacity, 1.0, accuracy: 0.0001)

        let stdIdleMinimized = ArcWindowCapsule.chromeStyle(
            highContrast: false,
            isSelected: false,
            isMinimized: true
        )
        let hcIdleMinimized = ArcWindowCapsule.chromeStyle(
            highContrast: true,
            isSelected: false,
            isMinimized: true
        )
        XCTAssertEqual(hcIdleMinimized.borderWidth, 1.25, accuracy: 0.0001)
        XCTAssertEqual(hcIdleMinimized.foregroundOpacity, 0.90, accuracy: 0.0001)
        XCTAssertGreaterThan(hcIdleMinimized.foregroundOpacity, stdIdleMinimized.foregroundOpacity)
        XCTAssertGreaterThan(hcIdleMinimized.borderWidth, stdIdleMinimized.borderWidth)

        let hcSelectedMinimized = ArcWindowCapsule.chromeStyle(
            highContrast: true,
            isSelected: true,
            isMinimized: true
        )
        XCTAssertEqual(hcSelectedMinimized.borderWidth, 1.5, accuracy: 0.0001)
        XCTAssertEqual(hcSelectedMinimized.foregroundOpacity, 1.0, accuracy: 0.0001)
    }

    // MARK: - StudioWidgets.agentPillChromeStyle

    func test_studioWidgets_agentPillChromeStyle_preservesDefaultsWhenHighContrastOff() {
        let standard = StudioWidgets.agentPillChromeStyle(highContrast: false)
        XCTAssertEqual(standard.glassBackingOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(standard.fallbackBackingOpacity, 0.48, accuracy: 0.0001)
        XCTAssertEqual(standard.borderOpacity, 0.22, accuracy: 0.0001)
        XCTAssertEqual(standard.borderWidth, 0.8, accuracy: 0.0001)
        XCTAssertEqual(standard.statusTextOpacity, 0.88, accuracy: 0.0001)
    }

    func test_studioWidgets_agentPillChromeStyle_highContrastBoostsBackingBorderAndStatusInk() {
        let standard = StudioWidgets.agentPillChromeStyle(highContrast: false)
        let hc = StudioWidgets.agentPillChromeStyle(highContrast: true)

        XCTAssertGreaterThan(
            hc.glassBackingOpacity,
            standard.glassBackingOpacity,
            "High Contrast StudioWidgets.agentPill must layer a dark sibling backing plate above Liquid Glass"
        )
        XCTAssertGreaterThanOrEqual(hc.glassBackingOpacity, 0.75)
        XCTAssertGreaterThan(
            hc.fallbackBackingOpacity,
            standard.fallbackBackingOpacity,
            "High Contrast StudioWidgets.agentPill must strengthen macOS 13–25 backing opacity"
        )
        XCTAssertGreaterThanOrEqual(hc.fallbackBackingOpacity, 0.80)
        XCTAssertGreaterThan(hc.borderOpacity, standard.borderOpacity)
        XCTAssertGreaterThanOrEqual(hc.borderOpacity, 0.65)
        XCTAssertEqual(hc.borderWidth, 1.5, accuracy: 0.0001)
        XCTAssertGreaterThan(hc.borderWidth, standard.borderWidth)
        XCTAssertGreaterThan(hc.statusTextOpacity, standard.statusTextOpacity)
        XCTAssertGreaterThanOrEqual(hc.statusTextOpacity, 0.94)
    }

    // MARK: - HoneycombLensView.microLabelChromeStyle

    func test_honeycombLensView_microLabelChromeStyle_preservesDefaultsWhenHighContrastOff() {
        let standard = HoneycombLensView.microLabelChromeStyle(highContrast: false)
        XCTAssertEqual(standard.backingOpacity, 0.52, accuracy: 0.0001)
        XCTAssertEqual(standard.borderOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(standard.borderWidth, 0.0, accuracy: 0.0001)
        XCTAssertEqual(standard.textOpacity, 0.96, accuracy: 0.0001)
    }

    func test_honeycombLensView_microLabelChromeStyle_highContrastBoostsBackingBorderAndInk() {
        let standard = HoneycombLensView.microLabelChromeStyle(highContrast: false)
        let hc = HoneycombLensView.microLabelChromeStyle(highContrast: true)

        XCTAssertEqual(hc.backingOpacity, 0.86, accuracy: 0.0001)
        XCTAssertEqual(hc.borderOpacity, 0.58, accuracy: 0.0001)
        XCTAssertEqual(hc.borderWidth, 1.0, accuracy: 0.0001)
        XCTAssertEqual(hc.textOpacity, 1.0, accuracy: 0.0001)

        XCTAssertGreaterThan(hc.backingOpacity, standard.backingOpacity)
        XCTAssertGreaterThan(hc.borderOpacity, standard.borderOpacity)
        XCTAssertGreaterThan(hc.borderWidth, standard.borderWidth)
        XCTAssertGreaterThan(hc.textOpacity, standard.textOpacity)
    }

    // MARK: - EmptySlotMark & WheelChrome empty-slot tokens

    func test_emptySlotMark_strokeWidthAndWheelChromeEmptyTokens_highContrastBoostInDarkAndLightModes() {
        XCTAssertEqual(EmptySlotMark.strokeWidth(highContrast: false), 1.0, accuracy: 0.0001)
        XCTAssertEqual(EmptySlotMark.strokeWidth(highContrast: true), 1.35, accuracy: 0.0001)
        XCTAssertGreaterThan(
            EmptySlotMark.strokeWidth(highContrast: true),
            EmptySlotMark.strokeWidth(highContrast: false)
        )

        func sRGB(_ color: Color) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
            let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
            return (ns.redComponent, ns.greenComponent, ns.blueComponent, ns.alphaComponent)
        }

        for isDark in [true, false] {
            let standard = WheelChrome(isDark: isDark, highContrast: false)
            let hc = WheelChrome(isDark: isDark, highContrast: true)

            let stdStroke = sRGB(standard.emptyMarkStroke)
            let hcStroke = sRGB(hc.emptyMarkStroke)
            let stdStrokeActive = sRGB(standard.emptyMarkStrokeActive)
            let hcStrokeActive = sRGB(hc.emptyMarkStrokeActive)
            let stdText = sRGB(standard.emptyMarkText)
            let hcText = sRGB(hc.emptyMarkText)
            let stdTextActive = sRGB(standard.emptyMarkTextActive)
            let hcTextActive = sRGB(hc.emptyMarkTextActive)

            let expectedInk: CGFloat = isDark ? 1.0 : 0.0
            for sample in [stdStroke, hcStroke, stdStrokeActive, hcStrokeActive, stdText, hcText, stdTextActive, hcTextActive] {
                XCTAssertEqual(sample.r, expectedInk, accuracy: 0.01, "ink polarity mismatch (isDark=\(isDark))")
                XCTAssertEqual(sample.g, expectedInk, accuracy: 0.01, "ink polarity mismatch (isDark=\(isDark))")
                XCTAssertEqual(sample.b, expectedInk, accuracy: 0.01, "ink polarity mismatch (isDark=\(isDark))")
            }

            XCTAssertEqual(stdStroke.a, isDark ? 0.24 : 0.32, accuracy: 0.01)
            XCTAssertEqual(hcStroke.a, 0.55, accuracy: 0.01)
            XCTAssertGreaterThan(hcStroke.a, stdStroke.a)

            XCTAssertEqual(stdStrokeActive.a, isDark ? 0.42 : 0.50, accuracy: 0.01)
            XCTAssertEqual(hcStrokeActive.a, 0.85, accuracy: 0.01)
            XCTAssertGreaterThan(hcStrokeActive.a, stdStrokeActive.a)

            XCTAssertEqual(stdText.a, isDark ? 0.42 : 0.45, accuracy: 0.01)
            XCTAssertEqual(hcText.a, 0.72, accuracy: 0.01)
            XCTAssertGreaterThan(hcText.a, stdText.a)

            XCTAssertEqual(stdTextActive.a, isDark ? 0.68 : 0.70, accuracy: 0.01)
            XCTAssertEqual(hcTextActive.a, 0.95, accuracy: 0.01)
            XCTAssertGreaterThan(hcTextActive.a, stdTextActive.a)
        }
    }

    // MARK: - WheelChrome.failedLabelText WCAG contrast

    func test_wheelChrome_failedLabelText_meetsWCAGContrastAcrossAllFourQuadrants() throws {
        let lightHCBacking = GlassChipBackground.chromeStyle(highContrast: true, isDark: false).glassBackingOpacity
        let darkHCBacking = GlassChipBackground.chromeStyle(highContrast: true, isDark: true).glassBackingOpacity

        // Worst-case effective backing surfaces for the floating label chip:
        // - Light standard: translucent light HUD plate with 0.05 black legacy tint (~0.88) & pure white (1.0).
        // - Light HC: white plate at glassBackingOpacity (0.92) over black -> 0.92.
        // - Dark standard: translucent dark HUD plate with 0.06 white legacy tint (~0.21) & pure black (0.0).
        // - Dark HC: black plate at glassBackingOpacity (0.82) over pure white -> 1.0 - 0.82 = 0.18.
        let lightStdPlate = IdentityColor.relativeLuminance(srgbR: 0.88, srgbG: 0.88, srgbB: 0.88)
        let lightWhite = IdentityColor.relativeLuminance(srgbR: 1.0, srgbG: 1.0, srgbB: 1.0)
        let lightHCPlate = IdentityColor.relativeLuminance(srgbR: lightHCBacking, srgbG: lightHCBacking, srgbB: lightHCBacking)
        let darkStdPlate = IdentityColor.relativeLuminance(srgbR: 0.21, srgbG: 0.21, srgbB: 0.21)
        let darkBlack = IdentityColor.relativeLuminance(srgbR: 0.0, srgbG: 0.0, srgbB: 0.0)
        let darkHCWorst = 1.0 - darkHCBacking
        let darkHCPlate = IdentityColor.relativeLuminance(srgbR: darkHCWorst, srgbG: darkHCWorst, srgbB: darkHCWorst)

        let cases: [(isDark: Bool, highContrast: Bool, minRatio: Double, plates: [(String, Double)])] = [
            (false, false, 4.5, [("white", lightWhite), ("light HUD 0.88", lightStdPlate)]),
            (false, true,  7.0, [("white", lightWhite), ("light HC 0.92", lightHCPlate)]),
            (true,  false, 4.5, [("black", darkBlack),  ("dark HUD 0.21", darkStdPlate)]),
            (true,  true,  7.0, [("black", darkBlack),  ("dark HC 0.18", darkHCPlate)]),
        ]

        for entry in cases {
            let chrome = WheelChrome(isDark: entry.isDark, highContrast: entry.highContrast)
            let rgb = chrome.failedLabelTextRGB
            let staticRGB = WheelChrome.failedLabelTextRGB(isDark: entry.isDark, highContrast: entry.highContrast)
            XCTAssertEqual(rgb.r, staticRGB.r, accuracy: 0.0001)
            XCTAssertEqual(rgb.g, staticRGB.g, accuracy: 0.0001)
            XCTAssertEqual(rgb.b, staticRGB.b, accuracy: 0.0001)

            let resolved = try XCTUnwrap(NSColor(chrome.failedLabelText).usingColorSpace(.sRGB))
            XCTAssertEqual(Double(resolved.redComponent), rgb.r, accuracy: 0.01)
            XCTAssertEqual(Double(resolved.greenComponent), rgb.g, accuracy: 0.01)
            XCTAssertEqual(Double(resolved.blueComponent), rgb.b, accuracy: 0.01)
            XCTAssertEqual(Double(resolved.alphaComponent), 1.0, accuracy: 0.01)

            let fgLum = IdentityColor.relativeLuminance(srgbR: rgb.r, srgbG: rgb.g, srgbB: rgb.b)
            for (plateName, bgLum) in entry.plates {
                let ratio = IdentityColor.wcagContrastRatio(fgLum, bgLum)
                XCTAssertGreaterThanOrEqual(
                    ratio,
                    entry.minRatio,
                    "failedLabelText (isDark=\(entry.isDark), hc=\(entry.highContrast)) vs \(plateName) must be >= \(entry.minRatio):1 (got \(ratio))"
                )
            }
        }

        // High Contrast must push luminance further from its backing than Standard.
        let lightStdRGB = WheelChrome.failedLabelTextRGB(isDark: false, highContrast: false)
        let lightHCRGB = WheelChrome.failedLabelTextRGB(isDark: false, highContrast: true)
        XCTAssertLessThan(
            IdentityColor.relativeLuminance(srgbR: lightHCRGB.r, srgbG: lightHCRGB.g, srgbB: lightHCRGB.b),
            IdentityColor.relativeLuminance(srgbR: lightStdRGB.r, srgbG: lightStdRGB.g, srgbB: lightStdRGB.b)
        )

        let darkStdRGB = WheelChrome.failedLabelTextRGB(isDark: true, highContrast: false)
        let darkHCRGB = WheelChrome.failedLabelTextRGB(isDark: true, highContrast: true)
        XCTAssertGreaterThan(
            IdentityColor.relativeLuminance(srgbR: darkHCRGB.r, srgbG: darkHCRGB.g, srgbB: darkHCRGB.b),
            IdentityColor.relativeLuminance(srgbR: darkStdRGB.r, srgbG: darkStdRGB.g, srgbB: darkStdRGB.b)
        )
    }

    // MARK: - HoneycombLensView.selectionRingChromeStyle

    func test_honeycombLensView_selectionRingChromeStyle_disabledWhenStandardOrIdle() {
        let standardCombinations: [(Bool, Bool, Bool)] = [
            (false, false, false),
            (true, false, false),
            (false, true, false),
            (false, false, true),
            (true, true, false),
            (true, true, true),
        ]
        for (isSelected, isHovered, isCommitting) in standardCombinations {
            let style = HoneycombLensView.selectionRingChromeStyle(
                highContrast: false,
                isSelected: isSelected,
                isHovered: isHovered,
                isCommitting: isCommitting
            )
            XCTAssertFalse(style.showsRing)
            XCTAssertEqual(style.outerLineWidth, 0.0, accuracy: 0.0001)
            XCTAssertEqual(style.outerOpacity, 0.0, accuracy: 0.0001)
            XCTAssertEqual(style.innerLineWidth, 0.0, accuracy: 0.0001)
            XCTAssertEqual(style.innerOpacity, 0.0, accuracy: 0.0001)
            XCTAssertEqual(style.outset, 0.0, accuracy: 0.0001)
        }

        let hcIdle = HoneycombLensView.selectionRingChromeStyle(
            highContrast: true,
            isSelected: false,
            isHovered: false,
            isCommitting: false
        )
        XCTAssertFalse(hcIdle.showsRing)
        XCTAssertEqual(hcIdle.outerLineWidth, 0.0, accuracy: 0.0001)
        XCTAssertEqual(hcIdle.outerOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(hcIdle.innerLineWidth, 0.0, accuracy: 0.0001)
        XCTAssertEqual(hcIdle.innerOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(hcIdle.outset, 0.0, accuracy: 0.0001)
    }

    func test_honeycombLensView_selectionRingChromeStyle_highContrastActiveStates() {
        let hovered = HoneycombLensView.selectionRingChromeStyle(
            highContrast: true,
            isSelected: false,
            isHovered: true,
            isCommitting: false
        )
        XCTAssertTrue(hovered.showsRing)
        XCTAssertEqual(hovered.outerLineWidth, 3.5, accuracy: 0.0001)
        XCTAssertEqual(hovered.outerOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(hovered.innerLineWidth, 1.75, accuracy: 0.0001)
        XCTAssertEqual(hovered.innerOpacity, 0.85, accuracy: 0.0001)
        XCTAssertGreaterThan(hovered.outerLineWidth, hovered.innerLineWidth)
        XCTAssertGreaterThan(hovered.outset, 0.0)

        let selected = HoneycombLensView.selectionRingChromeStyle(
            highContrast: true,
            isSelected: true,
            isHovered: false,
            isCommitting: false
        )
        XCTAssertTrue(selected.showsRing)
        XCTAssertEqual(selected.outerLineWidth, 4.0, accuracy: 0.0001)
        XCTAssertEqual(selected.outerOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(selected.innerLineWidth, 2.25, accuracy: 0.0001)
        XCTAssertEqual(selected.innerOpacity, 0.96, accuracy: 0.0001)
        XCTAssertGreaterThan(selected.outerLineWidth, selected.innerLineWidth)
        XCTAssertGreaterThan(selected.innerOpacity, hovered.innerOpacity)
        XCTAssertGreaterThan(selected.innerLineWidth, hovered.innerLineWidth)

        let committing = HoneycombLensView.selectionRingChromeStyle(
            highContrast: true,
            isSelected: true,
            isHovered: false,
            isCommitting: true
        )
        XCTAssertTrue(committing.showsRing)
        XCTAssertEqual(committing.outerLineWidth, 4.0, accuracy: 0.0001)
        XCTAssertEqual(committing.outerOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(committing.innerLineWidth, 2.25, accuracy: 0.0001)
        XCTAssertEqual(committing.innerOpacity, 1.0, accuracy: 0.0001)
        XCTAssertGreaterThan(committing.innerOpacity, selected.innerOpacity)
    }

    // MARK: - HoneycombLensView.runningDotChromeStyle

    func test_honeycombLensView_runningDotChromeStyle_standardVsHighContrast() {
        let standard = HoneycombLensView.runningDotChromeStyle(highContrast: false)
        XCTAssertEqual(standard.sizeScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(standard.borderWidth, 0.0, accuracy: 0.0001)
        XCTAssertEqual(standard.borderOpacity, 0.0, accuracy: 0.0001)

        let hc = HoneycombLensView.runningDotChromeStyle(highContrast: true)
        XCTAssertEqual(hc.sizeScale, 1.25, accuracy: 0.0001)
        XCTAssertEqual(hc.borderWidth, 1.5, accuracy: 0.0001)
        XCTAssertEqual(hc.borderOpacity, 0.88, accuracy: 0.0001)
        XCTAssertGreaterThan(hc.sizeScale, standard.sizeScale)
        XCTAssertGreaterThan(hc.borderWidth, standard.borderWidth)
        XCTAssertGreaterThan(hc.borderOpacity, standard.borderOpacity)
    }

    // MARK: - HoneycombLensView Reduce Transparency glow suppression & focus chrome (Wave-159 F4)

    func test_honeycombLensView_reduceTransparency_suppressesAmbientAndRunningDotGlows() {
        XCTAssertTrue(HoneycombLensView.showsIconAmbientGlow(reduceTransparency: false))
        XCTAssertFalse(HoneycombLensView.showsIconAmbientGlow(reduceTransparency: true))

        XCTAssertTrue(HoneycombLensView.showsRunningDotGlow(reduceTransparency: false))
        XCTAssertFalse(HoneycombLensView.showsRunningDotGlow(reduceTransparency: true))
    }

    func test_honeycombLensView_selectionRingChromeStyle_reduceTransparencyActiveAndIdleStates() {
        // Idle remains off even under Reduce Transparency (with or without High Contrast).
        for highContrast in [false, true] {
            let idle = HoneycombLensView.selectionRingChromeStyle(
                highContrast: highContrast,
                reduceTransparency: true,
                isSelected: false,
                isHovered: false,
                isCommitting: false
            )
            XCTAssertFalse(idle.showsRing)
            XCTAssertEqual(idle.outerLineWidth, 0.0, accuracy: 0.0001)
            XCTAssertEqual(idle.outerOpacity, 0.0, accuracy: 0.0001)
            XCTAssertEqual(idle.innerLineWidth, 0.0, accuracy: 0.0001)
            XCTAssertEqual(idle.innerOpacity, 0.0, accuracy: 0.0001)
            XCTAssertEqual(idle.outset, 0.0, accuracy: 0.0001)
        }

        // Standard mode (both flags false) remains completely disabled.
        let standardSelected = HoneycombLensView.selectionRingChromeStyle(
            highContrast: false,
            reduceTransparency: false,
            isSelected: true,
            isHovered: false,
            isCommitting: false
        )
        XCTAssertFalse(standardSelected.showsRing)

        // Reduce Transparency without High Contrast enables a crisp focus/selection ring.
        let rtHovered = HoneycombLensView.selectionRingChromeStyle(
            highContrast: false,
            reduceTransparency: true,
            isSelected: false,
            isHovered: true,
            isCommitting: false
        )
        XCTAssertTrue(rtHovered.showsRing)
        XCTAssertEqual(rtHovered.outerLineWidth, 2.5, accuracy: 0.0001)
        XCTAssertEqual(rtHovered.outerOpacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(rtHovered.innerLineWidth, 1.25, accuracy: 0.0001)
        XCTAssertEqual(rtHovered.innerOpacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(rtHovered.outset, 2.5, accuracy: 0.0001)

        let rtSelected = HoneycombLensView.selectionRingChromeStyle(
            highContrast: false,
            reduceTransparency: true,
            isSelected: true,
            isHovered: false,
            isCommitting: false
        )
        XCTAssertTrue(rtSelected.showsRing)
        XCTAssertEqual(rtSelected.outerLineWidth, 3.0, accuracy: 0.0001)
        XCTAssertEqual(rtSelected.outerOpacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(rtSelected.innerLineWidth, 1.5, accuracy: 0.0001)
        XCTAssertEqual(rtSelected.innerOpacity, 0.88, accuracy: 0.0001)
        XCTAssertEqual(rtSelected.outset, 3.5, accuracy: 0.0001)
        XCTAssertGreaterThan(rtSelected.outerLineWidth, rtHovered.outerLineWidth)
        XCTAssertGreaterThan(rtSelected.innerLineWidth, rtHovered.innerLineWidth)
        XCTAssertGreaterThan(rtSelected.innerOpacity, rtHovered.innerOpacity)
        XCTAssertGreaterThan(rtSelected.outset, rtHovered.outset)

        let rtCommitting = HoneycombLensView.selectionRingChromeStyle(
            highContrast: false,
            reduceTransparency: true,
            isSelected: false,
            isHovered: false,
            isCommitting: true
        )
        XCTAssertTrue(rtCommitting.showsRing)
        XCTAssertEqual(rtCommitting.outerLineWidth, 3.0, accuracy: 0.0001)
        XCTAssertEqual(rtCommitting.outerOpacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(rtCommitting.innerLineWidth, 1.5, accuracy: 0.0001)
        XCTAssertEqual(rtCommitting.innerOpacity, 0.96, accuracy: 0.0001)
        XCTAssertEqual(rtCommitting.outset, 3.5, accuracy: 0.0001)
        XCTAssertGreaterThan(rtCommitting.innerOpacity, rtSelected.innerOpacity)

        // When High Contrast is also active, exact High Contrast tokens take precedence.
        for (isSelected, isHovered, isCommitting) in [(false, true, false), (true, false, false), (true, false, true)] {
            let hcOnly = HoneycombLensView.selectionRingChromeStyle(
                highContrast: true,
                reduceTransparency: false,
                isSelected: isSelected,
                isHovered: isHovered,
                isCommitting: isCommitting
            )
            let hcAndRT = HoneycombLensView.selectionRingChromeStyle(
                highContrast: true,
                reduceTransparency: true,
                isSelected: isSelected,
                isHovered: isHovered,
                isCommitting: isCommitting
            )
            XCTAssertEqual(hcAndRT, hcOnly)
        }
    }

    func test_honeycombLensView_runningDotChromeStyle_reduceTransparencyAddsCrispBorder() {
        let standard = HoneycombLensView.runningDotChromeStyle(
            highContrast: false,
            reduceTransparency: false
        )
        XCTAssertEqual(standard.sizeScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(standard.borderWidth, 0.0, accuracy: 0.0001)
        XCTAssertEqual(standard.borderOpacity, 0.0, accuracy: 0.0001)

        let reduceTransparencyOnly = HoneycombLensView.runningDotChromeStyle(
            highContrast: false,
            reduceTransparency: true
        )
        XCTAssertEqual(reduceTransparencyOnly.sizeScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(reduceTransparencyOnly.borderWidth, 1.0, accuracy: 0.0001)
        XCTAssertEqual(reduceTransparencyOnly.borderOpacity, 0.72, accuracy: 0.0001)
        XCTAssertGreaterThan(reduceTransparencyOnly.borderWidth, standard.borderWidth)
        XCTAssertGreaterThan(reduceTransparencyOnly.borderOpacity, standard.borderOpacity)

        let highContrastOnly = HoneycombLensView.runningDotChromeStyle(
            highContrast: true,
            reduceTransparency: false
        )
        let highContrastAndRT = HoneycombLensView.runningDotChromeStyle(
            highContrast: true,
            reduceTransparency: true
        )
        XCTAssertEqual(highContrastAndRT, highContrastOnly)
        XCTAssertEqual(highContrastAndRT.sizeScale, 1.25, accuracy: 0.0001)
        XCTAssertEqual(highContrastAndRT.borderWidth, 1.5, accuracy: 0.0001)
        XCTAssertEqual(highContrastAndRT.borderOpacity, 0.88, accuracy: 0.0001)
    }

    // MARK: - StudioWidgets.clockChromeStyle

    func test_studioWidgets_clockChromeStyle_standardVsHighContrast() {
        let standard = StudioWidgets.clockChromeStyle(highContrast: false)
        XCTAssertEqual(standard.backingOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(standard.borderOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(standard.borderWidth, 0.0, accuracy: 0.0001)
        XCTAssertFalse(standard.usesMediumWeight)
        XCTAssertEqual(standard.shadowOpacity, 0.42, accuracy: 0.0001)

        let hc = StudioWidgets.clockChromeStyle(highContrast: true)
        XCTAssertEqual(hc.backingOpacity, 0.78, accuracy: 0.0001)
        XCTAssertEqual(hc.borderOpacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(hc.borderWidth, 1.5, accuracy: 0.0001)
        XCTAssertTrue(hc.usesMediumWeight)
        XCTAssertEqual(hc.shadowOpacity, 0.65, accuracy: 0.0001)

        XCTAssertGreaterThan(hc.backingOpacity, standard.backingOpacity)
        XCTAssertGreaterThan(hc.borderOpacity, standard.borderOpacity)
        XCTAssertGreaterThan(hc.borderWidth, standard.borderWidth)
        XCTAssertGreaterThan(hc.shadowOpacity, standard.shadowOpacity)

        // Verify white clock digits over the HC smoked backing achieve WCAG-AAA (>= 7.0:1)
        // even against a pure-white background.
        let worstBgChannel = 1.0 - hc.backingOpacity
        let worstBgLum = IdentityColor.relativeLuminance(
            srgbR: worstBgChannel,
            srgbG: worstBgChannel,
            srgbB: worstBgChannel
        )
        let whiteLum = IdentityColor.relativeLuminance(srgbR: 1.0, srgbG: 1.0, srgbB: 1.0)
        let contrast = IdentityColor.wcagContrastRatio(whiteLum, worstBgLum)
        XCTAssertGreaterThanOrEqual(
            contrast,
            7.0,
            "High Contrast Studio Clock digits over worst-case white backdrop must meet WCAG-AAA (got \(contrast))"
        )
    }

    // MARK: - StudioWidgets.agentPillChromeStyle tint-free glassFillOpacity

    func test_studioWidgets_agentPillChromeStyle_glassFillOpacityPreservesScrimAndHCPlate() {
        let standard = StudioWidgets.agentPillChromeStyle(highContrast: false)
        let hc = StudioWidgets.agentPillChromeStyle(highContrast: true)

        XCTAssertEqual(standard.glassFillOpacity, 0.36, accuracy: 0.0001)
        XCTAssertEqual(hc.glassFillOpacity, 0.78, accuracy: 0.0001)
        XCTAssertGreaterThan(hc.glassFillOpacity, standard.glassFillOpacity)

        let worstBgChannel = 1.0 - hc.glassFillOpacity
        let worstBgLum = IdentityColor.relativeLuminance(
            srgbR: worstBgChannel,
            srgbG: worstBgChannel,
            srgbB: worstBgChannel
        )
        let whiteLum = IdentityColor.relativeLuminance(srgbR: 1.0, srgbG: 1.0, srgbB: 1.0)
        let contrast = IdentityColor.wcagContrastRatio(whiteLum, worstBgLum)
        XCTAssertGreaterThanOrEqual(
            contrast,
            7.0,
            "High Contrast StudioAgentPill text over worst-case white backdrop must meet WCAG-AAA (got \(contrast))"
        )
    }

    // MARK: - StudioWidgets.fullscreenButtonChromeStyle

    func test_studioWidgets_fullscreenButtonChromeStyle_standardVsHighContrastAndInteractive() {
        let standard = StudioWidgets.fullscreenButtonChromeStyle(highContrast: false)
        XCTAssertEqual(standard.glassFillOpacity, 0.26, accuracy: 0.0001)
        XCTAssertEqual(standard.fallbackFillOpacity, 0.56, accuracy: 0.0001)
        XCTAssertEqual(standard.borderOpacity, 0.32, accuracy: 0.0001)
        XCTAssertEqual(standard.borderWidth, 0.9, accuracy: 0.0001)
        XCTAssertEqual(standard.shadowOpacity, 0.35, accuracy: 0.0001)
        XCTAssertTrue(standard.isInteractiveGlass)

        let hc = StudioWidgets.fullscreenButtonChromeStyle(highContrast: true)
        XCTAssertEqual(hc.glassFillOpacity, 0.78, accuracy: 0.0001)
        XCTAssertEqual(hc.fallbackFillOpacity, 0.84, accuracy: 0.0001)
        XCTAssertEqual(hc.borderOpacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(hc.borderWidth, 1.5, accuracy: 0.0001)
        XCTAssertEqual(hc.shadowOpacity, 0.35, accuracy: 0.0001)
        XCTAssertTrue(
            hc.isInteractiveGlass,
            "Studio fullscreenButton must retain interactive Liquid Glass in High Contrast mode"
        )

        XCTAssertGreaterThan(hc.glassFillOpacity, standard.glassFillOpacity)
        XCTAssertGreaterThan(hc.fallbackFillOpacity, standard.fallbackFillOpacity)
        XCTAssertGreaterThan(hc.borderOpacity, standard.borderOpacity)
        XCTAssertGreaterThan(hc.borderWidth, standard.borderWidth)

        // Verify white glyph over HC fill plate achieves WCAG-AAA (>= 7.0:1)
        // even against a pure-white background.
        let worstBgChannel = 1.0 - hc.glassFillOpacity
        let worstBgLum = IdentityColor.relativeLuminance(
            srgbR: worstBgChannel,
            srgbG: worstBgChannel,
            srgbB: worstBgChannel
        )
        let whiteLum = IdentityColor.relativeLuminance(srgbR: 1.0, srgbG: 1.0, srgbB: 1.0)
        let contrast = IdentityColor.wcagContrastRatio(whiteLum, worstBgLum)
        XCTAssertGreaterThanOrEqual(
            contrast,
            7.0,
            "High Contrast Studio fullscreenButton icon over worst-case white backdrop must meet WCAG-AAA (got \(contrast))"
        )
    }

    // MARK: - GlassCompat.compatGlassBackground

    func test_compatGlassBackground_hostsCleanlyAcrossTintAndInteractiveModes() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let tints: [Color?] = [nil, Color.black.opacity(0.26), Color.accentColor.opacity(0.28)]
        for tint in tints {
            for interactive in [false, true] {
                for scheme: ColorScheme in [.dark, .light] {
                    let pill = Text("Edited")
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .compatGlassBackground(
                            .regularMaterial,
                            in: Capsule(style: .circular),
                            tint: tint,
                            interactive: interactive
                        )
                        .compatGlassEffectContainer()
                        .environment(\.colorScheme, scheme)

                    let hosting = NSHostingView(rootView: pill)
                    hosting.frame = NSRect(x: 0, y: 0, width: 120, height: 40)
                    hosting.layoutSubtreeIfNeeded()
                    XCTAssertGreaterThan(hosting.fittingSize.width, 0)
                    XCTAssertGreaterThan(hosting.fittingSize.height, 0)
                }
            }
        }
    }

    func test_compatGlassFallbackBackground_hostsAndPreservesTintAcrossAppearances() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let tints: [Color?] = [nil, Color.black.opacity(0.26), Color.accentColor.opacity(0.28)]
        for tint in tints {
            for scheme: ColorScheme in [.dark, .light] {
                let pill = Text("Edited")
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .compatGlassFallbackBackground(
                        .regularMaterial,
                        in: Capsule(style: .circular),
                        tint: tint
                    )
                    .environment(\.colorScheme, scheme)

                let hosting = NSHostingView(rootView: pill)
                hosting.frame = NSRect(x: 0, y: 0, width: 120, height: 40)
                hosting.layoutSubtreeIfNeeded()
                XCTAssertGreaterThan(hosting.fittingSize.width, 0)
                XCTAssertGreaterThan(hosting.fittingSize.height, 0)
            }
        }

        // Verify the fallback background visibly renders a non-nil tint layer over fallback.
        func centerPixelRGBA(tint: Color?) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
            let view = Color.clear
                .frame(width: 40, height: 24)
                .compatGlassFallbackBackground(
                    Color.white,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous),
                    tint: tint
                )
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let cg = try XCTUnwrap(renderer.cgImage)
            var pixel = [UInt8](repeating: 0, count: 4)
            let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            let ctx = try XCTUnwrap(CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.draw(cg, in: CGRect(x: -20, y: -12, width: 40, height: 24))
            return (pixel[0], pixel[1], pixel[2], pixel[3])
        }

        let untinted = try centerPixelRGBA(tint: nil)
        let tinted = try centerPixelRGBA(tint: Color(red: 0, green: 0, blue: 1).opacity(0.5))
        XCTAssertGreaterThan(untinted.r, 240, "Untinted white fallback should stay bright white")
        XCTAssertLessThan(tinted.r, untinted.r - 50, "Non-nil tint must be composited over the fallback fill")
        XCTAssertGreaterThan(tinted.b, tinted.r + 50, "Blue tint should shift fallback toward blue")
    }

    // MARK: - Batch 299: Direct .glassEffect inside GlassEffectContainer rendered contrast tests

    private func renderHostedBitmap<V: View>(
        _ view: V,
        size: NSSize,
        colorScheme: ColorScheme,
        settleDuration: TimeInterval = 0.05
    ) throws -> (fittingSize: NSSize, rep: NSBitmapImageRep) {
        let appearanceName: NSAppearance.Name = colorScheme == .dark ? .darkAqua : .aqua
        let appearance = NSAppearance(named: appearanceName)
        let panel = NSPanel(
            contentRect: NSRect(origin: NSPoint(x: -2000, y: -2000), size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.appearance = appearance

        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, colorScheme))
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        defer {
            panel.orderOut(nil)
            panel.contentView = nil
        }

        panel.orderBack(nil)
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(settleDuration))
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        let pixelW = max(1, Int(size.width.rounded()))
        let pixelH = max(1, Int(size.height.rounded()))
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelW,
                pixelsHigh: pixelH,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .calibratedRGB,
                bytesPerRow: pixelW * 4,
                bitsPerPixel: 32
            )
        )
        rep.size = size
        if let appearance {
            appearance.performAsCurrentDrawingAppearance {
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
            }
        } else {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
        }
        return (hosting.fittingSize, rep)
    }

    private func measureForegroundContrast(in rep: NSBitmapImageRep) -> (minLum: Double, maxLum: Double, visiblePixels: Int) {
        var minLum = Double.greatestFiniteMagnitude
        var maxLum = -Double.greatestFiniteMagnitude
        var visiblePixels = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                guard color.alphaComponent > 0.1 else { continue }
                visiblePixels += 1
                let lum = IdentityColor.relativeLuminance(
                    srgbR: Double(color.redComponent),
                    srgbG: Double(color.greenComponent),
                    srgbB: Double(color.blueComponent)
                )
                minLum = min(minLum, lum)
                maxLum = max(maxLum, lum)
            }
        }
        return (minLum, maxLum, visiblePixels)
    }

    private struct GlassChipRenderHarness: View {
        let isHighContrast: Bool
        let isDark: Bool
        @Namespace private var namespace

        var body: some View {
            let chrome = WheelChrome(isDark: isDark, highContrast: isHighContrast)
            let backdrop: Color = isDark ? Color(white: 0.12) : Color(white: 0.88)
            ZStack {
                backdrop
                Text("Safari")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(chrome.labelText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .modifier(
                        GlassChipBackground(
                            namespace: namespace,
                            slotID: 0,
                            isPracticeMode: false,
                            isHighContrast: isHighContrast
                        )
                    )
                    .compatGlassEffectContainer()
            }
            .frame(width: 160, height: 56)
        }
    }

    func test_glassChipBackground_insideGlassEffectContainer_rendersVisibleForegroundContrast() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        for highContrast in [false, true] {
            for scheme: ColorScheme in [.dark, .light] {
                let isDark = scheme == .dark
                let (fitting, rep) = try renderHostedBitmap(
                    GlassChipRenderHarness(isHighContrast: highContrast, isDark: isDark),
                    size: NSSize(width: 160, height: 56),
                    colorScheme: scheme
                )
                XCTAssertGreaterThan(fitting.width, 0)
                XCTAssertGreaterThan(fitting.height, 0)

                let metrics = measureForegroundContrast(in: rep)
                XCTAssertGreaterThan(metrics.visiblePixels, 100)
                let contrastRatio = IdentityColor.wcagContrastRatio(metrics.maxLum, metrics.minLum)
                XCTAssertGreaterThanOrEqual(
                    contrastRatio,
                    2.0,
                    "GlassChipBackground foreground text must remain visibly contrasted inside GlassEffectContainer (hc=\(highContrast), scheme=\(scheme), ratio=\(contrastRatio))"
                )
            }
        }
    }

    func test_arcWindowCapsule_insideGlassEffectContainer_rendersVisibleForegroundContrast() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let window = AppWindowSummary(id: 42, title: "Workspace — README.md", isMinimized: false)
        for highContrast in [false, true] {
            for isSelected in [false, true] {
                for scheme: ColorScheme in [.dark, .light] {
                    let isDark = scheme == .dark
                    let chrome = ArcChipChrome(isDark: isDark, highContrast: highContrast)
                    let backdrop: Color = isDark ? Color(white: 0.12) : Color(white: 0.88)
                    let view = ZStack {
                        backdrop
                        ArcWindowCapsule(
                            window: window,
                            chrome: chrome,
                            isSelected: isSelected,
                            action: {}
                        )
                        .compatGlassEffectContainer(spacing: ArcWindowShelfLayout.capsuleSpacing)
                    }
                    .frame(width: 220, height: 48)

                    let (fitting, rep) = try renderHostedBitmap(
                        view,
                        size: NSSize(width: 220, height: 48),
                        colorScheme: scheme
                    )
                    XCTAssertGreaterThan(fitting.width, 0)
                    XCTAssertGreaterThan(fitting.height, 0)

                    let metrics = measureForegroundContrast(in: rep)
                    XCTAssertGreaterThan(metrics.visiblePixels, 100)
                    let contrastRatio = IdentityColor.wcagContrastRatio(metrics.maxLum, metrics.minLum)
                    XCTAssertGreaterThanOrEqual(
                        contrastRatio,
                        2.0,
                        "ArcWindowCapsule foreground text must remain visibly contrasted inside compatGlassEffectContainer (hc=\(highContrast), selected=\(isSelected), scheme=\(scheme), ratio=\(contrastRatio))"
                    )
                }
            }
        }
    }

    // MARK: - Batch 302: Direct .glassEffect rendered tests for ProfileTabBar, StudioAgentPill & OnboardingChip

    func test_profileTabBar_directGlassEffect_rendersVisibleForegroundContrastAcrossModes() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let workID = UUID()
        let personalID = UUID()
        let pills = [
            ProfilePill(id: GridProfile.id, name: "ALL", tint: nil),
            ProfilePill(id: workID, name: "Work", tint: nil),
            ProfilePill(id: personalID, name: "Personal", tint: nil),
        ]

        for highContrast in [false, true] {
            for scheme: ColorScheme in [.dark, .light] {
                let isDark = scheme == .dark
                let backdrop: Color = isDark ? Color(white: 0.12) : Color(white: 0.88)
                let view = ZStack {
                    backdrop
                    ProfileTabBar(
                        pills: pills,
                        activeID: workID,
                        onSwitch: { _ in },
                        highContrastOverride: highContrast
                    )
                }
                .frame(width: 280, height: 56)

                let (fitting, rep) = try renderHostedBitmap(
                    view,
                    size: NSSize(width: 280, height: 56),
                    colorScheme: scheme
                )
                XCTAssertGreaterThan(fitting.width, 0)
                XCTAssertGreaterThan(fitting.height, 0)

                let metrics = measureForegroundContrast(in: rep)
                XCTAssertGreaterThan(metrics.visiblePixels, 100)
                let contrastRatio = IdentityColor.wcagContrastRatio(metrics.maxLum, metrics.minLum)
                XCTAssertGreaterThanOrEqual(
                    contrastRatio,
                    2.0,
                    "ProfileTabBar foreground pills must remain visibly contrasted with direct .glassEffect (hc=\(highContrast), scheme=\(scheme), ratio=\(contrastRatio))"
                )
            }
        }
    }

    func test_studioAgentPill_directGlassEffect_rendersVisibleForegroundContrastAcrossModes() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        for highContrast in [false, true] {
            for scheme: ColorScheme in [.dark, .light] {
                let isDark = scheme == .dark
                let backdrop: Color = isDark ? Color(white: 0.12) : Color(white: 0.88)
                let view = ZStack {
                    backdrop
                    StudioAgentPill(
                        toolName: "Codex",
                        statusColor: .green,
                        statusText: Text("Generating…"),
                        live: false,
                        highContrastOverride: highContrast
                    )
                    .frame(width: 220)
                }
                .frame(width: 260, height: 76)

                let (fitting, rep) = try renderHostedBitmap(
                    view,
                    size: NSSize(width: 260, height: 76),
                    colorScheme: scheme
                )
                XCTAssertGreaterThan(fitting.width, 0)
                XCTAssertGreaterThan(fitting.height, 0)

                let metrics = measureForegroundContrast(in: rep)
                XCTAssertGreaterThan(metrics.visiblePixels, 100)
                let contrastRatio = IdentityColor.wcagContrastRatio(metrics.maxLum, metrics.minLum)
                XCTAssertGreaterThanOrEqual(
                    contrastRatio,
                    2.0,
                    "StudioAgentPill foreground text must remain visibly contrasted with direct .glassEffect (hc=\(highContrast), scheme=\(scheme), ratio=\(contrastRatio))"
                )
            }
        }
    }

    func test_onboardingChip_directGlassEffect_rendersVisibleForegroundContrastAcrossModes() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        for highContrast in [false, true] {
            for scheme: ColorScheme in [.dark, .light] {
                let isDark = scheme == .dark
                let backdrop: Color = isDark ? Color(white: 0.12) : Color(white: 0.88)
                let view = ZStack {
                    backdrop
                    OnboardingChip(
                        gestureFlow: "Double-tap ⌥ · Glide · Release",
                        isHighContrast: highContrast
                    )
                }
                .frame(width: 420, height: 120)

                let (fitting, rep) = try renderHostedBitmap(
                    view,
                    size: NSSize(width: 420, height: 120),
                    colorScheme: scheme,
                    settleDuration: 0.30
                )
                XCTAssertGreaterThan(fitting.width, 0)
                XCTAssertGreaterThan(fitting.height, 0)

                let metrics = measureForegroundContrast(in: rep)
                XCTAssertGreaterThan(metrics.visiblePixels, 100)
                let contrastRatio = IdentityColor.wcagContrastRatio(metrics.maxLum, metrics.minLum)
                XCTAssertGreaterThanOrEqual(
                    contrastRatio,
                    2.0,
                    "OnboardingChip foreground copy must remain visibly contrasted with direct .glassEffect (hc=\(highContrast), scheme=\(scheme), ratio=\(contrastRatio))"
                )
            }
        }
    }
}
