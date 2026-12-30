import CoreGraphics
import Foundation
import HaloCore

/// Pure layout math for the onboarding illustrations: the ring the intro
/// icons assemble into, the scattered points they fly in from, the mini
/// honeycomb in the ALL demo, and the finish-step particle burst. All
/// offsets are relative to the illustration's centre (y grows downward,
/// matching SwiftUI `.offset`).
public enum OnboardingGeometry {
    /// `count` points evenly spaced on a circle, slot 0 at 12 o'clock and
    /// increasing clockwise, the same convention as the live wheel.
    public static func ringOffsets(count: Int, radius: CGFloat) -> [CGPoint] {
        guard count > 0 else { return [] }
        guard radius.isFinite else { return Array(repeating: .zero, count: count) }
        return (0..<count).map { i in
            let angle = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(count)
            return finitePoint(x: Double(radius) * cos(angle), y: Double(radius) * sin(angle))
        }
    }

    /// Start points for the fly-in: each icon begins further out along a
    /// direction rotated away from its ring slot, so the assembly reads as
    /// a swirl that settles rather than a straight zoom. Deterministic.
    public static func scatterOffsets(count: Int, radius: CGFloat, spread: CGFloat = 2.6) -> [CGPoint] {
        guard count > 0 else { return [] }
        guard radius.isFinite, spread.isFinite else { return Array(repeating: .zero, count: count) }
        return (0..<count).map { i in
            let base = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(count)
            // Alternate the swirl direction and distance so neighbours
            // don't travel in lockstep.
            let twist = (i.isMultiple(of: 2) ? 1.0 : -1.0) * Double.pi * 0.38
            let distance = Double(radius) * Double(spread) * (i.isMultiple(of: 3) ? 1.18 : 1.0)
            guard distance.isFinite else { return .zero }
            let angle = base + twist
            return finitePoint(x: distance * cos(angle), y: distance * sin(angle))
        }
    }

    /// Centre-out hexagonal cells (pointy-top axial layout) for the mini
    /// ALL honeycomb: ring 0 is one cell, ring k adds 6k cells. Returns
    /// exactly `count` offsets ordered ring by ring.
    public static func honeycombOffsets(count: Int, spacing: CGFloat) -> [CGPoint] {
        guard count > 0 else { return [] }
        guard spacing.isFinite else { return Array(repeating: .zero, count: count) }
        var result: [CGPoint] = [.zero]
        // Axial neighbour directions, walked in order around a ring.
        let directions: [(Int, Int)] = [(1, 0), (1, -1), (0, -1), (-1, 0), (-1, 1), (0, 1)]
        var ring = 1
        while result.count < count {
            // Start each ring `ring` steps along direction 4 (-1, +1),
            // then walk its six sides.
            var q = -ring
            var r = ring
            for side in 0..<6 {
                for _ in 0..<ring {
                    guard result.count < count else { break }
                    result.append(axialToOffset(q: q, r: r, spacing: spacing))
                    q += directions[side].0
                    r += directions[side].1
                }
            }
            ring += 1
        }
        return result
    }

    /// Ring index of the honeycomb cell at `index` (0 for the centre).
    /// Used to stagger the bloom centre-out.
    public static func honeycombRing(of index: Int) -> Int {
        guard index > 0 else { return 0 }
        let target = UInt64(index)
        // Total cells across rings 0...r is T(r) = 1 + 3*r*(r + 1).
        // Estimate r from the quadratic root, then refine with exact
        // overflow-safe UInt64 arithmetic so Int.max never overflows or stalls.
        let estimate = ((1.0 + 4.0 * Double(target) / 3.0).squareRoot() - 1.0) / 2.0
        var ring: UInt64 = estimate.isFinite && estimate >= 1 ? UInt64(estimate) : 1

        while let total = centeredHexTotal(ring: ring), total <= target {
            ring += 1
        }
        while ring > 1,
              let prevTotal = centeredHexTotal(ring: ring - 1),
              prevTotal > target {
            ring -= 1
        }
        return Int(ring)
    }

    /// Particle end points for the finish burst: `count` directions around
    /// the circle, each with a deterministic distance in
    /// `[minRadius, maxRadius]` so the burst looks organic but renders the
    /// same every time (and stays testable).
    public static func burstOffsets(count: Int, minRadius: CGFloat, maxRadius: CGFloat) -> [CGPoint] {
        guard count > 0 else { return [] }
        guard minRadius.isFinite, maxRadius.isFinite else { return Array(repeating: .zero, count: count) }
        let lo = Double(min(minRadius, maxRadius))
        let hi = Double(max(minRadius, maxRadius))
        let span = hi - lo
        return (0..<count).map { i in
            // Golden-angle spin decorrelates neighbouring particles.
            let angle = Double(i) * 2.399963229728653
            let t = fract(Double(i) * 0.618033988749895)
            // Fall back to convex combination when hi - lo overflows so
            // t == 0 never evaluates 0 * infinity = NaN.
            let distance = span.isFinite
                ? lo + span * t
                : lo * (1.0 - t) + hi * t
            guard distance.isFinite else { return .zero }
            return finitePoint(x: distance * cos(angle), y: distance * sin(angle))
        }
    }

    /// `fitDiameter` for a practice `RadialView` embedded in an onboarding
    /// step. The view lays itself out as a square of up to this diameter,
    /// so it must fit the container's shorter side (minus `inset` on each
    /// edge) or it spills over the header and status rows around it.
    public static func fittedWheelDiameter(containerSize: CGSize, inset: CGFloat = 4) -> CGFloat {
        guard containerSize.width.isFinite,
              containerSize.height.isFinite,
              containerSize.width > 0,
              containerSize.height > 0,
              inset.isFinite else {
            return 0
        }
        let side = min(containerSize.width, containerSize.height) - 2 * max(0, inset)
        guard side.isFinite else { return 0 }
        return max(0, side)
    }

    /// Slot count safe to assign to `HaloState.slotCount`, whose setter
    /// traps outside `1...maxSlots`. An empty snapshot (no apps yet, or no
    /// app delegate) reports 0 slots; the wheel still needs one.
    public static func safeSlotCount(_ count: Int, maxSlots: Int = WheelSlotResolver.maxDynamicSlotCount) -> Int {
        min(max(1, count), max(1, maxSlots))
    }

    // MARK: - Reduce Transparency chrome styles

    /// Backdrop rendering policy for the Welcome Guide's full-screen aurora
    /// scrim. When Reduce Transparency is enabled, desktop bleed-through and
    /// large Gaussian blur blobs are replaced by a fully opaque adaptive scrim.
    public struct OnboardingBackdropStyle: Equatable, Sendable {
        public let usesOpaqueScrim: Bool
        public let scrimOpacity: Double
        public let rendersBlurBlobs: Bool

        public init(
            usesOpaqueScrim: Bool,
            scrimOpacity: Double,
            rendersBlurBlobs: Bool
        ) {
            self.usesOpaqueScrim = usesOpaqueScrim
            self.scrimOpacity = scrimOpacity
            self.rendersBlurBlobs = rendersBlurBlobs
        }
    }

    public static func onboardingBackdropStyle(
        isDark: Bool,
        reduceTransparency: Bool
    ) -> OnboardingBackdropStyle {
        if reduceTransparency {
            return OnboardingBackdropStyle(
                usesOpaqueScrim: true,
                scrimOpacity: 1.0,
                rendersBlurBlobs: false
            )
        }
        return OnboardingBackdropStyle(
            usesOpaqueScrim: false,
            scrimOpacity: isDark ? 0.70 : 0.42,
            rendersBlurBlobs: true
        )
    }

    /// Card chrome policy for the Welcome Guide container. Preserves the
    /// translucent HUD plate and meniscus when Reduce Transparency is off, and
    /// switches to a crisp opaque adaptive surface when Reduce Transparency is on.
    public struct OnboardingCardChromeStyle: Equatable, Sendable {
        public let usesVisualEffect: Bool
        public let backingOpacity: Double
        public let showsMeniscus: Bool
        public let borderWidth: CGFloat

        public init(
            usesVisualEffect: Bool,
            backingOpacity: Double,
            showsMeniscus: Bool,
            borderWidth: CGFloat
        ) {
            self.usesVisualEffect = usesVisualEffect
            self.backingOpacity = backingOpacity
            self.showsMeniscus = showsMeniscus
            self.borderWidth = borderWidth
        }
    }

    public static func onboardingCardStyle(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> OnboardingCardChromeStyle {
        if reduceTransparency {
            return OnboardingCardChromeStyle(
                usesVisualEffect: false,
                backingOpacity: isDark ? 0.98 : 0.99,
                showsMeniscus: false,
                borderWidth: highContrast ? 1.5 : 1.25
            )
        }
        return OnboardingCardChromeStyle(
            usesVisualEffect: true,
            backingOpacity: highContrast
                ? (isDark ? 0.84 : 0.94)
                : (isDark ? 0.46 : 0.76),
            showsMeniscus: !highContrast,
            borderWidth: highContrast ? 1.5 : 0.9
        )
    }

    /// Shared secondary-chrome surface policy for Settings toasts, profile
    /// capsules, hotkey keycaps, Studio pills, and onboarding glass pills.
    public struct AppGlassSurfaceStyle: Equatable, Sendable {
        public let usesTranslucentGlass: Bool
        public let opaqueBackingOpacity: Double
        public let borderWidth: CGFloat

        public init(
            usesTranslucentGlass: Bool,
            opaqueBackingOpacity: Double,
            borderWidth: CGFloat
        ) {
            self.usesTranslucentGlass = usesTranslucentGlass
            self.opaqueBackingOpacity = opaqueBackingOpacity
            self.borderWidth = borderWidth
        }
    }

    public static func appGlassSurfaceStyle(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> AppGlassSurfaceStyle {
        if reduceTransparency {
            return AppGlassSurfaceStyle(
                usesTranslucentGlass: false,
                opaqueBackingOpacity: isDark ? 0.96 : 0.98,
                borderWidth: highContrast ? 1.5 : 1.0
            )
        }
        return AppGlassSurfaceStyle(
            usesTranslucentGlass: true,
            opaqueBackingOpacity: 0.0,
            borderWidth: highContrast ? 1.25 : 0.75
        )
    }

    /// Interactive sub-surface style for onboarding step cards and status/target
    /// pills (`TriggerCard`, `SummonStep.statusPill`, `AimStep.targetChip`).
    /// Switches faint translucent fills and hairline borders to opaque adaptive
    /// bases with crisp borders under Reduce Transparency while preserving
    /// selected/semantic accent tints.
    public struct OnboardingSubSurfaceStyle: Equatable, Sendable {
        public let usesOpaqueBase: Bool
        public let baseWhite: Double
        public let baseOpacity: Double
        public let tintOverlayOpacity: Double
        public let borderWidth: CGFloat
        public let borderOpacity: Double

        public init(
            usesOpaqueBase: Bool,
            baseWhite: Double,
            baseOpacity: Double,
            tintOverlayOpacity: Double,
            borderWidth: CGFloat,
            borderOpacity: Double
        ) {
            self.usesOpaqueBase = usesOpaqueBase
            self.baseWhite = baseWhite
            self.baseOpacity = baseOpacity
            self.tintOverlayOpacity = tintOverlayOpacity
            self.borderWidth = borderWidth
            self.borderOpacity = borderOpacity
        }
    }

    public static func onboardingSubSurfaceStyle(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool,
        isEmphasized: Bool
    ) -> OnboardingSubSurfaceStyle {
        if reduceTransparency {
            return OnboardingSubSurfaceStyle(
                usesOpaqueBase: true,
                baseWhite: isDark ? (highContrast ? 0.12 : 0.18) : (highContrast ? 1.0 : 0.94),
                baseOpacity: highContrast ? 1.0 : (isDark ? 0.96 : 0.98),
                tintOverlayOpacity: isEmphasized
                    ? (isDark ? (highContrast ? 0.28 : 0.24) : (highContrast ? 0.18 : 0.16))
                    : 0.0,
                borderWidth: highContrast ? 1.5 : (isEmphasized ? 1.25 : 1.0),
                borderOpacity: isDark ? (highContrast ? 0.68 : 0.32) : (highContrast ? 0.55 : 0.24)
            )
        }
        return OnboardingSubSurfaceStyle(
            usesOpaqueBase: false,
            baseWhite: isDark ? 0.0 : 1.0,
            baseOpacity: 0.0,
            tintOverlayOpacity: 0.0,
            borderWidth: highContrast ? 1.5 : (isEmphasized ? 1.0 : 0.75),
            borderOpacity: highContrast ? (isDark ? 0.62 : 0.50) : 0.0
        )
    }

    /// Surface and rim chrome policy for the Welcome Guide's `Keycap` control.
    /// Under Reduce Transparency, switches to a fully opaque cap face (`1.0`)
    /// with crisp borders and zero halo shadow so the dark skirt never bleeds
    /// through; preserves existing translucent and High Contrast visuals when
    /// Reduce Transparency is off.
    public struct OnboardingKeycapChromeStyle: Equatable, Sendable {
        public let usesOpaqueSurface: Bool
        public let topWhite: Double
        public let bottomWhite: Double
        public let surfaceOpacity: Double
        public let borderWidth: CGFloat
        public let borderOpacity: Double
        public let foregroundOpacity: Double
        public let shadowRadius: CGFloat
        public let skirtOpacity: Double

        public init(
            usesOpaqueSurface: Bool,
            topWhite: Double,
            bottomWhite: Double,
            surfaceOpacity: Double,
            borderWidth: CGFloat,
            borderOpacity: Double,
            foregroundOpacity: Double,
            shadowRadius: CGFloat,
            skirtOpacity: Double
        ) {
            self.usesOpaqueSurface = usesOpaqueSurface
            self.topWhite = topWhite
            self.bottomWhite = bottomWhite
            self.surfaceOpacity = surfaceOpacity
            self.borderWidth = borderWidth
            self.borderOpacity = borderOpacity
            self.foregroundOpacity = foregroundOpacity
            self.shadowRadius = shadowRadius
            self.skirtOpacity = skirtOpacity
        }
    }

    public static func onboardingKeycapChromeStyle(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool,
        lit: Bool
    ) -> OnboardingKeycapChromeStyle {
        if reduceTransparency {
            let skirtOpacity: Double = isDark
                ? (highContrast ? 0.72 : 0.56)
                : (highContrast ? 0.52 : 0.36)
            if lit {
                return OnboardingKeycapChromeStyle(
                    usesOpaqueSurface: true,
                    topWhite: isDark ? 1.0 : 0.0,
                    bottomWhite: isDark ? 1.0 : 0.0,
                    surfaceOpacity: 1.0,
                    borderWidth: highContrast ? 1.5 : 1.25,
                    borderOpacity: highContrast ? 0.90 : 0.45,
                    foregroundOpacity: 1.0,
                    shadowRadius: 0,
                    skirtOpacity: skirtOpacity
                )
            }
            return OnboardingKeycapChromeStyle(
                usesOpaqueSurface: true,
                topWhite: isDark ? (highContrast ? 0.14 : 0.20) : (highContrast ? 1.0 : 0.96),
                bottomWhite: isDark ? (highContrast ? 0.10 : 0.15) : (highContrast ? 0.92 : 0.90),
                surfaceOpacity: 1.0,
                borderWidth: highContrast ? 1.5 : 1.0,
                borderOpacity: isDark ? (highContrast ? 0.72 : 0.34) : (highContrast ? 0.62 : 0.26),
                foregroundOpacity: highContrast ? 1.0 : 0.94,
                shadowRadius: 0,
                skirtOpacity: skirtOpacity
            )
        }
        return OnboardingKeycapChromeStyle(
            usesOpaqueSurface: false,
            topWhite: highContrast ? (isDark ? 0.16 : 1.0) : (isDark ? 1.0 : 0.0),
            bottomWhite: highContrast ? (isDark ? 0.10 : 1.0) : (isDark ? 1.0 : 0.0),
            surfaceOpacity: lit ? 1.0 : (highContrast ? (isDark ? 1.0 : 0.96) : 0.22),
            borderWidth: highContrast ? 1.5 : 0.8,
            borderOpacity: highContrast
                ? (lit ? (isDark ? 0.76 : 0.62) : (isDark ? 0.62 : 0.52))
                : 0.35,
            foregroundOpacity: lit ? 1.0 : (highContrast ? 1.0 : 0.88),
            shadowRadius: lit ? 12 : 0,
            skirtOpacity: highContrast ? 0.48 : 0.35
        )
    }

    /// Chrome policy for Welcome Guide demo discs (`AllGridDemo`,
    /// `ActionArcDemo`), `SummonStep.beat` indicators, and secondary labels
    /// (`topBar` skip affordance). Replaces translucent discs and blurred
    /// center halos with opaque adaptive surfaces and crisp strokes under
    /// Reduce Transparency while elevating secondary ink under Increase
    /// Contrast.
    public struct OnboardingDemoChromeStyle: Equatable, Sendable {
        public let usesOpaqueDisc: Bool
        public let discFillWhite: Double
        public let discFillOpacity: Double
        public let discStrokeOpacity: Double
        public let discStrokeWidth: CGFloat
        public let allowsCenterHaloBlur: Bool
        public let inactiveBeatFillWhite: Double
        public let inactiveBeatFillOpacity: Double
        public let inactiveBeatBorderWidth: CGFloat
        public let inactiveBeatBorderOpacity: Double
        public let elevatesSecondaryInkToPrimary: Bool

        public init(
            usesOpaqueDisc: Bool,
            discFillWhite: Double,
            discFillOpacity: Double,
            discStrokeOpacity: Double,
            discStrokeWidth: CGFloat,
            allowsCenterHaloBlur: Bool,
            inactiveBeatFillWhite: Double,
            inactiveBeatFillOpacity: Double,
            inactiveBeatBorderWidth: CGFloat,
            inactiveBeatBorderOpacity: Double,
            elevatesSecondaryInkToPrimary: Bool
        ) {
            self.usesOpaqueDisc = usesOpaqueDisc
            self.discFillWhite = discFillWhite
            self.discFillOpacity = discFillOpacity
            self.discStrokeOpacity = discStrokeOpacity
            self.discStrokeWidth = discStrokeWidth
            self.allowsCenterHaloBlur = allowsCenterHaloBlur
            self.inactiveBeatFillWhite = inactiveBeatFillWhite
            self.inactiveBeatFillOpacity = inactiveBeatFillOpacity
            self.inactiveBeatBorderWidth = inactiveBeatBorderWidth
            self.inactiveBeatBorderOpacity = inactiveBeatBorderOpacity
            self.elevatesSecondaryInkToPrimary = elevatesSecondaryInkToPrimary
        }
    }

    public static func onboardingDemoChromeStyle(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> OnboardingDemoChromeStyle {
        if reduceTransparency {
            return OnboardingDemoChromeStyle(
                usesOpaqueDisc: true,
                discFillWhite: isDark ? (highContrast ? 0.12 : 0.18) : (highContrast ? 1.0 : 0.95),
                discFillOpacity: highContrast ? 1.0 : (isDark ? 0.96 : 0.98),
                discStrokeOpacity: isDark ? (highContrast ? 0.72 : 0.32) : (highContrast ? 0.62 : 0.24),
                discStrokeWidth: highContrast ? 1.5 : 1.0,
                allowsCenterHaloBlur: false,
                inactiveBeatFillWhite: isDark ? (highContrast ? 0.14 : 0.22) : (highContrast ? 1.0 : 0.92),
                inactiveBeatFillOpacity: highContrast ? 1.0 : (isDark ? 0.96 : 0.98),
                inactiveBeatBorderWidth: highContrast ? 1.5 : 1.0,
                inactiveBeatBorderOpacity: isDark ? (highContrast ? 0.70 : 0.34) : (highContrast ? 0.58 : 0.26),
                elevatesSecondaryInkToPrimary: highContrast
            )
        }
        return OnboardingDemoChromeStyle(
            usesOpaqueDisc: false,
            discFillWhite: isDark ? 1.0 : 0.0,
            discFillOpacity: highContrast ? (isDark ? 0.16 : 0.10) : 0.08,
            discStrokeOpacity: highContrast ? (isDark ? 0.58 : 0.48) : 0.22,
            discStrokeWidth: highContrast ? 1.25 : 0.8,
            allowsCenterHaloBlur: true,
            inactiveBeatFillWhite: isDark ? 1.0 : 0.0,
            inactiveBeatFillOpacity: highContrast ? (isDark ? 0.20 : 0.12) : 0.10,
            inactiveBeatBorderWidth: highContrast ? 1.25 : 0.0,
            inactiveBeatBorderOpacity: highContrast ? (isDark ? 0.58 : 0.48) : 0.0,
            elevatesSecondaryInkToPrimary: highContrast
        )
    }

    /// Chrome policy for Welcome Guide emblems and step progress dots
    /// (`IconConstellation`, `PermissionStep`, `FinishStep`, and `StepDots`).
    /// Preserves translucent glows, shadows, and dot opacities in standard mode
    /// while switching blurred halos and shadows to opaque adaptive plates and
    /// crisp `.strokeBorder` rings under Reduce Transparency and Increase
    /// Contrast.
    public struct OnboardingEmblemChromeStyle: Equatable, Sendable {
        public let allowsGlowBlur: Bool
        public let usesOpaqueBadgePlate: Bool
        public let badgePlateWhite: Double
        public let badgePlateOpacity: Double
        public let badgeTintOverlayOpacity: Double
        public let badgeBorderWidth: CGFloat
        public let badgeBorderOpacity: Double
        public let guideRingOpacity: Double
        public let guideRingWidth: CGFloat
        public let symbolShadowOpacity: Double
        public let symbolShadowRadius: CGFloat
        public let stepDotCompletedOpacity: Double
        public let stepDotPendingOpacity: Double
        public let stepDotActiveShadowRadius: CGFloat
        public let stepDotBorderWidth: CGFloat
        public let stepDotBorderOpacity: Double

        public init(
            allowsGlowBlur: Bool,
            usesOpaqueBadgePlate: Bool,
            badgePlateWhite: Double,
            badgePlateOpacity: Double,
            badgeTintOverlayOpacity: Double,
            badgeBorderWidth: CGFloat,
            badgeBorderOpacity: Double,
            guideRingOpacity: Double,
            guideRingWidth: CGFloat,
            symbolShadowOpacity: Double,
            symbolShadowRadius: CGFloat,
            stepDotCompletedOpacity: Double,
            stepDotPendingOpacity: Double,
            stepDotActiveShadowRadius: CGFloat,
            stepDotBorderWidth: CGFloat,
            stepDotBorderOpacity: Double
        ) {
            self.allowsGlowBlur = allowsGlowBlur
            self.usesOpaqueBadgePlate = usesOpaqueBadgePlate
            self.badgePlateWhite = badgePlateWhite
            self.badgePlateOpacity = badgePlateOpacity
            self.badgeTintOverlayOpacity = badgeTintOverlayOpacity
            self.badgeBorderWidth = badgeBorderWidth
            self.badgeBorderOpacity = badgeBorderOpacity
            self.guideRingOpacity = guideRingOpacity
            self.guideRingWidth = guideRingWidth
            self.symbolShadowOpacity = symbolShadowOpacity
            self.symbolShadowRadius = symbolShadowRadius
            self.stepDotCompletedOpacity = stepDotCompletedOpacity
            self.stepDotPendingOpacity = stepDotPendingOpacity
            self.stepDotActiveShadowRadius = stepDotActiveShadowRadius
            self.stepDotBorderWidth = stepDotBorderWidth
            self.stepDotBorderOpacity = stepDotBorderOpacity
        }
    }

    public static func onboardingEmblemChromeStyle(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> OnboardingEmblemChromeStyle {
        let badgePlateWhite: Double = isDark
            ? (highContrast ? 0.12 : 0.18)
            : (highContrast ? 1.0 : 0.96)

        switch (highContrast, reduceTransparency) {
        case (false, false):
            return OnboardingEmblemChromeStyle(
                allowsGlowBlur: true,
                usesOpaqueBadgePlate: false,
                badgePlateWhite: badgePlateWhite,
                badgePlateOpacity: 0.0,
                badgeTintOverlayOpacity: 0.0,
                badgeBorderWidth: 0.0,
                badgeBorderOpacity: 0.0,
                guideRingOpacity: 0.10,
                guideRingWidth: 0.8,
                symbolShadowOpacity: 0.9,
                symbolShadowRadius: 14.0,
                stepDotCompletedOpacity: 0.35,
                stepDotPendingOpacity: 0.14,
                stepDotActiveShadowRadius: 4.0,
                stepDotBorderWidth: 0.0,
                stepDotBorderOpacity: 0.0
            )

        case (false, true):
            return OnboardingEmblemChromeStyle(
                allowsGlowBlur: false,
                usesOpaqueBadgePlate: true,
                badgePlateWhite: badgePlateWhite,
                badgePlateOpacity: isDark ? 0.96 : 0.98,
                badgeTintOverlayOpacity: isDark ? 0.20 : 0.14,
                badgeBorderWidth: 1.0,
                badgeBorderOpacity: 0.45,
                guideRingOpacity: 0.24,
                guideRingWidth: 1.0,
                symbolShadowOpacity: 0.0,
                symbolShadowRadius: 0.0,
                stepDotCompletedOpacity: 0.58,
                stepDotPendingOpacity: 0.38,
                stepDotActiveShadowRadius: 0.0,
                stepDotBorderWidth: 0.75,
                stepDotBorderOpacity: 0.34
            )

        case (true, false):
            return OnboardingEmblemChromeStyle(
                allowsGlowBlur: true,
                usesOpaqueBadgePlate: false,
                badgePlateWhite: badgePlateWhite,
                badgePlateOpacity: 0.0,
                badgeTintOverlayOpacity: 0.0,
                badgeBorderWidth: 1.25,
                badgeBorderOpacity: 0.65,
                guideRingOpacity: 0.36,
                guideRingWidth: 1.25,
                symbolShadowOpacity: 0.9,
                symbolShadowRadius: 14.0,
                stepDotCompletedOpacity: 0.62,
                stepDotPendingOpacity: 0.42,
                stepDotActiveShadowRadius: 4.0,
                stepDotBorderWidth: 0.75,
                stepDotBorderOpacity: 0.50
            )

        case (true, true):
            return OnboardingEmblemChromeStyle(
                allowsGlowBlur: false,
                usesOpaqueBadgePlate: true,
                badgePlateWhite: badgePlateWhite,
                badgePlateOpacity: 1.0,
                badgeTintOverlayOpacity: isDark ? 0.26 : 0.18,
                badgeBorderWidth: 1.5,
                badgeBorderOpacity: 0.85,
                guideRingOpacity: 0.52,
                guideRingWidth: 1.5,
                symbolShadowOpacity: 0.0,
                symbolShadowRadius: 0.0,
                stepDotCompletedOpacity: 0.78,
                stepDotPendingOpacity: 0.58,
                stepDotActiveShadowRadius: 0.0,
                stepDotBorderWidth: 1.0,
                stepDotBorderOpacity: 0.72
            )
        }
    }

    /// Celebration effects policy for the Welcome Guide's expanding
    /// `OnboardingRipple` and `FinishStep` `ParticleBurst`. Under Reduce
    /// Transparency, suppresses the translucent blurred ripple and removes
    /// particle glow shadows while preserving the opaque confetti burst.
    public struct OnboardingCelebrationStyle: Equatable, Sendable {
        public let showsRipple: Bool
        public let showsParticleBurst: Bool
        public let particleShadowRadius: CGFloat

        public init(
            showsRipple: Bool,
            showsParticleBurst: Bool,
            particleShadowRadius: CGFloat
        ) {
            self.showsRipple = showsRipple
            self.showsParticleBurst = showsParticleBurst
            self.particleShadowRadius = particleShadowRadius
        }
    }

    public static func onboardingCelebrationStyle(
        reduceMotion: Bool,
        reduceTransparency: Bool
    ) -> OnboardingCelebrationStyle {
        OnboardingCelebrationStyle(
            showsRipple: !reduceMotion && !reduceTransparency,
            showsParticleBurst: !reduceMotion,
            particleShadowRadius: reduceTransparency ? 0 : 4
        )
    }

    private static func axialToOffset(q: Int, r: Int, spacing: CGFloat) -> CGPoint {
        let x = Double(spacing) * (Double(q) + Double(r) / 2)
        let y = Double(spacing) * (3.0.squareRoot() / 2) * Double(r)
        return finitePoint(x: x, y: y)
    }

    private static func finitePoint(x: Double, y: Double) -> CGPoint {
        let cgX = CGFloat(x)
        let cgY = CGFloat(y)
        guard cgX.isFinite, cgY.isFinite else { return .zero }
        return CGPoint(x: cgX, y: cgY)
    }

    private static func centeredHexTotal(ring: UInt64) -> UInt64? {
        let (rPlusOne, o1) = ring.addingReportingOverflow(1)
        guard !o1 else { return nil }
        let (prod, o2) = ring.multipliedReportingOverflow(by: rPlusOne)
        guard !o2 else { return nil }
        let (tripled, o3) = prod.multipliedReportingOverflow(by: 3)
        guard !o3 else { return nil }
        let (total, o4) = tripled.addingReportingOverflow(1)
        guard !o4 else { return nil }
        return total
    }

    private static func fract(_ value: Double) -> Double {
        value - value.rounded(.down)
    }
}
