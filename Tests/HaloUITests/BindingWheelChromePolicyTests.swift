import XCTest
import CoreGraphics
@testable import HaloUI

final class BindingWheelChromePolicyTests: XCTestCase {
    private let accuracy: Double = 0.0001

    func test_wheelChrome_matrixCoverageAndZeroStandardRegression() {
        let std = BindingWheelChromePolicy.wheelChrome(highContrast: false, reduceTransparency: false)
        XCTAssertEqual(std.discFillOpacity, 0.88, accuracy: accuracy)
        XCTAssertEqual(std.outerRingStrokeOpacity, 0.30, accuracy: accuracy)
        XCTAssertEqual(std.outerRingStrokeWidth, 1.0, accuracy: 0.0001)
        XCTAssertEqual(std.spokeStrokeOpacity, 0.10, accuracy: accuracy)
        XCTAssertEqual(std.ringDividerStrokeOpacity, 0.14, accuracy: accuracy)
        XCTAssertEqual(std.badgeFillOpacity, 0.62, accuracy: accuracy)
        XCTAssertEqual(std.badgeBorderOpacity, 0.22, accuracy: accuracy)
        XCTAssertEqual(std.badgeBorderWidth, 0.5, accuracy: 0.0001)

        let rt = BindingWheelChromePolicy.wheelChrome(highContrast: false, reduceTransparency: true)
        XCTAssertEqual(rt.discFillOpacity, 1.0, accuracy: accuracy)
        XCTAssertGreaterThan(rt.outerRingStrokeOpacity, std.outerRingStrokeOpacity)
        XCTAssertGreaterThan(rt.spokeStrokeOpacity, std.spokeStrokeOpacity)
        XCTAssertGreaterThan(rt.ringDividerStrokeOpacity, std.ringDividerStrokeOpacity)
        XCTAssertGreaterThanOrEqual(rt.badgeFillOpacity, 0.96)
        XCTAssertGreaterThan(rt.badgeBorderOpacity, std.badgeBorderOpacity)
        XCTAssertGreaterThanOrEqual(rt.badgeBorderWidth, 1.0)

        let hc = BindingWheelChromePolicy.wheelChrome(highContrast: true, reduceTransparency: false)
        XCTAssertEqual(hc.discFillOpacity, 0.88, accuracy: accuracy)
        XCTAssertGreaterThan(hc.outerRingStrokeOpacity, std.outerRingStrokeOpacity)
        XCTAssertGreaterThan(hc.outerRingStrokeWidth, std.outerRingStrokeWidth)
        XCTAssertGreaterThan(hc.spokeStrokeOpacity, std.spokeStrokeOpacity)
        XCTAssertGreaterThan(hc.ringDividerStrokeOpacity, std.ringDividerStrokeOpacity)
        XCTAssertEqual(hc.badgeFillOpacity, 0.84, accuracy: accuracy)
        XCTAssertGreaterThan(hc.badgeBorderOpacity, rt.badgeBorderOpacity)
        XCTAssertGreaterThanOrEqual(hc.badgeBorderWidth, 1.25)

        let hcRt = BindingWheelChromePolicy.wheelChrome(highContrast: true, reduceTransparency: true)
        XCTAssertEqual(hcRt.discFillOpacity, 1.0, accuracy: accuracy)
        XCTAssertGreaterThanOrEqual(hcRt.outerRingStrokeOpacity, hc.outerRingStrokeOpacity)
        XCTAssertGreaterThanOrEqual(hcRt.spokeStrokeOpacity, hc.spokeStrokeOpacity)
        XCTAssertGreaterThanOrEqual(hcRt.ringDividerStrokeOpacity, hc.ringDividerStrokeOpacity)
        XCTAssertEqual(hcRt.badgeFillOpacity, 1.0, accuracy: accuracy)
        XCTAssertGreaterThan(hcRt.badgeBorderOpacity, hc.badgeBorderOpacity)
        XCTAssertGreaterThanOrEqual(hcRt.badgeBorderWidth, 1.25)
    }

    func test_popoverBadgeStyle_fullMatrixAcrossDarkContrastTransparencyAndPinned() {
        for isDark in [false, true] {
            for isPinned in [false, true] {
                let std = BindingWheelChromePolicy.popoverBadgeStyle(
                    isPinned: isPinned,
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: false
                )
                XCTAssertFalse(std.usesOpaqueBase)
                XCTAssertEqual(std.borderWidth, 0.0, accuracy: 0.0001)
                XCTAssertEqual(std.borderOpacity, 0.0, accuracy: accuracy)
                XCTAssertEqual(std.tintOverlayOpacity, isPinned ? 0.14 : 0.0, accuracy: accuracy)

                let rt = BindingWheelChromePolicy.popoverBadgeStyle(
                    isPinned: isPinned,
                    isDark: isDark,
                    highContrast: false,
                    reduceTransparency: true
                )
                XCTAssertTrue(rt.usesOpaqueBase)
                XCTAssertGreaterThanOrEqual(rt.opaqueBaseOpacity, 0.96)
                XCTAssertGreaterThanOrEqual(rt.borderWidth, 1.0)
                XCTAssertGreaterThan(rt.borderOpacity, 0.20)
                if isDark {
                    XCTAssertLessThanOrEqual(rt.opaqueBaseWhite, 0.20)
                } else {
                    XCTAssertGreaterThanOrEqual(rt.opaqueBaseWhite, 0.94)
                }

                let hc = BindingWheelChromePolicy.popoverBadgeStyle(
                    isPinned: isPinned,
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: false
                )
                XCTAssertFalse(hc.usesOpaqueBase)
                XCTAssertGreaterThanOrEqual(hc.borderWidth, 1.25)
                XCTAssertGreaterThan(hc.borderOpacity, rt.borderOpacity)

                let hcRt = BindingWheelChromePolicy.popoverBadgeStyle(
                    isPinned: isPinned,
                    isDark: isDark,
                    highContrast: true,
                    reduceTransparency: true
                )
                XCTAssertTrue(hcRt.usesOpaqueBase)
                XCTAssertGreaterThanOrEqual(hcRt.opaqueBaseOpacity, 0.96)
                XCTAssertGreaterThanOrEqual(hcRt.borderWidth, 1.25)
                XCTAssertGreaterThan(hcRt.borderOpacity, hc.borderOpacity)
            }
        }
    }

    func test_stageChrome_fullMatrixPreservesStandardAndBoostsContrastAndTransparency() {
        for isDark in [false, true] {
            let std = BindingWheelChromePolicy.stageChrome(
                isDark: isDark,
                highContrast: false,
                reduceTransparency: false
            )
            XCTAssertEqual(std.titleOpacity, 0.92, accuracy: accuracy)
            XCTAssertEqual(std.separatorDotOpacity, 0.38, accuracy: accuracy)
            XCTAssertEqual(std.subtitleOpacity, 0.64, accuracy: accuracy)
            XCTAssertEqual(std.actionInkOpacity, 0.68, accuracy: accuracy)
            XCTAssertEqual(std.legendOpacity, 0.62, accuracy: accuracy)
            XCTAssertFalse(std.dynamicBadgeUsesOpaqueBase)
            XCTAssertEqual(std.dynamicBadgeBorderWidth, 0.75, accuracy: 0.0001)
            XCTAssertEqual(std.dynamicBadgeBorderOpacity, 0.32, accuracy: accuracy)

            let rt = BindingWheelChromePolicy.stageChrome(
                isDark: isDark,
                highContrast: false,
                reduceTransparency: true
            )
            XCTAssertTrue(rt.dynamicBadgeUsesOpaqueBase)
            XCTAssertGreaterThanOrEqual(rt.dynamicBadgeBaseOpacity, 0.96)
            XCTAssertGreaterThanOrEqual(rt.dynamicBadgeBorderWidth, 1.0)
            XCTAssertGreaterThan(rt.dynamicBadgeBorderOpacity, std.dynamicBadgeBorderOpacity)

            let hc = BindingWheelChromePolicy.stageChrome(
                isDark: isDark,
                highContrast: true,
                reduceTransparency: false
            )
            XCTAssertGreaterThanOrEqual(hc.subtitleOpacity, 0.90)
            XCTAssertGreaterThanOrEqual(hc.actionInkOpacity, 0.90)
            XCTAssertGreaterThanOrEqual(hc.legendOpacity, 0.90)
            XCTAssertGreaterThan(hc.separatorDotOpacity, std.separatorDotOpacity)
            XCTAssertFalse(hc.dynamicBadgeUsesOpaqueBase)
            XCTAssertGreaterThan(hc.dynamicBadgeBorderWidth, std.dynamicBadgeBorderWidth)
            XCTAssertGreaterThan(hc.dynamicBadgeBorderOpacity, rt.dynamicBadgeBorderOpacity)

            let hcRt = BindingWheelChromePolicy.stageChrome(
                isDark: isDark,
                highContrast: true,
                reduceTransparency: true
            )
            XCTAssertGreaterThanOrEqual(hcRt.subtitleOpacity, 0.90)
            XCTAssertGreaterThanOrEqual(hcRt.actionInkOpacity, 0.90)
            XCTAssertGreaterThanOrEqual(hcRt.legendOpacity, 0.90)
            XCTAssertTrue(hcRt.dynamicBadgeUsesOpaqueBase)
            XCTAssertGreaterThanOrEqual(hcRt.dynamicBadgeBaseOpacity, 0.96)
            XCTAssertGreaterThanOrEqual(hcRt.dynamicBadgeBorderWidth, 1.25)
            XCTAssertGreaterThan(hcRt.dynamicBadgeBorderOpacity, hc.dynamicBadgeBorderOpacity)
        }
    }
}
