import XCTest
import AppKit
import SwiftUI
@testable import HaloUI

@MainActor
final class RadialEmptySlotReduceTransparencyTests: XCTestCase {
    private func sRGB(_ color: Color) -> (r: Double, g: Double, b: Double, a: Double) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        return (
            Double(ns.redComponent),
            Double(ns.greenComponent),
            Double(ns.blueComponent),
            Double(ns.alphaComponent)
        )
    }

    // MARK: - WheelChrome Empty-Slot & Hub Fallback Tokens

    func test_wheelChrome_emptySlotAndHubFallback_exhaustiveMatrixPreservesBaselineAndBoostsUnderRT() {
        var combinationsChecked = 0
        for isDark in [true, false] {
            let expectedInk: Double = isDark ? 1.0 : 0.0
            for highContrast in [false, true] {
                combinationsChecked += 1
                let ctx = "(isDark=\(isDark), highContrast=\(highContrast))"

                let defaultChrome = WheelChrome(isDark: isDark, highContrast: highContrast)
                let stdChrome = WheelChrome(isDark: isDark, highContrast: highContrast, reduceTransparency: false)
                let rtChrome = WheelChrome(isDark: isDark, highContrast: highContrast, reduceTransparency: true)

                let tokens: [(
                    name: String,
                    def: Color,
                    std: Color,
                    rt: Color,
                    expectedStd: Double,
                    expectedRT: Double
                )] = [
                    (
                        "emptyMarkStroke",
                        defaultChrome.emptyMarkStroke,
                        stdChrome.emptyMarkStroke,
                        rtChrome.emptyMarkStroke,
                        highContrast ? 0.55 : (isDark ? 0.24 : 0.32),
                        highContrast ? 0.68 : (isDark ? 0.42 : 0.48)
                    ),
                    (
                        "emptyMarkStrokeActive",
                        defaultChrome.emptyMarkStrokeActive,
                        stdChrome.emptyMarkStrokeActive,
                        rtChrome.emptyMarkStrokeActive,
                        highContrast ? 0.85 : (isDark ? 0.42 : 0.50),
                        highContrast ? 0.92 : (isDark ? 0.64 : 0.68)
                    ),
                    (
                        "emptyMarkText",
                        defaultChrome.emptyMarkText,
                        stdChrome.emptyMarkText,
                        rtChrome.emptyMarkText,
                        highContrast ? 0.72 : (isDark ? 0.42 : 0.45),
                        highContrast ? 0.84 : (isDark ? 0.62 : 0.64)
                    ),
                    (
                        "emptyMarkTextActive",
                        defaultChrome.emptyMarkTextActive,
                        stdChrome.emptyMarkTextActive,
                        rtChrome.emptyMarkTextActive,
                        highContrast ? 0.95 : (isDark ? 0.68 : 0.70),
                        highContrast ? 0.98 : (isDark ? 0.82 : 0.84)
                    ),
                    (
                        "hubFallback",
                        defaultChrome.hubFallback,
                        stdChrome.hubFallback,
                        rtChrome.hubFallback,
                        highContrast ? 0.75 : (isDark ? 0.48 : 0.50),
                        highContrast ? 0.86 : (isDark ? 0.68 : 0.70)
                    ),
                ]

                for token in tokens {
                    let defRGBA = sRGB(token.def)
                    let stdRGBA = sRGB(token.std)
                    let rtRGBA = sRGB(token.rt)

                    // Default parameter parity with reduceTransparency: false.
                    XCTAssertEqual(defRGBA.a, stdRGBA.a, accuracy: 0.0001, "\(token.name) default parity \(ctx)")
                    // Exact non-RT baseline preservation.
                    XCTAssertEqual(stdRGBA.a, token.expectedStd, accuracy: 0.01, "\(token.name) std baseline \(ctx)")
                    // Exact RT boosted target.
                    XCTAssertEqual(rtRGBA.a, token.expectedRT, accuracy: 0.01, "\(token.name) RT target \(ctx)")
                    // Strictly higher opacity under RT in every quadrant.
                    XCTAssertGreaterThan(rtRGBA.a, stdRGBA.a, "\(token.name) RT must boost over std \(ctx)")

                    // Ink polarity preserved.
                    for sample in [defRGBA, stdRGBA, rtRGBA] {
                        XCTAssertEqual(sample.r, expectedInk, accuracy: 0.01, "\(token.name) ink r \(ctx)")
                        XCTAssertEqual(sample.g, expectedInk, accuracy: 0.01, "\(token.name) ink g \(ctx)")
                        XCTAssertEqual(sample.b, expectedInk, accuracy: 0.01, "\(token.name) ink b \(ctx)")
                    }
                }

                // Active states strictly exceed idle states under both standard and RT.
                for chrome in [stdChrome, rtChrome] {
                    XCTAssertGreaterThan(
                        sRGB(chrome.emptyMarkStrokeActive).a,
                        sRGB(chrome.emptyMarkStroke).a,
                        "emptyMarkStrokeActive must exceed emptyMarkStroke \(ctx) rt=\(chrome.reduceTransparency)"
                    )
                    XCTAssertGreaterThan(
                        sRGB(chrome.emptyMarkTextActive).a,
                        sRGB(chrome.emptyMarkText).a,
                        "emptyMarkTextActive must exceed emptyMarkText \(ctx) rt=\(chrome.reduceTransparency)"
                    )
                }
            }

            // High Contrast strictly boosts above standard under Reduce Transparency as well.
            let rtStd = WheelChrome(isDark: isDark, highContrast: false, reduceTransparency: true)
            let rtHC = WheelChrome(isDark: isDark, highContrast: true, reduceTransparency: true)
            XCTAssertGreaterThan(sRGB(rtHC.emptyMarkStroke).a, sRGB(rtStd.emptyMarkStroke).a)
            XCTAssertGreaterThan(sRGB(rtHC.emptyMarkStrokeActive).a, sRGB(rtStd.emptyMarkStrokeActive).a)
            XCTAssertGreaterThan(sRGB(rtHC.emptyMarkText).a, sRGB(rtStd.emptyMarkText).a)
            XCTAssertGreaterThan(sRGB(rtHC.emptyMarkTextActive).a, sRGB(rtStd.emptyMarkTextActive).a)
            XCTAssertGreaterThan(sRGB(rtHC.hubFallback).a, sRGB(rtStd.hubFallback).a)
        }
        XCTAssertEqual(combinationsChecked, 4)
    }

    // MARK: - EmptySlotMark.strokeWidth

    func test_emptySlotMark_strokeWidth_exhaustive4CaseMatrix() {
        let defaultStd = EmptySlotMark.strokeWidth(highContrast: false)
        let defaultHC = EmptySlotMark.strokeWidth(highContrast: true)
        let std = EmptySlotMark.strokeWidth(highContrast: false, reduceTransparency: false)
        let rt = EmptySlotMark.strokeWidth(highContrast: false, reduceTransparency: true)
        let hc = EmptySlotMark.strokeWidth(highContrast: true, reduceTransparency: false)
        let hcRT = EmptySlotMark.strokeWidth(highContrast: true, reduceTransparency: true)

        XCTAssertEqual(defaultStd, std, accuracy: 0.0001)
        XCTAssertEqual(defaultHC, hc, accuracy: 0.0001)

        XCTAssertEqual(std, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rt, 1.25, accuracy: 0.0001)
        XCTAssertEqual(hc, 1.35, accuracy: 0.0001)
        XCTAssertEqual(hcRT, 1.35, accuracy: 0.0001)

        XCTAssertGreaterThan(rt, std)
        XCTAssertGreaterThan(hc, rt)
        XCTAssertGreaterThanOrEqual(hcRT, rt)
        XCTAssertGreaterThanOrEqual(hcRT, hc)
    }

    // MARK: - PracticeGuidedPulse.resolvedAppearance

    func test_practiceGuidedPulse_resolvedAppearance_exhaustiveMatrix() {
        var casesChecked = 0
        for reduceMotion in [false, true] {
            for isWindowActive in [false, true] {
                for isAnimationPaused in [false, true] {
                    let animating = PracticeGuidedPulse.shouldAnimate(
                        reduceMotion: reduceMotion,
                        isWindowActive: isWindowActive,
                        isAnimationPaused: isAnimationPaused
                    )
                    for pulsing in [false, true] {
                        casesChecked += 1
                        let ctx = "(rm=\(reduceMotion), active=\(isWindowActive), paused=\(isAnimationPaused), pulsing=\(pulsing))"

                        let defaultAppearance = PracticeGuidedPulse.resolvedAppearance(
                            reduceMotion: reduceMotion,
                            isWindowActive: isWindowActive,
                            isAnimationPaused: isAnimationPaused,
                            pulsing: pulsing
                        )
                        let stdAppearance = PracticeGuidedPulse.resolvedAppearance(
                            reduceMotion: reduceMotion,
                            isWindowActive: isWindowActive,
                            isAnimationPaused: isAnimationPaused,
                            pulsing: pulsing,
                            reduceTransparency: false
                        )
                        let rtAppearance = PracticeGuidedPulse.resolvedAppearance(
                            reduceMotion: reduceMotion,
                            isWindowActive: isWindowActive,
                            isAnimationPaused: isAnimationPaused,
                            pulsing: pulsing,
                            reduceTransparency: true
                        )

                        // Bit-for-bit parity when reduceTransparency is omitted or false.
                        XCTAssertEqual(defaultAppearance.shadowRadius, stdAppearance.shadowRadius, accuracy: 0.0001, ctx)
                        XCTAssertEqual(defaultAppearance.opacity, stdAppearance.opacity, accuracy: 0.0001, ctx)

                        let expectedStdShadow: CGFloat = animating ? (pulsing ? 14 : 4) : 10
                        let expectedOpacity: Double = animating ? (pulsing ? 0.95 : 0.35) : 0.85

                        XCTAssertEqual(stdAppearance.shadowRadius, expectedStdShadow, accuracy: 0.0001, ctx)
                        XCTAssertEqual(stdAppearance.opacity, expectedOpacity, accuracy: 0.0001, ctx)

                        // Under Reduce Transparency, blurred shadow halo is suppressed while crisp stroke opacity stays intact.
                        XCTAssertEqual(rtAppearance.shadowRadius, 0.0, accuracy: 0.0001, "RT must suppress blurred shadow \(ctx)")
                        XCTAssertEqual(rtAppearance.opacity, expectedOpacity, accuracy: 0.0001, "RT must preserve pulse/static opacity \(ctx)")
                        XCTAssertGreaterThan(rtAppearance.opacity, 0.0, ctx)
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 16)
    }
}
