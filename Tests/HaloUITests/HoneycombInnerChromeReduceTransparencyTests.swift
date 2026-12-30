import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class HoneycombInnerChromeReduceTransparencyTests: XCTestCase {
    // MARK: - Legacy Parity (reduceTransparency == false)

    func test_innerChromeStyle_reduceTransparencyFalse_matchesLegacyConstantsBitForBit() {
        let stdInactive = HoneycombGridView.innerChromeStyle(
            highContrast: false,
            reduceTransparency: false,
            isActive: false
        )
        XCTAssertEqual(stdInactive.runningDotGlowOpacity, 0.35, accuracy: 0.0001)
        XCTAssertEqual(stdInactive.selectionRunningDotGlowOpacity, 0.75, accuracy: 0.0001)
        XCTAssertEqual(stdInactive.runningDotOpacity, 0.75, accuracy: 0.0001)
        XCTAssertEqual(stdInactive.emptyRunningDotOpacity, 0.45, accuracy: 0.0001)
        XCTAssertEqual(stdInactive.runningCountForegroundOpacity, 0.76, accuracy: 0.0001)
        XCTAssertEqual(stdInactive.runningCountFillOpacity, 0.12, accuracy: 0.0001)
        XCTAssertEqual(stdInactive.clearButtonOpacity, 0.55, accuracy: 0.0001)
        XCTAssertEqual(stdInactive.returnKeycapForegroundOpacity, 0.55, accuracy: 0.0001)
        XCTAssertEqual(stdInactive.returnKeycapFillOpacity, 0.10, accuracy: 0.0001)
        XCTAssertEqual(stdInactive.shortcutKeycapForegroundOpacity, 0.62, accuracy: 0.0001)
        XCTAssertEqual(stdInactive.shortcutKeycapFillOpacity, 0.12, accuracy: 0.0001)
        XCTAssertEqual(stdInactive.placeholderIconOpacity, 0.28, accuracy: 0.0001)

        let stdActive = HoneycombGridView.innerChromeStyle(
            highContrast: false,
            reduceTransparency: false,
            isActive: true
        )
        XCTAssertEqual(stdActive.runningDotGlowOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(stdActive.selectionRunningDotGlowOpacity, 0.75, accuracy: 0.0001)
        XCTAssertEqual(stdActive.runningDotOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(stdActive.emptyRunningDotOpacity, 0.45, accuracy: 0.0001)
        XCTAssertEqual(stdActive.runningCountForegroundOpacity, 0.94, accuracy: 0.0001)
        XCTAssertEqual(stdActive.runningCountFillOpacity, 0.16, accuracy: 0.0001)
        XCTAssertEqual(stdActive.clearButtonOpacity, 0.55, accuracy: 0.0001)
        XCTAssertEqual(stdActive.returnKeycapForegroundOpacity, 0.55, accuracy: 0.0001)
        XCTAssertEqual(stdActive.returnKeycapFillOpacity, 0.10, accuracy: 0.0001)
        XCTAssertEqual(stdActive.shortcutKeycapForegroundOpacity, 0.62, accuracy: 0.0001)
        XCTAssertEqual(stdActive.shortcutKeycapFillOpacity, 0.12, accuracy: 0.0001)
        XCTAssertEqual(stdActive.placeholderIconOpacity, 0.28, accuracy: 0.0001)

        let hcInactive = HoneycombGridView.innerChromeStyle(
            highContrast: true,
            reduceTransparency: false,
            isActive: false
        )
        XCTAssertEqual(hcInactive.runningDotGlowOpacity, 0.35, accuracy: 0.0001)
        XCTAssertEqual(hcInactive.selectionRunningDotGlowOpacity, 0.75, accuracy: 0.0001)
        XCTAssertEqual(hcInactive.runningDotOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(hcInactive.emptyRunningDotOpacity, 0.90, accuracy: 0.0001)
        XCTAssertEqual(hcInactive.runningCountForegroundOpacity, 0.86, accuracy: 0.0001)
        XCTAssertEqual(
            hcInactive.runningCountForegroundOpacity,
            HoneycombGridView.capsuleChromeStyle(
                highContrast: true,
                reduceTransparency: false,
                isDark: true,
                isActive: false
            ).secondaryInkOpacity,
            accuracy: 0.0001
        )
        XCTAssertEqual(hcInactive.runningCountFillOpacity, 0.20, accuracy: 0.0001)
        XCTAssertEqual(hcInactive.clearButtonOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(hcInactive.returnKeycapForegroundOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(hcInactive.returnKeycapFillOpacity, 0.22, accuracy: 0.0001)
        XCTAssertEqual(hcInactive.shortcutKeycapForegroundOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(hcInactive.shortcutKeycapFillOpacity, 0.22, accuracy: 0.0001)
        XCTAssertEqual(hcInactive.placeholderIconOpacity, 0.65, accuracy: 0.0001)

        let hcActive = HoneycombGridView.innerChromeStyle(
            highContrast: true,
            reduceTransparency: false,
            isActive: true
        )
        XCTAssertEqual(hcActive.runningDotGlowOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(hcActive.selectionRunningDotGlowOpacity, 0.75, accuracy: 0.0001)
        XCTAssertEqual(hcActive.runningDotOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(hcActive.emptyRunningDotOpacity, 0.90, accuracy: 0.0001)
        XCTAssertEqual(hcActive.runningCountForegroundOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(hcActive.runningCountFillOpacity, 0.24, accuracy: 0.0001)
        XCTAssertEqual(hcActive.clearButtonOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(hcActive.returnKeycapForegroundOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(hcActive.returnKeycapFillOpacity, 0.22, accuracy: 0.0001)
        XCTAssertEqual(hcActive.shortcutKeycapForegroundOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(hcActive.shortcutKeycapFillOpacity, 0.22, accuracy: 0.0001)
        XCTAssertEqual(hcActive.placeholderIconOpacity, 0.65, accuracy: 0.0001)
    }

    // MARK: - Reduce Transparency Tokens

    func test_innerChromeStyle_reduceTransparencyTrue_zeroesGlowsAndElevatesContrast() {
        let rtInactive = HoneycombGridView.innerChromeStyle(
            highContrast: false,
            reduceTransparency: true,
            isActive: false
        )
        XCTAssertEqual(rtInactive.runningDotGlowOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(rtInactive.selectionRunningDotGlowOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(rtInactive.runningDotOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rtInactive.emptyRunningDotOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(rtInactive.runningCountForegroundOpacity, 0.90, accuracy: 0.0001)
        XCTAssertEqual(rtInactive.runningCountFillOpacity, 0.18, accuracy: 0.0001)
        XCTAssertEqual(rtInactive.clearButtonOpacity, 0.84, accuracy: 0.0001)
        XCTAssertEqual(rtInactive.returnKeycapForegroundOpacity, 0.84, accuracy: 0.0001)
        XCTAssertEqual(rtInactive.returnKeycapFillOpacity, 0.18, accuracy: 0.0001)
        XCTAssertEqual(rtInactive.shortcutKeycapForegroundOpacity, 0.86, accuracy: 0.0001)
        XCTAssertEqual(rtInactive.shortcutKeycapFillOpacity, 0.20, accuracy: 0.0001)
        XCTAssertEqual(rtInactive.placeholderIconOpacity, 0.58, accuracy: 0.0001)

        let rtActive = HoneycombGridView.innerChromeStyle(
            highContrast: false,
            reduceTransparency: true,
            isActive: true
        )
        XCTAssertEqual(rtActive.runningDotGlowOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(rtActive.selectionRunningDotGlowOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(rtActive.runningDotOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rtActive.emptyRunningDotOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(rtActive.runningCountForegroundOpacity, 0.98, accuracy: 0.0001)
        XCTAssertEqual(rtActive.runningCountFillOpacity, 0.22, accuracy: 0.0001)
        XCTAssertEqual(rtActive.clearButtonOpacity, 0.84, accuracy: 0.0001)
        XCTAssertEqual(rtActive.returnKeycapForegroundOpacity, 0.84, accuracy: 0.0001)
        XCTAssertEqual(rtActive.returnKeycapFillOpacity, 0.18, accuracy: 0.0001)
        XCTAssertEqual(rtActive.shortcutKeycapForegroundOpacity, 0.86, accuracy: 0.0001)
        XCTAssertEqual(rtActive.shortcutKeycapFillOpacity, 0.20, accuracy: 0.0001)
        XCTAssertEqual(rtActive.placeholderIconOpacity, 0.58, accuracy: 0.0001)

        let rtHCInactive = HoneycombGridView.innerChromeStyle(
            highContrast: true,
            reduceTransparency: true,
            isActive: false
        )
        XCTAssertEqual(rtHCInactive.runningDotGlowOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(rtHCInactive.selectionRunningDotGlowOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(rtHCInactive.runningDotOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rtHCInactive.emptyRunningDotOpacity, 0.90, accuracy: 0.0001)
        XCTAssertEqual(rtHCInactive.runningCountForegroundOpacity, 0.92, accuracy: 0.0001)
        XCTAssertGreaterThan(rtHCInactive.runningCountForegroundOpacity, rtInactive.runningCountForegroundOpacity)
        XCTAssertGreaterThan(
            rtHCInactive.runningCountForegroundOpacity,
            HoneycombGridView.innerChromeStyle(
                highContrast: true,
                reduceTransparency: false,
                isActive: false
            ).runningCountForegroundOpacity
        )
        XCTAssertEqual(rtHCInactive.runningCountFillOpacity, 0.20, accuracy: 0.0001)
        XCTAssertEqual(rtHCInactive.clearButtonOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(rtHCInactive.returnKeycapForegroundOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(rtHCInactive.returnKeycapFillOpacity, 0.22, accuracy: 0.0001)
        XCTAssertEqual(rtHCInactive.shortcutKeycapForegroundOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(rtHCInactive.shortcutKeycapFillOpacity, 0.22, accuracy: 0.0001)
        XCTAssertEqual(rtHCInactive.placeholderIconOpacity, 0.65, accuracy: 0.0001)

        let rtHCActive = HoneycombGridView.innerChromeStyle(
            highContrast: true,
            reduceTransparency: true,
            isActive: true
        )
        XCTAssertEqual(rtHCActive.runningDotGlowOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(rtHCActive.selectionRunningDotGlowOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(rtHCActive.runningDotOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rtHCActive.emptyRunningDotOpacity, 0.90, accuracy: 0.0001)
        XCTAssertEqual(rtHCActive.runningCountForegroundOpacity, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rtHCActive.runningCountFillOpacity, 0.24, accuracy: 0.0001)
        XCTAssertEqual(rtHCActive.clearButtonOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(rtHCActive.returnKeycapForegroundOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(rtHCActive.returnKeycapFillOpacity, 0.22, accuracy: 0.0001)
        XCTAssertEqual(rtHCActive.shortcutKeycapForegroundOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(rtHCActive.shortcutKeycapFillOpacity, 0.22, accuracy: 0.0001)
        XCTAssertEqual(rtHCActive.placeholderIconOpacity, 0.65, accuracy: 0.0001)
    }

    // MARK: - Exhaustive 8-Combination Invariants

    func test_innerChromeStyle_exhaustiveEightCombinationMatrix_invariants() {
        for isActive in [false, true] {
            for highContrast in [false, true] {
                let std = HoneycombGridView.innerChromeStyle(
                    highContrast: highContrast,
                    reduceTransparency: false,
                    isActive: isActive
                )
                let rt = HoneycombGridView.innerChromeStyle(
                    highContrast: highContrast,
                    reduceTransparency: true,
                    isActive: isActive
                )

                // Glow suppression under Reduce Transparency, preserved otherwise.
                XCTAssertGreaterThan(std.runningDotGlowOpacity, 0.0)
                XCTAssertGreaterThan(std.selectionRunningDotGlowOpacity, 0.0)
                XCTAssertEqual(rt.runningDotGlowOpacity, 0.0, accuracy: 0.0001)
                XCTAssertEqual(rt.selectionRunningDotGlowOpacity, 0.0, accuracy: 0.0001)

                // Non-regression across all contrast tokens when RT turns on.
                XCTAssertGreaterThanOrEqual(rt.runningDotOpacity, std.runningDotOpacity)
                XCTAssertGreaterThanOrEqual(rt.emptyRunningDotOpacity, std.emptyRunningDotOpacity)
                XCTAssertGreaterThanOrEqual(rt.runningCountForegroundOpacity, std.runningCountForegroundOpacity)
                XCTAssertGreaterThanOrEqual(rt.runningCountFillOpacity, std.runningCountFillOpacity)
                XCTAssertGreaterThanOrEqual(rt.clearButtonOpacity, std.clearButtonOpacity)
                XCTAssertGreaterThanOrEqual(rt.returnKeycapForegroundOpacity, std.returnKeycapForegroundOpacity)
                XCTAssertGreaterThanOrEqual(rt.returnKeycapFillOpacity, std.returnKeycapFillOpacity)
                XCTAssertGreaterThanOrEqual(rt.shortcutKeycapForegroundOpacity, std.shortcutKeycapForegroundOpacity)
                XCTAssertGreaterThanOrEqual(rt.shortcutKeycapFillOpacity, std.shortcutKeycapFillOpacity)
                XCTAssertGreaterThanOrEqual(rt.placeholderIconOpacity, std.placeholderIconOpacity)

                // Strictly raises contrast over standard (non-HC) mode.
                if !highContrast {
                    if !isActive {
                        XCTAssertGreaterThan(rt.runningDotOpacity, std.runningDotOpacity)
                    }
                    XCTAssertGreaterThan(rt.emptyRunningDotOpacity, std.emptyRunningDotOpacity)
                    XCTAssertGreaterThan(rt.runningCountForegroundOpacity, std.runningCountForegroundOpacity)
                    XCTAssertGreaterThan(rt.runningCountFillOpacity, std.runningCountFillOpacity)
                    XCTAssertGreaterThan(rt.clearButtonOpacity, std.clearButtonOpacity)
                    XCTAssertGreaterThan(rt.returnKeycapForegroundOpacity, std.returnKeycapForegroundOpacity)
                    XCTAssertGreaterThan(rt.returnKeycapFillOpacity, std.returnKeycapFillOpacity)
                    XCTAssertGreaterThan(rt.shortcutKeycapForegroundOpacity, std.shortcutKeycapForegroundOpacity)
                    XCTAssertGreaterThan(rt.shortcutKeycapFillOpacity, std.shortcutKeycapFillOpacity)
                    XCTAssertGreaterThan(rt.placeholderIconOpacity, std.placeholderIconOpacity)
                }

                // Every opacity stays in [0, 1].
                for value in [
                    std.runningDotGlowOpacity, std.selectionRunningDotGlowOpacity,
                    std.runningDotOpacity, std.emptyRunningDotOpacity,
                    std.runningCountForegroundOpacity, std.runningCountFillOpacity,
                    std.clearButtonOpacity, std.returnKeycapForegroundOpacity,
                    std.returnKeycapFillOpacity, std.shortcutKeycapForegroundOpacity,
                    std.shortcutKeycapFillOpacity, std.placeholderIconOpacity,
                    rt.runningDotGlowOpacity, rt.selectionRunningDotGlowOpacity,
                    rt.runningDotOpacity, rt.emptyRunningDotOpacity,
                    rt.runningCountForegroundOpacity, rt.runningCountFillOpacity,
                    rt.clearButtonOpacity, rt.returnKeycapForegroundOpacity,
                    rt.returnKeycapFillOpacity, rt.shortcutKeycapForegroundOpacity,
                    rt.shortcutKeycapFillOpacity, rt.placeholderIconOpacity,
                ] {
                    XCTAssertGreaterThanOrEqual(value, 0.0)
                    XCTAssertLessThanOrEqual(value, 1.0)
                }
            }

            // High Contrast stays >= standard for both RT off and RT on.
            for reduceTransparency in [false, true] {
                let nonHC = HoneycombGridView.innerChromeStyle(
                    highContrast: false,
                    reduceTransparency: reduceTransparency,
                    isActive: isActive
                )
                let hc = HoneycombGridView.innerChromeStyle(
                    highContrast: true,
                    reduceTransparency: reduceTransparency,
                    isActive: isActive
                )
                XCTAssertGreaterThanOrEqual(hc.runningDotOpacity, nonHC.runningDotOpacity)
                XCTAssertGreaterThanOrEqual(hc.emptyRunningDotOpacity, nonHC.emptyRunningDotOpacity)
                XCTAssertGreaterThanOrEqual(hc.runningCountForegroundOpacity, nonHC.runningCountForegroundOpacity)
                XCTAssertGreaterThanOrEqual(hc.runningCountFillOpacity, nonHC.runningCountFillOpacity)
                XCTAssertGreaterThanOrEqual(hc.clearButtonOpacity, nonHC.clearButtonOpacity)
                XCTAssertGreaterThanOrEqual(hc.returnKeycapForegroundOpacity, nonHC.returnKeycapForegroundOpacity)
                XCTAssertGreaterThanOrEqual(hc.returnKeycapFillOpacity, nonHC.returnKeycapFillOpacity)
                XCTAssertGreaterThanOrEqual(hc.shortcutKeycapForegroundOpacity, nonHC.shortcutKeycapForegroundOpacity)
                XCTAssertGreaterThanOrEqual(hc.shortcutKeycapFillOpacity, nonHC.shortcutKeycapFillOpacity)
                XCTAssertGreaterThanOrEqual(hc.placeholderIconOpacity, nonHC.placeholderIconOpacity)
            }
        }
    }
}
