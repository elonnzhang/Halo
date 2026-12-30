import SwiftUI
import XCTest
@testable import HaloCore
@testable import HaloUI

final class ActionArcReduceTransparencyGlowTests: XCTestCase {

    // MARK: - 1. Exhaustive isDark × highContrast × reduceTransparency matrix

    func test_arcChipChrome_andWindowCapsuleGlow_exhaustiveAccessibilityMatrix() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    let chrome = ArcChipChrome(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    )
                    let ctx = "isDark=\(isDark) hc=\(highContrast) rt=\(reduceTransparency)"

                    let selectedGlow = ArcWindowCapsule.selectionGlowOpacity(
                        reduceTransparency: reduceTransparency,
                        isSelected: true
                    )
                    let idleGlow = ArcWindowCapsule.selectionGlowOpacity(
                        reduceTransparency: reduceTransparency,
                        isSelected: false
                    )

                    XCTAssertEqual(idleGlow, 0.0, accuracy: 1e-6, "Idle capsule must never glow (\(ctx))")

                    if reduceTransparency {
                        XCTAssertEqual(
                            chrome.hoverGlowOpacity,
                            0.0,
                            accuracy: 1e-6,
                            "RT must suppress chip 18pt hover glow (\(ctx))"
                        )
                        XCTAssertEqual(
                            selectedGlow,
                            0.0,
                            accuracy: 1e-6,
                            "RT must suppress window capsule 5pt selection glow (\(ctx))"
                        )
                        XCTAssertEqual(
                            chrome.digitBadgeForegroundOpacity,
                            0.90,
                            accuracy: 1e-6,
                            "RT must elevate digitBadge foreground opacity to 0.90 (\(ctx))"
                        )
                        XCTAssertGreaterThanOrEqual(
                            chrome.digitBadgeBorderWidth,
                            0.9,
                            "RT must strengthen digitBadge border width >= 0.9 (\(ctx))"
                        )
                        XCTAssertEqual(
                            chrome.digitBadgeBorderWidth,
                            highContrast ? 1.0 : 0.9,
                            accuracy: 1e-6,
                            ctx
                        )
                    } else {
                        XCTAssertEqual(
                            chrome.hoverGlowOpacity,
                            0.55,
                            accuracy: 1e-6,
                            "Standard mode must preserve 0.55 chip hover glow (\(ctx))"
                        )
                        XCTAssertEqual(
                            selectedGlow,
                            0.35,
                            accuracy: 1e-6,
                            "Standard mode must preserve 0.35 capsule selection glow (\(ctx))"
                        )
                        XCTAssertEqual(
                            chrome.digitBadgeForegroundOpacity,
                            highContrast ? 0.90 : 0.62,
                            accuracy: 1e-6,
                            "Standard mode must preserve exact digitBadge foreground opacity (\(ctx))"
                        )
                        XCTAssertEqual(
                            chrome.digitBadgeBorderWidth,
                            highContrast ? 1.0 : 0.5,
                            accuracy: 1e-6,
                            "Standard mode must preserve exact digitBadge border width (\(ctx))"
                        )
                    }
                }
            }
        }
    }

    // MARK: - 2. Default initializer parity with reduceTransparency == false

    func test_arcChipChrome_defaultInitMatchesReduceTransparencyFalse() {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                let defaultChrome = ArcChipChrome(isDark: isDark, highContrast: highContrast)
                let explicitOff = ArcChipChrome(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: false
                )

                XCTAssertEqual(defaultChrome.hoverGlowOpacity, explicitOff.hoverGlowOpacity, accuracy: 1e-6)
                XCTAssertEqual(
                    defaultChrome.digitBadgeForegroundOpacity,
                    explicitOff.digitBadgeForegroundOpacity,
                    accuracy: 1e-6
                )
                XCTAssertEqual(
                    defaultChrome.digitBadgeBorderWidth,
                    explicitOff.digitBadgeBorderWidth,
                    accuracy: 1e-6
                )
            }
        }
    }

    // MARK: - 3. ImageRenderer smoke check (no NSPanel) for RT capsule rendering

    @MainActor
    func test_arcWindowCapsule_reduceTransparency_rendersCleanlyViaImageRenderer() throws {
        let window = AppWindowSummary(id: 1, title: "Workspace", isMinimized: false)
        for isDark in [false, true] {
            for highContrast in [false, true] {
                let chrome = ArcChipChrome(
                    isDark: isDark,
                    highContrast: highContrast,
                    reduceTransparency: true
                )
                let view = ArcWindowCapsule(
                    window: window,
                    chrome: chrome,
                    isSelected: true,
                    width: 180,
                    action: {}
                )
                .padding(10)
                .environment(\.colorScheme, isDark ? .dark : .light)

                let renderer = ImageRenderer(content: view)
                renderer.scale = 1.0
                let cgImage = try XCTUnwrap(
                    renderer.cgImage,
                    "Expected ImageRenderer CGImage for RT ArcWindowCapsule (isDark=\(isDark) hc=\(highContrast))"
                )
                XCTAssertGreaterThan(cgImage.width, 100)
                XCTAssertGreaterThan(cgImage.height, 20)
            }
        }
    }
}
