import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class SoftMistGlowTests: XCTestCase {
    // MARK: - Palette analogous hue shifts & wrap-around

    func test_palette_analogousHueShifts_andWrapAroundNearZeroAnd355() {
        let zeroHue = IdentityColor(lightness: 0.65, chroma: 0.18, hue: 0)
        let pZero = SoftMistPalette.resolve(
            identityColor: zeroHue,
            isHovering: true,
            surface: .wheel,
            isDark: true
        )
        XCTAssertFalse(pZero.isNeutralIdle)
        XCTAssertEqual(pZero.primary.color.hue, 0.0, accuracy: 0.001)
        XCTAssertEqual(pZero.secondary.color.hue, 24.0, accuracy: 0.001)
        XCTAssertEqual(pZero.tertiary.color.hue, 338.0, accuracy: 0.001)
        XCTAssertEqual(
            IdentityColor.hueDistance(pZero.primary.color.hue, pZero.secondary.color.hue),
            SoftMistPalette.secondaryHueShift,
            accuracy: 0.001
        )
        XCTAssertEqual(
            IdentityColor.hueDistance(pZero.primary.color.hue, pZero.tertiary.color.hue),
            abs(SoftMistPalette.tertiaryHueShift),
            accuracy: 0.001
        )

        let wrapHue = IdentityColor(lightness: 0.62, chroma: 0.20, hue: 355)
        let pWrap = SoftMistPalette.resolve(
            identityColor: wrapHue,
            isHovering: true,
            surface: .wheel,
            isDark: true
        )
        XCTAssertEqual(pWrap.primary.color.hue, 355.0, accuracy: 0.001)
        XCTAssertEqual(pWrap.secondary.color.hue, 19.0, accuracy: 0.001)
        XCTAssertEqual(pWrap.tertiary.color.hue, 333.0, accuracy: 0.001)
        // Secondary and tertiary lobes have progressively softer chroma.
        XCTAssertLessThan(pWrap.secondary.color.chroma, pWrap.primary.color.chroma)
        XCTAssertLessThan(pWrap.tertiary.color.chroma, pWrap.secondary.color.chroma)
    }

    func test_palette_neutralIdleFallback_isRestrainedCoolMist() {
        let idleDark = SoftMistPalette.resolve(
            identityColor: nil,
            isHovering: false,
            surface: .wheel,
            isDark: true
        )
        let profileDark = SoftMistPalette.resolve(
            identityColor: IdentityColor(lightness: 0.65, chroma: 0.18, hue: 210),
            isHovering: false,
            surface: .wheel,
            isDark: true
        )
        let hoverDark = SoftMistPalette.resolve(
            identityColor: IdentityColor(lightness: 0.65, chroma: 0.18, hue: 210),
            isHovering: true,
            surface: .wheel,
            isDark: true
        )

        XCTAssertTrue(idleDark.isNeutralIdle)
        XCTAssertLessThanOrEqual(idleDark.primary.color.chroma, 0.05)
        XCTAssertEqual(idleDark.primary.color.hue, SoftMistPalette.neutralMistHue, accuracy: 0.001)
        // Opacity hierarchy: hover > profile ambient > neutral idle > 0.
        XCTAssertGreaterThan(hoverDark.primary.opacity, profileDark.primary.opacity)
        XCTAssertGreaterThan(profileDark.primary.opacity, idleDark.primary.opacity)
        XCTAssertGreaterThan(idleDark.tertiary.opacity, 0)
    }

    // MARK: - Dark vs Light vs High-Contrast opacity invariants

    func test_palette_opacityInvariants_acrossAppearancesContrastAndSurfaces() {
        let color = IdentityColor(lightness: 0.64, chroma: 0.19, hue: 145)

        for surface in [SoftMistSurface.wheel, .card] {
            let darkStd = SoftMistPalette.resolve(
                identityColor: color,
                isHovering: true,
                surface: surface,
                isDark: true,
                highContrast: false
            )
            let lightStd = SoftMistPalette.resolve(
                identityColor: color,
                isHovering: true,
                surface: surface,
                isDark: false,
                highContrast: false
            )
            let darkHC = SoftMistPalette.resolve(
                identityColor: color,
                isHovering: true,
                surface: surface,
                isDark: true,
                highContrast: true
            )
            let lightHC = SoftMistPalette.resolve(
                identityColor: color,
                isHovering: true,
                surface: surface,
                isDark: false,
                highContrast: true
            )

            // Dark mode is richer than Light mode.
            XCTAssertGreaterThan(darkStd.primary.opacity, lightStd.primary.opacity)
            XCTAssertGreaterThan(darkStd.secondary.opacity, lightStd.secondary.opacity)
            XCTAssertGreaterThan(darkStd.tertiary.opacity, lightStd.tertiary.opacity)

            // High Contrast calms mist in both appearances so rims/text stay sharp.
            XCTAssertLessThan(darkHC.primary.opacity, darkStd.primary.opacity)
            XCTAssertLessThan(lightHC.primary.opacity, lightStd.primary.opacity)

            // Primary > secondary > tertiary > 0 for every variant.
            for p in [darkStd, lightStd, darkHC, lightHC] {
                XCTAssertGreaterThan(p.primary.opacity, p.secondary.opacity)
                XCTAssertGreaterThan(p.secondary.opacity, p.tertiary.opacity)
                XCTAssertGreaterThan(p.tertiary.opacity, 0)
                XCTAssertLessThanOrEqual(p.primary.opacity, 0.30)
            }
        }
    }

    // MARK: - Breathing phase bounds & Reduce Motion stillness

    func test_breathingSample_boundsAndNoNonFiniteValues() {
        let drift: CGFloat = 10.0
        let period: TimeInterval = 6.0
        let timestamps: [TimeInterval] = [
            0, 0.5, 1.5, 3.0, 4.5, 6.0, 12.345, -4.2, 1_000_000_000.25,
            .nan, .infinity, -.infinity
        ]

        var sawScaleVariation = false
        var sawOffsetVariation = false
        for t in timestamps {
            let s = SoftMistBreathingSample.evaluate(
                at: t,
                period: period,
                driftAmplitude: drift,
                animated: true
            )
            XCTAssertTrue(s.scale.isFinite)
            XCTAssertTrue(s.opacityFactor.isFinite)
            XCTAssertTrue(s.primaryOffset.x.isFinite && s.primaryOffset.y.isFinite)
            XCTAssertTrue(s.secondaryOffset.x.isFinite && s.secondaryOffset.y.isFinite)
            XCTAssertTrue(s.tertiaryOffset.x.isFinite && s.tertiaryOffset.y.isFinite)

            XCTAssertTrue(SoftMistBreathingSample.scaleRange.contains(s.scale))
            XCTAssertTrue(SoftMistBreathingSample.opacityRange.contains(s.opacityFactor))

            for offset in [s.primaryOffset, s.secondaryOffset, s.tertiaryOffset] {
                XCTAssertLessThanOrEqual(abs(offset.x), drift + 0.0001)
                XCTAssertLessThanOrEqual(abs(offset.y), drift + 0.0001)
            }

            if t.isFinite && abs(s.scale - 1.0) > 0.01 { sawScaleVariation = true }
            if t.isFinite && abs(s.primaryOffset.x) > 1.0 { sawOffsetVariation = true }
        }

        XCTAssertTrue(sawScaleVariation, "Animated breath should oscillate scale smoothly")
        XCTAssertTrue(sawOffsetVariation, "Animated breath should gently drift lobes")

        // Degenerate period falls back safely to rest.
        XCTAssertEqual(
            SoftMistBreathingSample.evaluate(at: 2.0, period: 0, driftAmplitude: 10, animated: true),
            .rest
        )
        XCTAssertEqual(
            SoftMistBreathingSample.evaluate(at: 2.0, period: -3, driftAmplitude: 10, animated: true),
            .rest
        )
    }

    func test_breathingSample_whenNotAnimated_returnsStillRestPose() {
        for t in [0.0, 1.5, 3.0, 9.75] {
            let sample = SoftMistBreathingSample.evaluate(
                at: t,
                period: SoftMistBreathingSample.defaultWheelPeriod,
                driftAmplitude: SoftMistBreathingSample.defaultWheelDrift,
                animated: false
            )
            XCTAssertEqual(sample, .rest)
            XCTAssertEqual(sample.primaryOffset, .zero)
            XCTAssertEqual(sample.secondaryOffset, .zero)
            XCTAssertEqual(sample.tertiaryOffset, .zero)
        }
    }

    func test_haloMetrics_stayWithinTotalDiameterAcrossUserDiameters() {
        for haloDiameter in stride(from: CGFloat(280), through: CGFloat(440), by: 40) {
            let totalDiameter = haloDiameter + 280
            let metrics = SoftMistHaloMetrics.resolve(
                haloDiameter: haloDiameter,
                totalDiameter: totalDiameter
            )
            let maxReach = (metrics.primaryDiameter / 2
                + hypot(metrics.primaryBaseOffset.x, metrics.primaryBaseOffset.y)
                + metrics.driftAmplitude) * SoftMistBreathingSample.scaleRange.upperBound
            // Leave comfortable blur headroom inside totalDiameter / 2.
            XCTAssertLessThan(
                maxReach + metrics.blurRadius,
                totalDiameter / 2,
                "Mist lobe must stay comfortably within panel bounds for haloDiameter=\(haloDiameter)"
            )
        }
    }

    func test_haloMetrics_resolve_sanitizesNonFiniteAndHugeInputs() {
        let edgeValues: [CGFloat] = [.nan, .infinity, -.infinity, -50, 0, 380, .greatestFiniteMagnitude]

        for halo in edgeValues {
            for total in edgeValues {
                let m = SoftMistHaloMetrics.resolve(haloDiameter: halo, totalDiameter: total)
                XCTAssertTrue(m.totalDiameter.isFinite && m.totalDiameter >= 1)
                XCTAssertTrue(m.primaryDiameter.isFinite && m.primaryDiameter >= 1)
                XCTAssertTrue(m.secondaryDiameter.isFinite && m.secondaryDiameter >= 1)
                XCTAssertTrue(m.tertiaryDiameter.isFinite && m.tertiaryDiameter >= 1)
                XCTAssertTrue(m.primaryBaseOffset.x.isFinite && m.primaryBaseOffset.y.isFinite)
                XCTAssertTrue(m.secondaryBaseOffset.x.isFinite && m.secondaryBaseOffset.y.isFinite)
                XCTAssertTrue(m.tertiaryBaseOffset.x.isFinite && m.tertiaryBaseOffset.y.isFinite)
                XCTAssertTrue(m.blurRadius.isFinite && m.blurRadius > 0)
                XCTAssertTrue(m.driftAmplitude.isFinite && m.driftAmplitude >= 0)
            }
        }

        // Non-finite haloDiameter falls back to 380; non-finite totalDiameter falls back to safeHalo.
        XCTAssertEqual(
            SoftMistHaloMetrics.resolve(haloDiameter: .nan, totalDiameter: 660),
            SoftMistHaloMetrics.resolve(haloDiameter: 380, totalDiameter: 660)
        )
        XCTAssertEqual(
            SoftMistHaloMetrics.resolve(haloDiameter: 380, totalDiameter: .nan),
            SoftMistHaloMetrics.resolve(haloDiameter: 380, totalDiameter: 380)
        )
        XCTAssertEqual(
            SoftMistHaloMetrics.resolve(haloDiameter: .infinity, totalDiameter: .infinity),
            SoftMistHaloMetrics.resolve(haloDiameter: 380, totalDiameter: 380)
        )
    }

    func test_breathingSample_handlesExtremePeriodsTimesAndDriftAmplitudes() {
        // Huge periods where `period * 400.0` overflows to `.infinity`.
        let hugePeriods: [TimeInterval] = [1e306, 1e307, .greatestFiniteMagnitude]
        let times: [TimeInterval] = [0, 1.0, 1e100, .greatestFiniteMagnitude, -.greatestFiniteMagnitude]
        let drift: CGFloat = 10.0

        for period in hugePeriods {
            for t in times {
                let s = SoftMistBreathingSample.evaluate(
                    at: t,
                    period: period,
                    driftAmplitude: drift,
                    animated: true
                )
                XCTAssertTrue(s.scale.isFinite && SoftMistBreathingSample.scaleRange.contains(s.scale))
                XCTAssertTrue(s.opacityFactor.isFinite && SoftMistBreathingSample.opacityRange.contains(s.opacityFactor))
                XCTAssertTrue(s.primaryOffset.x.isFinite && s.primaryOffset.y.isFinite)
                XCTAssertTrue(s.secondaryOffset.x.isFinite && s.secondaryOffset.y.isFinite)
                XCTAssertTrue(s.tertiaryOffset.x.isFinite && s.tertiaryOffset.y.isFinite)
            }
        }

        // Subnormal / tiny periods where `omega = (2 * .pi) / period` overflows to `.infinity`
        // and non-finite periods fall back cleanly to `.rest`.
        for badPeriod in [TimeInterval.leastNonzeroMagnitude, 1e-310, 1e-308, .nan, .infinity, -.infinity] {
            XCTAssertEqual(
                SoftMistBreathingSample.evaluate(at: 1.5, period: badPeriod, driftAmplitude: drift, animated: true),
                .rest
            )
        }

        // Non-finite or negative drift amplitudes clamp offsets to zero while keeping breath finite.
        for badDrift in [CGFloat.nan, .infinity, -.infinity, -12.0] {
            let s = SoftMistBreathingSample.evaluate(at: 1.5, period: 6.0, driftAmplitude: badDrift, animated: true)
            XCTAssertTrue(s.scale.isFinite && SoftMistBreathingSample.scaleRange.contains(s.scale))
            XCTAssertTrue(s.opacityFactor.isFinite && SoftMistBreathingSample.opacityRange.contains(s.opacityFactor))
            XCTAssertEqual(s.primaryOffset, .zero)
            XCTAssertEqual(s.secondaryOffset, .zero)
            XCTAssertEqual(s.tertiaryOffset, .zero)
        }

        let hugeDriftSample = SoftMistBreathingSample.evaluate(
            at: 1.5,
            period: 6.0,
            driftAmplitude: .greatestFiniteMagnitude,
            animated: true
        )
        XCTAssertTrue(hugeDriftSample.scale.isFinite)
        XCTAssertTrue(hugeDriftSample.opacityFactor.isFinite)
        XCTAssertTrue(hugeDriftSample.primaryOffset.x.isFinite && hugeDriftSample.primaryOffset.y.isFinite)
        XCTAssertTrue(hugeDriftSample.secondaryOffset.x.isFinite && hugeDriftSample.secondaryOffset.y.isFinite)
        XCTAssertTrue(hugeDriftSample.tertiaryOffset.x.isFinite && hugeDriftSample.tertiaryOffset.y.isFinite)
    }

    // MARK: - Hosting views cleanly under normal & Reduce Motion

    func test_softMistHaloView_hostsCleanlyUnderNormalAndReduceMotion() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let total: CGFloat = 660
        let sampleColor = IdentityColor(lightness: 0.64, chroma: 0.18, hue: 285)

        for reduceMotion in [false, true] {
            for isPresented in [false, true] {
                for identity: IdentityColor? in [nil, sampleColor] {
                    let view = SoftMistHaloView(
                        identityColor: identity,
                        isHovering: identity != nil,
                        isPresented: isPresented,
                        isDark: true,
                        highContrast: false,
                        reduceMotion: reduceMotion,
                        haloDiameter: 380,
                        totalDiameter: total
                    )
                    let hosting = NSHostingView(rootView: view)
                    hosting.frame = NSRect(x: 0, y: 0, width: total, height: total)
                    hosting.layoutSubtreeIfNeeded()
                    XCTAssertEqual(hosting.fittingSize.width, total, accuracy: 1.0)
                    XCTAssertEqual(hosting.fittingSize.height, total, accuracy: 1.0)
                }
            }
        }
    }

    func test_softMistWashView_hostsCleanlyAcrossAppearancesAndReduceMotion() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let cardSize = NSSize(width: 720, height: 360)
        let sampleTint = IdentityColor(lightness: 0.68, chroma: 0.16, hue: 190)

        for scheme: ColorScheme in [.dark, .light] {
            for tint: IdentityColor? in [nil, sampleTint] {
                for isActive in [false, true] {
                    let view = SoftMistWashView(
                        identityColor: tint,
                        fallbackColor: .accentColor,
                        cornerRadius: 16,
                        isActive: isActive
                    )
                    .frame(width: cardSize.width, height: cardSize.height)
                    .environment(\.colorScheme, scheme)

                    let hosting = NSHostingView(rootView: view)
                    hosting.frame = NSRect(origin: .zero, size: cardSize)
                    hosting.layoutSubtreeIfNeeded()
                    XCTAssertEqual(hosting.fittingSize.width, cardSize.width, accuracy: 1.0)
                    XCTAssertEqual(hosting.fittingSize.height, cardSize.height, accuracy: 1.0)
                }
            }
        }
    }

    // MARK: - Zero-blur feathered lobe metrics & ImageRenderer smoke

    func test_haloMetrics_featheredDiameter_isFiniteExpandedAndBoundedAcrossWheelScales() {
        let baseDiameters: [CGFloat] = [280, 340, 380, 440, 560, 680]
        let wheelScales: [CGFloat] = [0.80, 1.00, 1.25, 1.50]

        for baseHalo in baseDiameters {
            for scale in wheelScales {
                let haloDiameter = baseHalo * scale
                let totalDiameter = (baseHalo + 280) * scale
                let metrics = SoftMistHaloMetrics.resolve(
                    haloDiameter: haloDiameter,
                    totalDiameter: totalDiameter
                )

                for (base, offset) in [
                    (metrics.primaryDiameter, metrics.primaryBaseOffset),
                    (metrics.secondaryDiameter, metrics.secondaryBaseOffset),
                    (metrics.tertiaryDiameter, metrics.tertiaryBaseOffset),
                ] {
                    let feathered = metrics.featheredDiameter(for: base)
                    XCTAssertTrue(feathered.isFinite, "Feathered diameter must stay finite")
                    XCTAssertGreaterThan(
                        feathered,
                        base,
                        "Feathered diameter must strictly exceed unexpanded core diameter"
                    )
                    XCTAssertEqual(
                        feathered,
                        base + metrics.blurRadius * 2,
                        accuracy: 0.001
                    )
                    XCTAssertLessThan(
                        feathered,
                        metrics.totalDiameter,
                        "Feathered lobe diameter must stay inside metrics.totalDiameter"
                    )

                    let outerReach = (feathered / 2
                        + hypot(offset.x, offset.y)
                        + metrics.driftAmplitude) * SoftMistBreathingSample.scaleRange.upperBound
                    XCTAssertLessThan(
                        outerReach,
                        metrics.totalDiameter / 2,
                        "Feathered lobe reach must stay safely inside totalDiameter/2 for halo=\(haloDiameter), scale=\(scale)"
                    )
                }
            }
        }

        // Non-finite and extreme inputs stay finite and >= 1.
        let extremeMetrics = SoftMistHaloMetrics.resolve(
            haloDiameter: .greatestFiniteMagnitude,
            totalDiameter: .greatestFiniteMagnitude
        )
        for badBase in [CGFloat.nan, .infinity, -.infinity, -10, 0, .greatestFiniteMagnitude] {
            let feathered = extremeMetrics.featheredDiameter(for: badBase)
            XCTAssertTrue(feathered.isFinite && feathered >= 1)
        }
    }

    func test_softMistHaloView_imageRendererSmokeAcrossDarkLightAndReduceMotion() {
        let total: CGFloat = 660
        let sampleColor = IdentityColor(lightness: 0.64, chroma: 0.18, hue: 215)

        let cases: [(isDark: Bool, reduceMotion: Bool, highContrast: Bool, color: IdentityColor?)] = [
            (true, false, false, sampleColor),
            (true, true, false, sampleColor),
            (false, false, false, sampleColor),
            (false, true, false, sampleColor),
            (true, true, true, nil),
            (false, true, true, nil),
        ]

        for c in cases {
            let view = SoftMistHaloView(
                identityColor: c.color,
                isHovering: c.color != nil,
                isPresented: true,
                isDark: c.isDark,
                highContrast: c.highContrast,
                reduceMotion: c.reduceMotion,
                haloDiameter: 380,
                totalDiameter: total
            )
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let cgImage = renderer.cgImage
            XCTAssertNotNil(
                cgImage,
                "ImageRenderer should render SoftMistHaloView (isDark=\(c.isDark), reduceMotion=\(c.reduceMotion))"
            )
            if let cgImage {
                XCTAssertEqual(cgImage.width, Int(total))
                XCTAssertEqual(cgImage.height, Int(total))
            }
        }
    }

    // MARK: - SoftMist animation gating (ALL grid & inactive embedded windows)

    func test_radialView_shouldAnimateSoftMist_matrixAcrossLiveAndEmbeddedModes() {
        let visiblePhases: [HaloState.Phase] = [.idle, .hovering(0), .previewing(1), .committing(2)]

        // Hidden phase never animates regardless of mode, grid state, or window focus.
        for isGridMode in [false, true] {
            for isPracticeMode in [false, true] {
                for isWindowActive in [false, true] {
                    XCTAssertFalse(
                        RadialView.shouldAnimateSoftMist(
                            phase: .hidden,
                            isGridMode: isGridMode,
                            isPracticeMode: isPracticeMode,
                            isWindowActive: isWindowActive
                        ),
                        "Hidden wheel must never animate SoftMist"
                    )
                }
            }
        }

        for phase in visiblePhases {
            // Live Wheel HUD (isPracticeMode == false): animates when visible and
            // not in ALL grid, regardless of controlActiveState (non-activating panel).
            XCTAssertTrue(
                RadialView.shouldAnimateSoftMist(
                    phase: phase,
                    isGridMode: false,
                    isPracticeMode: false,
                    isWindowActive: true
                )
            )
            XCTAssertTrue(
                RadialView.shouldAnimateSoftMist(
                    phase: phase,
                    isGridMode: false,
                    isPracticeMode: false,
                    isWindowActive: false
                ),
                "Live non-activating HUD must not gate SoftMist on controlActiveState"
            )
            // ALL grid obscures the wheel; SoftMist must stop spinning at 30 fps.
            XCTAssertFalse(
                RadialView.shouldAnimateSoftMist(
                    phase: phase,
                    isGridMode: true,
                    isPracticeMode: false,
                    isWindowActive: true
                )
            )
            XCTAssertFalse(
                RadialView.shouldAnimateSoftMist(
                    phase: phase,
                    isGridMode: true,
                    isPracticeMode: false,
                    isWindowActive: false
                )
            )

            // Embedded previews (Studio / Practice / Onboarding: isPracticeMode == true):
            // animate only when visible, not in ALL grid, AND the host window is active.
            XCTAssertTrue(
                RadialView.shouldAnimateSoftMist(
                    phase: phase,
                    isGridMode: false,
                    isPracticeMode: true,
                    isWindowActive: true
                )
            )
            XCTAssertFalse(
                RadialView.shouldAnimateSoftMist(
                    phase: phase,
                    isGridMode: false,
                    isPracticeMode: true,
                    isWindowActive: false
                ),
                "Inactive embedded Practice/Studio window must pause SoftMist"
            )
            XCTAssertFalse(
                RadialView.shouldAnimateSoftMist(
                    phase: phase,
                    isGridMode: true,
                    isPracticeMode: true,
                    isWindowActive: true
                )
            )
            XCTAssertFalse(
                RadialView.shouldAnimateSoftMist(
                    phase: phase,
                    isGridMode: true,
                    isPracticeMode: true,
                    isWindowActive: false
                )
            )
        }
    }

    func test_radialView_shouldAnimateSoftMist_explicitAnimationPauseAndOverlayDefaults() {
        let defaultOverlay = RadialPracticeOverlay(fitDiameter: 300)
        XCTAssertFalse(defaultOverlay.isAnimationPaused)

        let pausedOverlay = RadialPracticeOverlay(fitDiameter: 300, isAnimationPaused: true)
        XCTAssertTrue(pausedOverlay.isAnimationPaused)
        XCTAssertNotEqual(defaultOverlay, pausedOverlay)

        let visiblePhases: [HaloState.Phase] = [.idle, .hovering(0), .previewing(1), .committing(2)]
        var checkedPausedCases = 0

        for phase in [HaloState.Phase.hidden] + visiblePhases {
            for isGridMode in [false, true] {
                for isPracticeMode in [false, true] {
                    for isWindowActive in [false, true] {
                        // Explicit pause always suppresses the 30 fps SoftMist timeline.
                        checkedPausedCases += 1
                        XCTAssertFalse(
                            RadialView.shouldAnimateSoftMist(
                                phase: phase,
                                isGridMode: isGridMode,
                                isPracticeMode: isPracticeMode,
                                isWindowActive: isWindowActive,
                                isAnimationPaused: true
                            ),
                            "isAnimationPaused=true must always pause SoftMist (phase=\(phase), grid=\(isGridMode), practice=\(isPracticeMode), active=\(isWindowActive))"
                        )

                        // Explicit isAnimationPaused=false matches default behavior.
                        let expectedUnpaused = phase != .hidden
                            && !isGridMode
                            && (!isPracticeMode || isWindowActive)
                        XCTAssertEqual(
                            RadialView.shouldAnimateSoftMist(
                                phase: phase,
                                isGridMode: isGridMode,
                                isPracticeMode: isPracticeMode,
                                isWindowActive: isWindowActive,
                                isAnimationPaused: false
                            ),
                            expectedUnpaused,
                            "isAnimationPaused=false mismatch (phase=\(phase), grid=\(isGridMode), practice=\(isPracticeMode), active=\(isWindowActive))"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(checkedPausedCases, 40)

        // Live floating non-activating Wheel (`practice == nil`, default `isAnimationPaused == false`)
        // keeps animating even while `controlActiveState == .inactive`.
        XCTAssertTrue(
            RadialView.shouldAnimateSoftMist(
                phase: .idle,
                isGridMode: false,
                isPracticeMode: false,
                isWindowActive: false
            )
        )
    }

    // MARK: - Deterministic phase evaluation & SoftMistPhaseTimeOverride

    func test_breathingSample_troughMidPhaseAndPeakValues() {
        let period = SoftMistBreathingSample.defaultWheelPeriod
        let drift = SoftMistBreathingSample.defaultWheelDrift

        let trough = SoftMistBreathingSample.evaluate(
            at: 0.0,
            period: period,
            driftAmplitude: drift,
            animated: true
        )
        let midPhase = SoftMistBreathingSample.evaluate(
            at: 1.5,
            period: period,
            driftAmplitude: drift,
            animated: true
        )
        let peak = SoftMistBreathingSample.evaluate(
            at: 3.0,
            period: period,
            driftAmplitude: drift,
            animated: true
        )

        // Trough (t = 0.0, breath = 0.0) hits lower bounds.
        XCTAssertEqual(trough.scale, SoftMistBreathingSample.scaleRange.lowerBound, accuracy: 0.0001)
        XCTAssertEqual(trough.opacityFactor, SoftMistBreathingSample.opacityRange.lowerBound, accuracy: 0.0001)

        // Mid-phase (t = 1.5 = period / 4, breath = 0.5) hits exact midpoint.
        let midScale = (SoftMistBreathingSample.scaleRange.lowerBound + SoftMistBreathingSample.scaleRange.upperBound) / 2
        let midOpacity = (SoftMistBreathingSample.opacityRange.lowerBound + SoftMistBreathingSample.opacityRange.upperBound) / 2
        XCTAssertEqual(midPhase.scale, midScale, accuracy: 0.0001)
        XCTAssertEqual(midPhase.opacityFactor, midOpacity, accuracy: 0.0001)

        // Peak (t = 3.0 = period / 2, breath = 1.0) hits upper bounds.
        XCTAssertEqual(peak.scale, SoftMistBreathingSample.scaleRange.upperBound, accuracy: 0.0001)
        XCTAssertEqual(peak.opacityFactor, SoftMistBreathingSample.opacityRange.upperBound, accuracy: 0.0001)

        // Strict monotonic increase from trough → mid-phase → peak.
        XCTAssertLessThan(trough.scale, midPhase.scale)
        XCTAssertLessThan(midPhase.scale, peak.scale)
        XCTAssertLessThan(trough.opacityFactor, midPhase.opacityFactor)
        XCTAssertLessThan(midPhase.opacityFactor, peak.opacityFactor)

        // Default environment override is nil so live production rendering uses TimelineView.
        XCTAssertNil(SoftMistPhaseTimeOverrideKey.defaultValue)
    }

    func test_softMistHaloView_phaseTimeOverrideRendersDeterministically() throws {
        let total: CGFloat = 240
        let sampleColor = IdentityColor.fromSRGB(r: 0.96, g: 0.24, b: 0.44)

        func renderBytes(at phaseTime: TimeInterval, reduceMotion: Bool = false) throws -> [UInt8] {
            let view = SoftMistHaloView(
                identityColor: sampleColor,
                isHovering: true,
                isPresented: true,
                isDark: true,
                highContrast: false,
                reduceMotion: reduceMotion,
                haloDiameter: 140,
                totalDiameter: total
            )
            .environment(\.softMistPhaseTimeOverride, phaseTime)

            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let cgImage = try XCTUnwrap(renderer.cgImage, "Expected ImageRenderer output for phaseTime=\(phaseTime)")
            let width = cgImage.width
            let height = cgImage.height
            var rgba = [UInt8](repeating: 0, count: width * height * 4)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let ctx = try XCTUnwrap(
                CGContext(
                    data: &rgba,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
            )
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return rgba
        }

        func channelDiffMetrics(_ lhs: [UInt8], _ rhs: [UInt8]) -> (maxDelta: Int, meanDelta: Double) {
            precondition(lhs.count == rhs.count)
            var maxDelta = 0
            var totalDelta = 0
            for i in lhs.indices {
                let d = abs(Int(lhs[i]) - Int(rhs[i]))
                if d > maxDelta { maxDelta = d }
                totalDelta += d
            }
            let meanDelta = lhs.isEmpty ? 0.0 : Double(totalDelta) / Double(lhs.count)
            return (maxDelta, meanDelta)
        }

        // Two separate renders at the same fixed phase time must match within
        // 1-LSB GPU gradient dithering (no wall-clock breathing phase drift).
        let firstMid = try renderBytes(at: 1.5)
        let secondMid = try renderBytes(at: 1.5)
        XCTAssertEqual(firstMid.count, secondMid.count)
        let repeatMetrics = channelDiffMetrics(firstMid, secondMid)
        XCTAssertLessThanOrEqual(
            repeatMetrics.maxDelta,
            1,
            "softMistPhaseTimeOverride repeat render drifted (maxDelta=\(repeatMetrics.maxDelta), meanDelta=\(repeatMetrics.meanDelta))"
        )
        XCTAssertLessThan(
            repeatMetrics.meanDelta,
            0.05,
            "softMistPhaseTimeOverride repeat render mean delta too large (\(repeatMetrics.meanDelta))"
        )

        // Ensure the rendered image is non-empty and that trough (0.0) vs peak (3.0)
        // genuinely reflect distinct breathing poses driven by the override.
        XCTAssertTrue(firstMid.contains(where: { $0 > 0 }), "Expected non-transparent mist pixels")
        let troughBytes = try renderBytes(at: 0.0)
        let peakBytes = try renderBytes(at: 3.0)
        let phaseSpanMetrics = channelDiffMetrics(troughBytes, peakBytes)
        XCTAssertGreaterThan(
            phaseSpanMetrics.maxDelta,
            4,
            "Trough (0.0) vs peak (3.0) phase overrides should visibly change mist intensity/position (maxDelta=\(phaseSpanMetrics.maxDelta))"
        )
        XCTAssertGreaterThan(
            phaseSpanMetrics.meanDelta,
            repeatMetrics.meanDelta * 5.0 + 0.1,
            "Trough vs peak delta (\(phaseSpanMetrics.meanDelta)) should clearly exceed repeat dithering (\(repeatMetrics.meanDelta))"
        )

        // Under Reduce Motion (`shouldAnimate == false`), `softMistPhaseTimeOverride`
        // must still evaluate to the static `.rest` pose, so `0.0` and `3.0` render identically
        // (within 1-LSB GPU gradient dithering).
        let reducedTrough = try renderBytes(at: 0.0, reduceMotion: true)
        let reducedPeak = try renderBytes(at: 3.0, reduceMotion: true)
        let reducedMetrics = channelDiffMetrics(reducedTrough, reducedPeak)
        XCTAssertLessThanOrEqual(
            reducedMetrics.maxDelta,
            1,
            "Reduce Motion must ignore phaseTimeOverride variation (maxDelta=\(reducedMetrics.maxDelta), meanDelta=\(reducedMetrics.meanDelta))"
        )
        XCTAssertLessThan(
            reducedMetrics.meanDelta,
            0.05,
            "Reduce Motion mean delta between phase 0.0 and 3.0 too large (\(reducedMetrics.meanDelta))"
        )
    }

    // MARK: - Reduce Transparency suppression (Halo & Wash)

    private func countVisibleAlphaPixels<V: View>(
        in view: V,
        expectedSize: CGSize
    ) throws -> Int {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        var renderedSize: CGSize = .zero
        var visible = 0
        var createdContext = false
        renderer.render(rasterizationScale: 1) { size, draw in
            renderedSize = size
            let width = max(1, Int(size.width.rounded()))
            let height = max(1, Int(size.height.rounded()))
            var rgba = [UInt8](repeating: 0, count: width * height * 4)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            rgba.withUnsafeMutableBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress,
                      let ctx = CGContext(
                          data: baseAddress,
                          width: width,
                          height: height,
                          bitsPerComponent: 8,
                          bytesPerRow: width * 4,
                          space: colorSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else { return }
                createdContext = true
                draw(ctx)
            }
            for pixelStart in stride(from: 3, to: rgba.count, by: 4) where rgba[pixelStart] > 0 {
                visible += 1
            }
        }
        XCTAssertTrue(createdContext, "Expected CGContext for ImageRenderer.render")
        XCTAssertEqual(renderedSize.width, expectedSize.width, accuracy: 0.5)
        XCTAssertEqual(renderedSize.height, expectedSize.height, accuracy: 0.5)
        return visible
    }

    func test_softMistHaloView_reduceTransparencySuppressesRenderingAndAnimation() throws {
        var checkedCases = 0
        for isPresented in [false, true] {
            for reduceMotion in [false, true] {
                for reduceTransparency in [false, true] {
                    checkedCases += 1
                    XCTAssertEqual(
                        SoftMistHaloView.shouldRender(reduceTransparency: reduceTransparency),
                        !reduceTransparency,
                        "SoftMistHaloView.shouldRender mismatch for reduceTransparency=\(reduceTransparency)"
                    )
                    XCTAssertEqual(
                        SoftMistHaloView.shouldAnimate(
                            isPresented: isPresented,
                            reduceMotion: reduceMotion,
                            reduceTransparency: reduceTransparency
                        ),
                        isPresented && !reduceMotion && !reduceTransparency,
                        "SoftMistHaloView.shouldAnimate mismatch for isPresented=\(isPresented), reduceMotion=\(reduceMotion), reduceTransparency=\(reduceTransparency)"
                    )
                }
            }
        }
        XCTAssertEqual(checkedCases, 8)

        let total: CGFloat = 240
        let sampleColor = IdentityColor.fromSRGB(r: 0.96, g: 0.24, b: 0.44)
        let expectedSize = CGSize(width: total, height: total)

        let standardView = SoftMistHaloView(
            identityColor: sampleColor,
            isHovering: true,
            isPresented: true,
            isDark: true,
            highContrast: false,
            reduceMotion: false,
            reduceTransparency: false,
            haloDiameter: 140,
            totalDiameter: total
        )
        .environment(\.softMistPhaseTimeOverride, 3.0)

        let reducedView = SoftMistHaloView(
            identityColor: sampleColor,
            isHovering: true,
            isPresented: true,
            isDark: true,
            highContrast: false,
            reduceMotion: false,
            reduceTransparency: true,
            haloDiameter: 140,
            totalDiameter: total
        )
        .environment(\.softMistPhaseTimeOverride, 3.0)

        let standardVisible = try countVisibleAlphaPixels(in: standardView, expectedSize: expectedSize)
        let reducedVisible = try countVisibleAlphaPixels(in: reducedView, expectedSize: expectedSize)

        XCTAssertGreaterThan(
            standardVisible,
            0,
            "SoftMistHaloView with reduceTransparency=false must render visible glow pixels"
        )
        XCTAssertEqual(
            reducedVisible,
            0,
            "SoftMistHaloView with reduceTransparency=true must render 0 visible alpha pixels"
        )
    }

    func test_softMistWashView_reduceTransparencySuppressesRenderingAndAnimation() throws {
        var checkedCases = 0
        for isActive in [false, true] {
            for reduceMotion in [false, true] {
                for reduceTransparency in [false, true] {
                    checkedCases += 1
                    XCTAssertEqual(
                        SoftMistWashView.shouldRender(reduceTransparency: reduceTransparency),
                        !reduceTransparency,
                        "SoftMistWashView.shouldRender mismatch for reduceTransparency=\(reduceTransparency)"
                    )
                    XCTAssertEqual(
                        SoftMistWashView.shouldAnimate(
                            isActive: isActive,
                            reduceMotion: reduceMotion,
                            reduceTransparency: reduceTransparency
                        ),
                        isActive && !reduceMotion && !reduceTransparency,
                        "SoftMistWashView.shouldAnimate mismatch for isActive=\(isActive), reduceMotion=\(reduceMotion), reduceTransparency=\(reduceTransparency)"
                    )
                }
            }
        }
        XCTAssertEqual(checkedCases, 8)

        let cardSize = CGSize(width: 240, height: 140)
        let sampleColor = IdentityColor.fromSRGB(r: 0.24, g: 0.62, b: 0.96)

        let standardWash = SoftMistWashView(
            identityColor: sampleColor,
            fallbackColor: .accentColor,
            cornerRadius: 16,
            isActive: true,
            reduceTransparencyOverride: false
        )
        .frame(width: cardSize.width, height: cardSize.height)
        .environment(\.colorScheme, .dark)

        let reducedWash = SoftMistWashView(
            identityColor: sampleColor,
            fallbackColor: .accentColor,
            cornerRadius: 16,
            isActive: true,
            reduceTransparencyOverride: true
        )
        .frame(width: cardSize.width, height: cardSize.height)
        .environment(\.colorScheme, .dark)

        let standardVisible = try countVisibleAlphaPixels(in: standardWash, expectedSize: cardSize)
        let reducedVisible = try countVisibleAlphaPixels(in: reducedWash, expectedSize: cardSize)

        XCTAssertGreaterThan(
            standardVisible,
            0,
            "SoftMistWashView with reduceTransparencyOverride=false must render visible wash pixels"
        )
        XCTAssertEqual(
            reducedVisible,
            0,
            "SoftMistWashView with reduceTransparencyOverride=true must render 0 visible alpha pixels"
        )
    }
}
