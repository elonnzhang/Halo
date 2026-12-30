import CoreGraphics
import Foundation

/// Pure adaptive-material & contrast chrome policy for Settings → Apps'
/// `BindingWheelView`, `SlotEditorPopover`, and `AppsTab` wheel preview stage.
///
/// Preserves the standard smoked-glass appearance when neither Increase
/// Contrast nor Reduce Transparency is enabled, elevates ink and stroke
/// contrast under Increase Contrast, and replaces translucent backings with
/// crisp opaque surfaces and borders under Reduce Transparency.
public enum BindingWheelChromePolicy: Sendable {
    public struct WheelChromeStyle: Equatable, Sendable {
        public let discFillOpacity: Double
        public let outerRingStrokeOpacity: Double
        public let outerRingMidStrokeOpacity: Double
        public let outerRingBottomStrokeOpacity: Double
        public let outerRingStrokeWidth: CGFloat
        public let spokeStrokeOpacity: Double
        public let spokeStrokeWidth: CGFloat
        public let ringDividerStrokeOpacity: Double
        public let ringDividerStrokeWidth: CGFloat
        public let badgeFillOpacity: Double
        public let badgeBorderOpacity: Double
        public let badgeBorderWidth: CGFloat
    }

    public struct PopoverBadgeStyle: Equatable, Sendable {
        public let usesOpaqueBase: Bool
        public let opaqueBaseWhite: Double
        public let opaqueBaseOpacity: Double
        public let tintOverlayOpacity: Double
        public let borderWidth: CGFloat
        public let borderOpacity: Double
    }

    public struct StageChromeStyle: Equatable, Sendable {
        public let titleOpacity: Double
        public let separatorDotOpacity: Double
        public let subtitleOpacity: Double
        public let actionInkOpacity: Double
        public let legendOpacity: Double
        public let dividerOpacity: Double
        public let dynamicBadgeUsesOpaqueBase: Bool
        public let dynamicBadgeBaseWhite: Double
        public let dynamicBadgeBaseOpacity: Double
        public let dynamicBadgeBorderWidth: CGFloat
        public let dynamicBadgeBorderOpacity: Double
    }

    public static func wheelChrome(
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> WheelChromeStyle {
        switch (highContrast, reduceTransparency) {
        case (false, false):
            return WheelChromeStyle(
                discFillOpacity: 0.88,
                outerRingStrokeOpacity: 0.30,
                outerRingMidStrokeOpacity: 0.10,
                outerRingBottomStrokeOpacity: 0.03,
                outerRingStrokeWidth: 1.0,
                spokeStrokeOpacity: 0.10,
                spokeStrokeWidth: 0.6,
                ringDividerStrokeOpacity: 0.14,
                ringDividerStrokeWidth: 0.75,
                badgeFillOpacity: 0.62,
                badgeBorderOpacity: 0.22,
                badgeBorderWidth: 0.5
            )
        case (false, true):
            return WheelChromeStyle(
                discFillOpacity: 1.0,
                outerRingStrokeOpacity: 0.42,
                outerRingMidStrokeOpacity: 0.22,
                outerRingBottomStrokeOpacity: 0.12,
                outerRingStrokeWidth: 1.0,
                spokeStrokeOpacity: 0.18,
                spokeStrokeWidth: 0.85,
                ringDividerStrokeOpacity: 0.24,
                ringDividerStrokeWidth: 1.0,
                badgeFillOpacity: 0.98,
                badgeBorderOpacity: 0.42,
                badgeBorderWidth: 1.0
            )
        case (true, false):
            return WheelChromeStyle(
                discFillOpacity: 0.88,
                outerRingStrokeOpacity: 0.68,
                outerRingMidStrokeOpacity: 0.44,
                outerRingBottomStrokeOpacity: 0.28,
                outerRingStrokeWidth: 1.5,
                spokeStrokeOpacity: 0.32,
                spokeStrokeWidth: 1.0,
                ringDividerStrokeOpacity: 0.38,
                ringDividerStrokeWidth: 1.25,
                badgeFillOpacity: 0.84,
                badgeBorderOpacity: 0.72,
                badgeBorderWidth: 1.25
            )
        case (true, true):
            return WheelChromeStyle(
                discFillOpacity: 1.0,
                outerRingStrokeOpacity: 0.74,
                outerRingMidStrokeOpacity: 0.50,
                outerRingBottomStrokeOpacity: 0.34,
                outerRingStrokeWidth: 1.5,
                spokeStrokeOpacity: 0.36,
                spokeStrokeWidth: 1.0,
                ringDividerStrokeOpacity: 0.44,
                ringDividerStrokeWidth: 1.25,
                badgeFillOpacity: 1.0,
                badgeBorderOpacity: 0.82,
                badgeBorderWidth: 1.25
            )
        }
    }

    public static func popoverBadgeStyle(
        isPinned: Bool,
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> PopoverBadgeStyle {
        if reduceTransparency {
            let opaqueWhite: Double = isDark
                ? (highContrast ? 0.14 : 0.18)
                : (highContrast ? 1.0 : 0.95)
            let borderOpacity: Double
            if highContrast {
                borderOpacity = isPinned ? (isDark ? 0.85 : 0.78) : (isDark ? 0.62 : 0.50)
            } else {
                borderOpacity = isPinned ? (isDark ? 0.52 : 0.44) : (isDark ? 0.34 : 0.26)
            }
            return PopoverBadgeStyle(
                usesOpaqueBase: true,
                opaqueBaseWhite: opaqueWhite,
                opaqueBaseOpacity: 1.0,
                tintOverlayOpacity: isPinned ? (highContrast ? 0.24 : 0.18) : 0.0,
                borderWidth: highContrast ? 1.25 : 1.0,
                borderOpacity: borderOpacity
            )
        }

        if highContrast {
            return PopoverBadgeStyle(
                usesOpaqueBase: false,
                opaqueBaseWhite: isDark ? 0.14 : 1.0,
                opaqueBaseOpacity: 0.0,
                tintOverlayOpacity: isPinned ? 0.22 : 0.0,
                borderWidth: 1.25,
                borderOpacity: isPinned ? (isDark ? 0.78 : 0.72) : (isDark ? 0.55 : 0.42)
            )
        }

        return PopoverBadgeStyle(
            usesOpaqueBase: false,
            opaqueBaseWhite: isDark ? 0.18 : 0.95,
            opaqueBaseOpacity: 0.0,
            tintOverlayOpacity: isPinned ? 0.14 : 0.0,
            borderWidth: 0.0,
            borderOpacity: 0.0
        )
    }

    public static func stageChrome(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> StageChromeStyle {
        let dynamicBadgeBaseWhite: Double = isDark
            ? (highContrast ? 0.14 : 0.18)
            : (highContrast ? 1.0 : 0.96)
        let dynamicBadgeBorderWidth: CGFloat = highContrast ? 1.25 : (reduceTransparency ? 1.0 : 0.75)
        let dynamicBadgeBorderOpacity: Double = {
            switch (highContrast, reduceTransparency) {
            case (false, false): return 0.32
            case (false, true):  return isDark ? 0.56 : 0.48
            case (true, false):  return isDark ? 0.80 : 0.74
            case (true, true):   return isDark ? 0.88 : 0.82
            }
        }()

        return StageChromeStyle(
            titleOpacity: highContrast ? 1.0 : 0.92,
            separatorDotOpacity: highContrast ? 0.68 : 0.38,
            subtitleOpacity: highContrast ? 0.92 : 0.64,
            actionInkOpacity: highContrast ? 0.94 : 0.68,
            legendOpacity: highContrast ? 0.90 : 0.62,
            dividerOpacity: highContrast ? 0.42 : 0.18,
            dynamicBadgeUsesOpaqueBase: reduceTransparency,
            dynamicBadgeBaseWhite: dynamicBadgeBaseWhite,
            dynamicBadgeBaseOpacity: reduceTransparency ? 1.0 : 0.0,
            dynamicBadgeBorderWidth: dynamicBadgeBorderWidth,
            dynamicBadgeBorderOpacity: dynamicBadgeBorderOpacity
        )
    }
}
