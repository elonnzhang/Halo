import XCTest
@testable import HaloUI

final class GeneralSettingsControlsChromeTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    func test_hotkeyRegistrationFailedBanner_exhaustive8CombinationMatrix() {
        var casesChecked = 0
        for isDark in [false, true] {
            for highContrast in [false, true] {
                for reduceTransparency in [false, true] {
                    casesChecked += 1
                    let banner = SettingsSecondaryChromePolicy.resolve(
                        isDark: isDark,
                        highContrast: highContrast,
                        reduceTransparency: reduceTransparency
                    ).doctorBanner
                    let ctx = "(isDark=\(isDark), hc=\(highContrast), rt=\(reduceTransparency))"

                    XCTAssertEqual(banner.usesOpaqueBase, reduceTransparency, ctx)
                    let expectedBaseWhite = isDark ? (highContrast ? 0.12 : 0.16) : 1.0
                    XCTAssertEqual(banner.opaqueBaseWhite, expectedBaseWhite, accuracy: accuracy, ctx)

                    if reduceTransparency {
                        XCTAssertTrue(banner.usesOpaqueBase, "RT banner must have opaque backing \(ctx)")
                        XCTAssertGreaterThanOrEqual(banner.borderWidth, 1.0, ctx)
                        XCTAssertGreaterThanOrEqual(banner.warningBorderOpacity, 0.50, ctx)
                        if highContrast {
                            XCTAssertEqual(banner.borderWidth, 1.5, accuracy: cgAccuracy, ctx)
                            XCTAssertEqual(banner.warningBorderOpacity, 0.80, accuracy: accuracy, ctx)
                            XCTAssertEqual(banner.tintFillOpacity, isDark ? 0.24 : 0.18, accuracy: accuracy, ctx)
                        } else {
                            XCTAssertEqual(banner.borderWidth, 1.0, accuracy: cgAccuracy, ctx)
                            XCTAssertEqual(banner.warningBorderOpacity, 0.50, accuracy: accuracy, ctx)
                            XCTAssertEqual(banner.tintFillOpacity, isDark ? 0.18 : 0.14, accuracy: accuracy, ctx)
                        }
                    } else if highContrast {
                        XCTAssertFalse(banner.usesOpaqueBase, ctx)
                        XCTAssertEqual(banner.tintFillOpacity, 0.16, accuracy: accuracy, ctx)
                        XCTAssertEqual(banner.warningBorderOpacity, 0.62, accuracy: accuracy, ctx)
                        XCTAssertEqual(banner.borderWidth, 1.25, accuracy: cgAccuracy, ctx)
                    } else {
                        // Standard mode zero regression.
                        XCTAssertFalse(banner.usesOpaqueBase, ctx)
                        XCTAssertEqual(banner.tintFillOpacity, 0.10, accuracy: accuracy, ctx)
                        XCTAssertEqual(banner.warningBorderOpacity, 0.30, accuracy: accuracy, ctx)
                        XCTAssertEqual(banner.borderWidth, 0.75, accuracy: cgAccuracy, ctx)
                    }

                    for value in [
                        banner.opaqueBaseWhite,
                        banner.tintFillOpacity,
                        banner.healthyBorderOpacity,
                        banner.warningBorderOpacity,
                    ] {
                        XCTAssertTrue((0.0...1.0).contains(value), "Out-of-bounds value \(value) \(ctx)")
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_hotkeyRegistrationFailedBanner_highContrastAndReduceTransparencyDominance() {
        for isDark in [false, true] {
            let standard = SettingsSecondaryChromePolicy.resolve(
                isDark: isDark, highContrast: false, reduceTransparency: false
            ).doctorBanner
            let rtOnly = SettingsSecondaryChromePolicy.resolve(
                isDark: isDark, highContrast: false, reduceTransparency: true
            ).doctorBanner
            let hcOnly = SettingsSecondaryChromePolicy.resolve(
                isDark: isDark, highContrast: true, reduceTransparency: false
            ).doctorBanner
            let hcRT = SettingsSecondaryChromePolicy.resolve(
                isDark: isDark, highContrast: true, reduceTransparency: true
            ).doctorBanner

            XCTAssertGreaterThan(hcRT.borderWidth, rtOnly.borderWidth)
            XCTAssertGreaterThan(hcRT.borderWidth, hcOnly.borderWidth)
            XCTAssertGreaterThan(hcRT.borderWidth, standard.borderWidth)

            XCTAssertGreaterThan(hcRT.warningBorderOpacity, rtOnly.warningBorderOpacity)
            XCTAssertGreaterThan(hcRT.warningBorderOpacity, hcOnly.warningBorderOpacity)
            XCTAssertGreaterThan(hcRT.warningBorderOpacity, standard.warningBorderOpacity)

            XCTAssertGreaterThan(hcRT.tintFillOpacity, rtOnly.tintFillOpacity)
            XCTAssertGreaterThan(hcRT.tintFillOpacity, hcOnly.tintFillOpacity)
            XCTAssertGreaterThan(hcRT.tintFillOpacity, standard.tintFillOpacity)
        }
    }

    func test_hotkeyResetSteps_whileCapturingWritesDefaultBeforeResumingTriggers() {
        let steps = SettingsSecondaryChromePolicy.hotkeyResetSteps(isCapturing: true)
        XCTAssertEqual(
            steps,
            [.writeDefaultHotkey, .cancelCaptureAndResumeTriggers, .retryRegistrationIfFailed]
        )

        guard let writeIndex = steps.firstIndex(of: .writeDefaultHotkey),
              let cancelIndex = steps.firstIndex(of: .cancelCaptureAndResumeTriggers) else {
            return XCTFail("Expected both writeDefaultHotkey and cancelCaptureAndResumeTriggers")
        }
        XCTAssertLessThan(
            writeIndex,
            cancelIndex,
            "Default hotkey must be written before cancelling capture so trigger resumption registers ⌘⌥Space once"
        )
        XCTAssertEqual(steps.last, .retryRegistrationIfFailed)
    }

    func test_hotkeyResetSteps_whenNotCapturingOmitsCancelCaptureStep() {
        let steps = SettingsSecondaryChromePolicy.hotkeyResetSteps(isCapturing: false)
        XCTAssertEqual(steps, [.writeDefaultHotkey, .retryRegistrationIfFailed])
        XCTAssertFalse(steps.contains(.cancelCaptureAndResumeTriggers))
    }
}
