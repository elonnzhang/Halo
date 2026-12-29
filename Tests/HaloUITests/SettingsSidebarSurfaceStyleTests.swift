import XCTest
import HaloCore
@testable import HaloUI

final class SettingsSidebarSurfaceStyleTests: XCTestCase {
    func test_resolve_exhaustiveEightCaseTruthTable() {
        struct Expected {
            let isDark: Bool
            let highContrast: Bool
            let reduceTransparency: Bool
            let usesTranslucentMaterial: Bool
            let opaqueBackgroundWhite: Double
            let opaqueBackgroundOpacity: Double
            let trailingDividerOpacity: Double
            let trailingDividerWidth: CGFloat
        }

        let table: [Expected] = [
            // reduceTransparency == false (preserves .regularMaterial)
            Expected(
                isDark: true, highContrast: false, reduceTransparency: false,
                usesTranslucentMaterial: true, opaqueBackgroundWhite: 0.14,
                opaqueBackgroundOpacity: 0.0, trailingDividerOpacity: 0.0, trailingDividerWidth: 0.0
            ),
            Expected(
                isDark: true, highContrast: true, reduceTransparency: false,
                usesTranslucentMaterial: true, opaqueBackgroundWhite: 0.14,
                opaqueBackgroundOpacity: 0.0, trailingDividerOpacity: 0.0, trailingDividerWidth: 0.0
            ),
            Expected(
                isDark: false, highContrast: false, reduceTransparency: false,
                usesTranslucentMaterial: true, opaqueBackgroundWhite: 0.94,
                opaqueBackgroundOpacity: 0.0, trailingDividerOpacity: 0.0, trailingDividerWidth: 0.0
            ),
            Expected(
                isDark: false, highContrast: true, reduceTransparency: false,
                usesTranslucentMaterial: true, opaqueBackgroundWhite: 0.94,
                opaqueBackgroundOpacity: 0.0, trailingDividerOpacity: 0.0, trailingDividerWidth: 0.0
            ),
            // reduceTransparency == true (opaque sRGB fill + trailing divider)
            Expected(
                isDark: true, highContrast: false, reduceTransparency: true,
                usesTranslucentMaterial: false, opaqueBackgroundWhite: 0.14,
                opaqueBackgroundOpacity: 1.0, trailingDividerOpacity: 0.18, trailingDividerWidth: 1.0
            ),
            Expected(
                isDark: true, highContrast: true, reduceTransparency: true,
                usesTranslucentMaterial: false, opaqueBackgroundWhite: 0.11,
                opaqueBackgroundOpacity: 1.0, trailingDividerOpacity: 0.42, trailingDividerWidth: 1.5
            ),
            Expected(
                isDark: false, highContrast: false, reduceTransparency: true,
                usesTranslucentMaterial: false, opaqueBackgroundWhite: 0.94,
                opaqueBackgroundOpacity: 1.0, trailingDividerOpacity: 0.14, trailingDividerWidth: 1.0
            ),
            Expected(
                isDark: false, highContrast: true, reduceTransparency: true,
                usesTranslucentMaterial: false, opaqueBackgroundWhite: 0.97,
                opaqueBackgroundOpacity: 1.0, trailingDividerOpacity: 0.36, trailingDividerWidth: 1.5
            ),
        ]

        XCTAssertEqual(table.count, 8)

        for entry in table {
            let actual = SettingsSidebarSurfaceStyle.resolve(
                isDark: entry.isDark,
                highContrast: entry.highContrast,
                reduceTransparency: entry.reduceTransparency
            )
            let label = "(isDark=\(entry.isDark), hc=\(entry.highContrast), rt=\(entry.reduceTransparency))"
            XCTAssertEqual(actual.usesTranslucentMaterial, entry.usesTranslucentMaterial, label)
            XCTAssertEqual(actual.opaqueBackgroundWhite, entry.opaqueBackgroundWhite, accuracy: 0.0001, label)
            XCTAssertEqual(actual.opaqueBackgroundOpacity, entry.opaqueBackgroundOpacity, accuracy: 0.0001, label)
            XCTAssertEqual(actual.trailingDividerOpacity, entry.trailingDividerOpacity, accuracy: 0.0001, label)
            XCTAssertEqual(actual.trailingDividerWidth, entry.trailingDividerWidth, accuracy: 0.0001, label)
        }
    }

    func test_resolve_reduceTransparencyOffAlwaysUsesTranslucentMaterialAndNoDivider() {
        for isDark in [true, false] {
            for highContrast in [false, true] {
                let style = SettingsSidebarSurfaceStyle.resolve(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: false
                )
                XCTAssertTrue(style.usesTranslucentMaterial)
                XCTAssertEqual(style.opaqueBackgroundOpacity, 0.0, accuracy: 0.0001)
                XCTAssertEqual(style.trailingDividerOpacity, 0.0, accuracy: 0.0001)
                XCTAssertEqual(style.trailingDividerWidth, 0.0, accuracy: 0.0001)
            }
        }
    }

    func test_resolve_reduceTransparencyOn_highContrastBoostsDividerAndMeetsWCAGAAA() {
        let whiteLum = IdentityColor.relativeLuminance(srgbR: 1.0, srgbG: 1.0, srgbB: 1.0)
        let blackLum = IdentityColor.relativeLuminance(srgbR: 0.0, srgbG: 0.0, srgbB: 0.0)

        for isDark in [true, false] {
            let std = SettingsSidebarSurfaceStyle.resolve(
                isDark: isDark,
                highContrast: false,
                reduceTransparency: true
            )
            let hc = SettingsSidebarSurfaceStyle.resolve(
                isDark: isDark,
                highContrast: true,
                reduceTransparency: true
            )

            XCTAssertFalse(std.usesTranslucentMaterial)
            XCTAssertFalse(hc.usesTranslucentMaterial)
            XCTAssertEqual(std.opaqueBackgroundOpacity, 1.0, accuracy: 0.0001)
            XCTAssertEqual(hc.opaqueBackgroundOpacity, 1.0, accuracy: 0.0001)

            XCTAssertGreaterThan(hc.trailingDividerOpacity, std.trailingDividerOpacity)
            XCTAssertGreaterThan(hc.trailingDividerWidth, std.trailingDividerWidth)

            if isDark {
                XCTAssertLessThan(hc.opaqueBackgroundWhite, std.opaqueBackgroundWhite)
            } else {
                XCTAssertGreaterThan(hc.opaqueBackgroundWhite, std.opaqueBackgroundWhite)
            }

            let fgLum = isDark ? whiteLum : blackLum
            for (name, style) in [("standard", std), ("highContrast", hc)] {
                let bgLum = IdentityColor.relativeLuminance(
                    srgbR: style.opaqueBackgroundWhite,
                    srgbG: style.opaqueBackgroundWhite,
                    srgbB: style.opaqueBackgroundWhite
                )
                let ratio = IdentityColor.wcagContrastRatio(fgLum, bgLum)
                XCTAssertGreaterThanOrEqual(
                    ratio,
                    7.0,
                    "Opaque sidebar surface (isDark=\(isDark), \(name)) vs primary foreground must satisfy WCAG AAA >= 7.0:1 (got \(ratio))"
                )
            }
        }
    }
}
