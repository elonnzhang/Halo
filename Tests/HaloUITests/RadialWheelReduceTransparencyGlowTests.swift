import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class RadialWheelReduceTransparencyGlowTests: XCTestCase {
    private func sRGB(_ color: Color) -> (r: Double, g: Double, b: Double, a: Double) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        return (
            Double(ns.redComponent),
            Double(ns.greenComponent),
            Double(ns.blueComponent),
            Double(ns.alphaComponent)
        )
    }

    // MARK: - Directional Beam Policy

    func test_shouldRenderDirectionalBeam_exhaustiveMatrix() {
        for enabled in [false, true] {
            for reduceMotion in [false, true] {
                for reduceTransparency in [false, true] {
                    let expected = enabled && !reduceMotion && !reduceTransparency
                    XCTAssertEqual(
                        RadialView.shouldRenderDirectionalBeam(
                            enabled: enabled,
                            reduceMotion: reduceMotion,
                            reduceTransparency: reduceTransparency
                        ),
                        expected,
                        "Mismatch for enabled=\(enabled), reduceMotion=\(reduceMotion), reduceTransparency=\(reduceTransparency)"
                    )
                }
            }
        }
    }

    // MARK: - Active Sector Highlight Style

    func test_activeSectorHighlightStyle_inactiveAlwaysZero() {
        for reduceTransparency in [false, true] {
            for highContrast in [false, true] {
                for isMultiRing in [false, true] {
                    let style = RadialView.activeSectorHighlightStyle(
                        showsInnerGlow: false,
                        reduceTransparency: reduceTransparency,
                        highContrast: highContrast,
                        isMultiRing: isMultiRing
                    )
                    XCTAssertFalse(style.usesBlurredGlow)
                    XCTAssertEqual(style.strokeOpacity, 0.0, accuracy: 0.0001)
                    XCTAssertEqual(style.strokeWidth, 0.0, accuracy: 0.0001)
                    XCTAssertEqual(style.blurRadius, 0.0, accuracy: 0.0001)
                }
            }
        }
    }

    func test_activeSectorHighlightStyle_standardPreservesLegacyBlurredGlow() {
        for highContrast in [false, true] {
            let single = RadialView.activeSectorHighlightStyle(
                showsInnerGlow: true,
                reduceTransparency: false,
                highContrast: highContrast,
                isMultiRing: false
            )
            XCTAssertTrue(single.usesBlurredGlow)
            XCTAssertEqual(single.strokeOpacity, 0.55, accuracy: 0.0001)
            XCTAssertEqual(single.strokeWidth, 6.0, accuracy: 0.0001)
            XCTAssertEqual(single.blurRadius, 8.0, accuracy: 0.0001)

            let multi = RadialView.activeSectorHighlightStyle(
                showsInnerGlow: true,
                reduceTransparency: false,
                highContrast: highContrast,
                isMultiRing: true
            )
            XCTAssertTrue(multi.usesBlurredGlow)
            XCTAssertEqual(multi.strokeOpacity, 0.55, accuracy: 0.0001)
            XCTAssertEqual(multi.strokeWidth, 5.0, accuracy: 0.0001)
            XCTAssertEqual(multi.blurRadius, 6.0, accuracy: 0.0001)
        }
    }

    func test_activeSectorHighlightStyle_reduceTransparencySwitchesToCrispUnblurredStroke() {
        for isMultiRing in [false, true] {
            let stdRT = RadialView.activeSectorHighlightStyle(
                showsInnerGlow: true,
                reduceTransparency: true,
                highContrast: false,
                isMultiRing: isMultiRing
            )
            let hcRT = RadialView.activeSectorHighlightStyle(
                showsInnerGlow: true,
                reduceTransparency: true,
                highContrast: true,
                isMultiRing: isMultiRing
            )
            let legacy = RadialView.activeSectorHighlightStyle(
                showsInnerGlow: true,
                reduceTransparency: false,
                highContrast: false,
                isMultiRing: isMultiRing
            )

            XCTAssertFalse(stdRT.usesBlurredGlow)
            XCTAssertEqual(stdRT.blurRadius, 0.0, accuracy: 0.0001)
            XCTAssertEqual(stdRT.strokeOpacity, 0.85, accuracy: 0.0001)
            XCTAssertEqual(stdRT.strokeWidth, 1.5, accuracy: 0.0001)
            XCTAssertGreaterThan(stdRT.strokeOpacity, legacy.strokeOpacity)

            XCTAssertFalse(hcRT.usesBlurredGlow)
            XCTAssertEqual(hcRT.blurRadius, 0.0, accuracy: 0.0001)
            XCTAssertEqual(hcRT.strokeOpacity, 0.95, accuracy: 0.0001)
            XCTAssertEqual(hcRT.strokeWidth, 2.0, accuracy: 0.0001)
            XCTAssertGreaterThan(hcRT.strokeOpacity, stdRT.strokeOpacity)
            XCTAssertGreaterThan(hcRT.strokeWidth, stdRT.strokeWidth)
        }
    }

    // MARK: - KeyHint Glow Opacity

    func test_keyHintGlowOpacity_exhaustiveMatrix() {
        XCTAssertEqual(
            RadialView.keyHintGlowOpacity(isActive: false, reduceTransparency: false),
            0.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            RadialView.keyHintGlowOpacity(isActive: true, reduceTransparency: false),
            0.75,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            RadialView.keyHintGlowOpacity(isActive: false, reduceTransparency: true),
            0.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            RadialView.keyHintGlowOpacity(isActive: true, reduceTransparency: true),
            0.0,
            accuracy: 0.0001
        )
    }

    func test_keyHintBorderWidth_exhaustiveMatrix() {
        let std = RadialView.keyHintBorderWidth(highContrast: false, reduceTransparency: false)
        let hc = RadialView.keyHintBorderWidth(highContrast: true, reduceTransparency: false)
        let rt = RadialView.keyHintBorderWidth(highContrast: false, reduceTransparency: true)
        let rtHC = RadialView.keyHintBorderWidth(highContrast: true, reduceTransparency: true)

        XCTAssertEqual(std, 0.7, accuracy: 0.0001)
        XCTAssertEqual(hc, 1.1, accuracy: 0.0001)
        XCTAssertEqual(rt, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rtHC, 1.1, accuracy: 0.0001)
        XCTAssertGreaterThan(rt, std)
        XCTAssertGreaterThanOrEqual(rtHC, rt)
        XCTAssertGreaterThanOrEqual(rtHC, hc)
    }

    // MARK: - StatusDot Stroke Style

    func test_statusDotStrokeStyle_standardPreservesLegacyValues() {
        let runningStd = RadialView.statusDotStrokeStyle(
            runState: .running,
            highContrast: false,
            reduceTransparency: false
        )
        XCTAssertEqual(runningStd.strokeOpacity, 0.55, accuracy: 0.0001)
        XCTAssertEqual(runningStd.lineWidth, 0.6, accuracy: 0.0001)

        let runningHC = RadialView.statusDotStrokeStyle(
            runState: .running,
            highContrast: true,
            reduceTransparency: false
        )
        XCTAssertEqual(runningHC.strokeOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(runningHC.lineWidth, 1.0, accuracy: 0.0001)

        let launchableStd = RadialView.statusDotStrokeStyle(
            runState: .launchable,
            highContrast: false,
            reduceTransparency: false
        )
        XCTAssertEqual(launchableStd.strokeOpacity, 0.50, accuracy: 0.0001)
        XCTAssertEqual(launchableStd.lineWidth, 1.2, accuracy: 0.0001)

        let launchableHC = RadialView.statusDotStrokeStyle(
            runState: .launchable,
            highContrast: true,
            reduceTransparency: false
        )
        XCTAssertEqual(launchableHC.strokeOpacity, 0.82, accuracy: 0.0001)
        XCTAssertEqual(launchableHC.lineWidth, 1.6, accuracy: 0.0001)

        let failedStd = RadialView.statusDotStrokeStyle(
            runState: .failed,
            highContrast: false,
            reduceTransparency: false
        )
        XCTAssertEqual(failedStd.strokeOpacity, 0.65, accuracy: 0.0001)
        XCTAssertEqual(failedStd.lineWidth, 0.8, accuracy: 0.0001)

        let failedHC = RadialView.statusDotStrokeStyle(
            runState: .failed,
            highContrast: true,
            reduceTransparency: false
        )
        XCTAssertEqual(failedHC.strokeOpacity, 0.90, accuracy: 0.0001)
        XCTAssertEqual(failedHC.lineWidth, 0.8, accuracy: 0.0001)

        for state: HaloSlot.RunState in [.empty, .launching] {
            for highContrast in [false, true] {
                let s = RadialView.statusDotStrokeStyle(
                    runState: state,
                    highContrast: highContrast,
                    reduceTransparency: false
                )
                XCTAssertEqual(s.strokeOpacity, 0.0, accuracy: 0.0001)
                XCTAssertEqual(s.lineWidth, 0.0, accuracy: 0.0001)
            }
        }
    }

    func test_statusDotStrokeStyle_reduceTransparencyStrengthensAllActiveStates() {
        let runningRT = RadialView.statusDotStrokeStyle(
            runState: .running,
            highContrast: false,
            reduceTransparency: true
        )
        XCTAssertEqual(runningRT.strokeOpacity, 0.82, accuracy: 0.0001)
        XCTAssertEqual(runningRT.lineWidth, 0.9, accuracy: 0.0001)

        let runningRTHC = RadialView.statusDotStrokeStyle(
            runState: .running,
            highContrast: true,
            reduceTransparency: true
        )
        XCTAssertEqual(runningRTHC.strokeOpacity, 0.92, accuracy: 0.0001)
        XCTAssertEqual(runningRTHC.lineWidth, 1.1, accuracy: 0.0001)

        let launchableRT = RadialView.statusDotStrokeStyle(
            runState: .launchable,
            highContrast: false,
            reduceTransparency: true
        )
        XCTAssertEqual(launchableRT.strokeOpacity, 0.80, accuracy: 0.0001)
        XCTAssertEqual(launchableRT.lineWidth, 1.4, accuracy: 0.0001)

        let launchableRTHC = RadialView.statusDotStrokeStyle(
            runState: .launchable,
            highContrast: true,
            reduceTransparency: true
        )
        XCTAssertEqual(launchableRTHC.strokeOpacity, 0.94, accuracy: 0.0001)
        XCTAssertEqual(launchableRTHC.lineWidth, 1.6, accuracy: 0.0001)

        let failedRT = RadialView.statusDotStrokeStyle(
            runState: .failed,
            highContrast: false,
            reduceTransparency: true
        )
        XCTAssertEqual(failedRT.strokeOpacity, 0.85, accuracy: 0.0001)
        XCTAssertEqual(failedRT.lineWidth, 0.95, accuracy: 0.0001)

        let failedRTHC = RadialView.statusDotStrokeStyle(
            runState: .failed,
            highContrast: true,
            reduceTransparency: true
        )
        XCTAssertEqual(failedRTHC.strokeOpacity, 0.95, accuracy: 0.0001)
        XCTAssertEqual(failedRTHC.lineWidth, 1.1, accuracy: 0.0001)

        for state: HaloSlot.RunState in [.running, .launchable, .failed] {
            for highContrast in [false, true] {
                let std = RadialView.statusDotStrokeStyle(
                    runState: state,
                    highContrast: highContrast,
                    reduceTransparency: false
                )
                let rt = RadialView.statusDotStrokeStyle(
                    runState: state,
                    highContrast: highContrast,
                    reduceTransparency: true
                )
                XCTAssertGreaterThan(rt.strokeOpacity, std.strokeOpacity)
                XCTAssertGreaterThanOrEqual(rt.lineWidth, std.lineWidth)
                if !highContrast {
                    XCTAssertGreaterThan(rt.lineWidth, std.lineWidth)
                }
            }
        }

        for state: HaloSlot.RunState in [.empty, .launching] {
            for highContrast in [false, true] {
                let s = RadialView.statusDotStrokeStyle(
                    runState: state,
                    highContrast: highContrast,
                    reduceTransparency: true
                )
                XCTAssertEqual(s.strokeOpacity, 0.0, accuracy: 0.0001)
                XCTAssertEqual(s.lineWidth, 0.0, accuracy: 0.0001)
            }
        }
    }

    // MARK: - WheelChrome RT Tokens

    func test_wheelChrome_keyHintAndLaunchableDotStroke_parityAndReduceTransparencyBoost() {
        for isDark in [true, false] {
            let expectedInk: Double = isDark ? 1.0 : 0.0
            for highContrast in [false, true] {
                let defaultChrome = WheelChrome(isDark: isDark, highContrast: highContrast)
                let stdChrome = WheelChrome(isDark: isDark, highContrast: highContrast, reduceTransparency: false)
                let rtChrome = WheelChrome(isDark: isDark, highContrast: highContrast, reduceTransparency: true)

                let defKey = sRGB(defaultChrome.keyHintEmphasizedStroke)
                let stdKey = sRGB(stdChrome.keyHintEmphasizedStroke)
                let rtKey = sRGB(rtChrome.keyHintEmphasizedStroke)

                XCTAssertEqual(defKey.a, stdKey.a, accuracy: 0.0001)
                XCTAssertEqual(stdKey.a, highContrast ? 0.45 : 0.22, accuracy: 0.01)
                XCTAssertEqual(rtKey.a, highContrast ? 0.58 : 0.38, accuracy: 0.01)
                XCTAssertGreaterThan(rtKey.a, stdKey.a)

                let defDot = sRGB(defaultChrome.launchableDotStroke)
                let stdDot = sRGB(stdChrome.launchableDotStroke)
                let rtDot = sRGB(rtChrome.launchableDotStroke)

                XCTAssertEqual(defDot.a, stdDot.a, accuracy: 0.0001)
                XCTAssertEqual(stdDot.a, highContrast ? 0.82 : 0.50, accuracy: 0.01)
                XCTAssertEqual(rtDot.a, highContrast ? 0.94 : 0.80, accuracy: 0.01)
                XCTAssertGreaterThan(rtDot.a, stdDot.a)

                // Verify WheelChrome.launchableDotStroke stays aligned with StatusDotStrokeStyle.
                XCTAssertEqual(
                    stdDot.a,
                    RadialView.statusDotStrokeStyle(
                        runState: .launchable,
                        highContrast: highContrast,
                        reduceTransparency: false
                    ).strokeOpacity,
                    accuracy: 0.01
                )
                XCTAssertEqual(
                    rtDot.a,
                    RadialView.statusDotStrokeStyle(
                        runState: .launchable,
                        highContrast: highContrast,
                        reduceTransparency: true
                    ).strokeOpacity,
                    accuracy: 0.01
                )

                for sample in [stdKey, rtKey, stdDot, rtDot] {
                    XCTAssertEqual(sample.r, expectedInk, accuracy: 0.01)
                    XCTAssertEqual(sample.g, expectedInk, accuracy: 0.01)
                    XCTAssertEqual(sample.b, expectedInk, accuracy: 0.01)
                }
            }
        }
    }
}
