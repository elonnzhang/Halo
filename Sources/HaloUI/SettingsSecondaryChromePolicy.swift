import CoreGraphics
import Foundation

/// Pure adaptive surface and border tokens for secondary Settings and Picker
/// views (`AppListPicker`, `AutoSwitchRulesView`, `WhitelistTab`,
/// `ProfileImportPreviewSheet`, and `ConfigDoctorSheet`) across Light/Dark,
/// standard/Increased Contrast, and standard/Reduce Transparency appearances.
///
/// Preserves translucent standard-mode visuals unchanged while guaranteeing
/// genuinely opaque backings under Reduce Transparency and crisp
/// `.strokeBorder` edge elevation under Reduce Transparency and Increase
/// Contrast.
public struct SettingsSecondaryChromePolicy: Equatable, Sendable {
    /// Tokens for `AppListPicker`'s `AppGridTileButtonStyle.TileSurface`
    /// (normal, hovered, pressed, and top-match `Return` states) and
    /// `AppGridSkeletonTile`.
    public struct AppTileChrome: Equatable, Sendable {
        public let usesOpaqueBase: Bool
        public let opaqueBaseWhite: Double

        public let normalFillOpacity: Double
        public let hoveredFillOpacity: Double
        public let pressedFillOpacity: Double

        public let normalBorderOpacity: Double
        public let hoveredBorderOpacity: Double
        public let pressedBorderOpacity: Double
        public let normalBorderWidth: CGFloat
        public let activeBorderWidth: CGFloat

        public let topMatchNormalFillOpacity: Double
        public let topMatchHoveredFillOpacity: Double
        public let topMatchPressedFillOpacity: Double
        public let topMatchBorderOpacity: Double
        public let topMatchBorderWidth: CGFloat

        public let skeletonFillOpacity: Double
        public let skeletonBorderOpacity: Double
        public let skeletonBorderWidth: CGFloat
        public let skeletonPulseStaticOpacity: Double
        public let skeletonPulseMinOpacity: Double
        public let skeletonPulseMaxOpacity: Double

        public init(
            usesOpaqueBase: Bool,
            opaqueBaseWhite: Double,
            normalFillOpacity: Double,
            hoveredFillOpacity: Double,
            pressedFillOpacity: Double,
            normalBorderOpacity: Double,
            hoveredBorderOpacity: Double,
            pressedBorderOpacity: Double,
            normalBorderWidth: CGFloat,
            activeBorderWidth: CGFloat,
            topMatchNormalFillOpacity: Double,
            topMatchHoveredFillOpacity: Double,
            topMatchPressedFillOpacity: Double,
            topMatchBorderOpacity: Double,
            topMatchBorderWidth: CGFloat,
            skeletonFillOpacity: Double,
            skeletonBorderOpacity: Double,
            skeletonBorderWidth: CGFloat,
            skeletonPulseStaticOpacity: Double,
            skeletonPulseMinOpacity: Double,
            skeletonPulseMaxOpacity: Double
        ) {
            self.usesOpaqueBase = usesOpaqueBase
            self.opaqueBaseWhite = opaqueBaseWhite
            self.normalFillOpacity = normalFillOpacity
            self.hoveredFillOpacity = hoveredFillOpacity
            self.pressedFillOpacity = pressedFillOpacity
            self.normalBorderOpacity = normalBorderOpacity
            self.hoveredBorderOpacity = hoveredBorderOpacity
            self.pressedBorderOpacity = pressedBorderOpacity
            self.normalBorderWidth = normalBorderWidth
            self.activeBorderWidth = activeBorderWidth
            self.topMatchNormalFillOpacity = topMatchNormalFillOpacity
            self.topMatchHoveredFillOpacity = topMatchHoveredFillOpacity
            self.topMatchPressedFillOpacity = topMatchPressedFillOpacity
            self.topMatchBorderOpacity = topMatchBorderOpacity
            self.topMatchBorderWidth = topMatchBorderWidth
            self.skeletonFillOpacity = skeletonFillOpacity
            self.skeletonBorderOpacity = skeletonBorderOpacity
            self.skeletonBorderWidth = skeletonBorderWidth
            self.skeletonPulseStaticOpacity = skeletonPulseStaticOpacity
            self.skeletonPulseMinOpacity = skeletonPulseMinOpacity
            self.skeletonPulseMaxOpacity = skeletonPulseMaxOpacity
        }
    }

    /// Tokens for compact capsules: `AutoSwitchRulesView.TriggerAppChip`,
    /// `WhitelistTab`'s `"%d suppressed"` pill, `ProfileImportPreviewSheet`'s
    /// `metaBadge` / `quietMetaPill`, and `ConfigDoctorSheet`'s category count
    /// pill.
    public struct CompactPillChrome: Equatable, Sendable {
        public let usesOpaqueBase: Bool
        public let opaqueBaseWhite: Double
        public let neutralFillOpacity: Double
        /// Border width for `TriggerAppChip` (`0.75 pt` standard).
        public let chipBorderWidth: CGFloat
        /// Border width for `metaBadge` / `quietMetaPill` (`0.5 pt` standard).
        public let metaBorderWidth: CGFloat
        /// Border width for previously borderless count/suppressed badges
        /// (`0.0 pt` standard, `>= 1.0 pt` under HC or RT).
        public let badgeBorderWidth: CGFloat
        public let borderOpacity: Double
        public let badgeBorderOpacity: Double

        public init(
            usesOpaqueBase: Bool,
            opaqueBaseWhite: Double,
            neutralFillOpacity: Double,
            chipBorderWidth: CGFloat,
            metaBorderWidth: CGFloat,
            badgeBorderWidth: CGFloat,
            borderOpacity: Double,
            badgeBorderOpacity: Double
        ) {
            self.usesOpaqueBase = usesOpaqueBase
            self.opaqueBaseWhite = opaqueBaseWhite
            self.neutralFillOpacity = neutralFillOpacity
            self.chipBorderWidth = chipBorderWidth
            self.metaBorderWidth = metaBorderWidth
            self.badgeBorderWidth = badgeBorderWidth
            self.borderOpacity = borderOpacity
            self.badgeBorderOpacity = badgeBorderOpacity
        }
    }

    /// Tokens for `ConfigDoctorSheet`'s healthy (green) and warning (yellow)
    /// inline status banners.
    public struct DoctorBannerChrome: Equatable, Sendable {
        public let usesOpaqueBase: Bool
        public let opaqueBaseWhite: Double
        public let tintFillOpacity: Double
        public let healthyBorderOpacity: Double
        public let warningBorderOpacity: Double
        public let borderWidth: CGFloat

        public init(
            usesOpaqueBase: Bool,
            opaqueBaseWhite: Double,
            tintFillOpacity: Double,
            healthyBorderOpacity: Double,
            warningBorderOpacity: Double,
            borderWidth: CGFloat
        ) {
            self.usesOpaqueBase = usesOpaqueBase
            self.opaqueBaseWhite = opaqueBaseWhite
            self.tintFillOpacity = tintFillOpacity
            self.healthyBorderOpacity = healthyBorderOpacity
            self.warningBorderOpacity = warningBorderOpacity
            self.borderWidth = borderWidth
        }
    }

    /// Ordered steps for resetting the summon hotkey to `⌘⌥Space`.
    /// When a capture session is active, writing the default hotkey before
    /// cancelling capture avoids redundantly re-registering the old (possibly
    /// conflicting) hotkey while resuming triggers.
    public enum HotkeyResetStep: Equatable, Sendable {
        case writeDefaultHotkey
        case cancelCaptureAndResumeTriggers
        case retryRegistrationIfFailed
    }

    public static func hotkeyResetSteps(isCapturing: Bool) -> [HotkeyResetStep] {
        if isCapturing {
            return [.writeDefaultHotkey, .cancelCaptureAndResumeTriggers, .retryRegistrationIfFailed]
        }
        return [.writeDefaultHotkey, .retryRegistrationIfFailed]
    }

    public static let standardSlotCountOptions: [Int] = [4, 6, 8, 10, 12]

    /// Returns the sorted slot-count options for the Settings segmented Picker,
    /// inserting the clamped `currentCount` when a profile uses an odd count
    /// (`5, 7, 9, 11`) so the Picker tag always resolves to a valid segment.
    public static func slotCountOptions(including currentCount: Int) -> [Int] {
        let clamped = max(4, min(12, currentCount))
        if standardSlotCountOptions.contains(clamped) {
            return standardSlotCountOptions
        }
        return (standardSlotCountOptions + [clamped]).sorted()
    }

    public let appTile: AppTileChrome
    public let compactPill: CompactPillChrome
    public let doctorBanner: DoctorBannerChrome

    public init(
        appTile: AppTileChrome,
        compactPill: CompactPillChrome,
        doctorBanner: DoctorBannerChrome
    ) {
        self.appTile = appTile
        self.compactPill = compactPill
        self.doctorBanner = doctorBanner
    }

    public static func resolve(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> SettingsSecondaryChromePolicy {
        let opaqueBaseWhite = isDark ? (highContrast ? 0.12 : 0.16) : 1.0

        let appTile: AppTileChrome
        let compactPill: CompactPillChrome
        let doctorBanner: DoctorBannerChrome

        switch (highContrast, reduceTransparency) {
        case (false, false):
            appTile = AppTileChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: opaqueBaseWhite,
                normalFillOpacity: 0.045,
                hoveredFillOpacity: 0.085,
                pressedFillOpacity: 0.11,
                normalBorderOpacity: 0.07,
                hoveredBorderOpacity: 0.15,
                pressedBorderOpacity: 0.18,
                normalBorderWidth: 0.6,
                activeBorderWidth: 0.6,
                topMatchNormalFillOpacity: 0.10,
                topMatchHoveredFillOpacity: 0.10,
                topMatchPressedFillOpacity: 0.16,
                topMatchBorderOpacity: 0.75,
                topMatchBorderWidth: 1.5,
                skeletonFillOpacity: 0.035,
                skeletonBorderOpacity: 0.055,
                skeletonBorderWidth: 0.6,
                skeletonPulseStaticOpacity: 0.09,
                skeletonPulseMinOpacity: 0.07,
                skeletonPulseMaxOpacity: 0.14
            )
            compactPill = CompactPillChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: opaqueBaseWhite,
                neutralFillOpacity: 0.08,
                chipBorderWidth: 0.75,
                metaBorderWidth: 0.5,
                badgeBorderWidth: 0.0,
                borderOpacity: isDark ? 0.12 : 0.085,
                badgeBorderOpacity: 0.0
            )
            doctorBanner = DoctorBannerChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: opaqueBaseWhite,
                tintFillOpacity: 0.10,
                healthyBorderOpacity: 0.28,
                warningBorderOpacity: 0.30,
                borderWidth: 0.75
            )

        case (false, true):
            let pillBorder = isDark ? 0.30 : 0.24
            appTile = AppTileChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: opaqueBaseWhite,
                normalFillOpacity: isDark ? 0.03 : 0.02,
                hoveredFillOpacity: isDark ? 0.09 : 0.06,
                pressedFillOpacity: isDark ? 0.14 : 0.10,
                normalBorderOpacity: isDark ? 0.28 : 0.22,
                hoveredBorderOpacity: isDark ? 0.42 : 0.34,
                pressedBorderOpacity: isDark ? 0.50 : 0.42,
                normalBorderWidth: 1.0,
                activeBorderWidth: 1.25,
                topMatchNormalFillOpacity: isDark ? 0.20 : 0.14,
                topMatchHoveredFillOpacity: isDark ? 0.24 : 0.18,
                topMatchPressedFillOpacity: isDark ? 0.30 : 0.22,
                topMatchBorderOpacity: 0.85,
                topMatchBorderWidth: 1.75,
                skeletonFillOpacity: 0.02,
                skeletonBorderOpacity: isDark ? 0.24 : 0.18,
                skeletonBorderWidth: 1.0,
                skeletonPulseStaticOpacity: 0.14,
                skeletonPulseMinOpacity: 0.10,
                skeletonPulseMaxOpacity: 0.20
            )
            compactPill = CompactPillChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: opaqueBaseWhite,
                neutralFillOpacity: isDark ? 0.10 : 0.06,
                chipBorderWidth: 1.0,
                metaBorderWidth: 1.0,
                badgeBorderWidth: 1.0,
                borderOpacity: pillBorder,
                badgeBorderOpacity: pillBorder
            )
            doctorBanner = DoctorBannerChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: opaqueBaseWhite,
                tintFillOpacity: isDark ? 0.18 : 0.14,
                healthyBorderOpacity: 0.48,
                warningBorderOpacity: 0.50,
                borderWidth: 1.0
            )

        case (true, false):
            let pillBorder = isDark ? 0.50 : 0.44
            appTile = AppTileChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: opaqueBaseWhite,
                normalFillOpacity: 0.12,
                hoveredFillOpacity: 0.18,
                pressedFillOpacity: 0.22,
                normalBorderOpacity: isDark ? 0.48 : 0.42,
                hoveredBorderOpacity: isDark ? 0.60 : 0.52,
                pressedBorderOpacity: isDark ? 0.68 : 0.58,
                normalBorderWidth: 1.25,
                activeBorderWidth: 1.5,
                topMatchNormalFillOpacity: 0.16,
                topMatchHoveredFillOpacity: 0.20,
                topMatchPressedFillOpacity: 0.26,
                topMatchBorderOpacity: 0.95,
                topMatchBorderWidth: 1.75,
                skeletonFillOpacity: 0.10,
                skeletonBorderOpacity: isDark ? 0.48 : 0.42,
                skeletonBorderWidth: 1.25,
                skeletonPulseStaticOpacity: 0.16,
                skeletonPulseMinOpacity: 0.12,
                skeletonPulseMaxOpacity: 0.22
            )
            compactPill = CompactPillChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: opaqueBaseWhite,
                neutralFillOpacity: isDark ? 0.14 : 0.10,
                chipBorderWidth: 1.25,
                metaBorderWidth: 1.25,
                badgeBorderWidth: 1.25,
                borderOpacity: pillBorder,
                badgeBorderOpacity: pillBorder
            )
            doctorBanner = DoctorBannerChrome(
                usesOpaqueBase: false,
                opaqueBaseWhite: opaqueBaseWhite,
                tintFillOpacity: 0.16,
                healthyBorderOpacity: 0.60,
                warningBorderOpacity: 0.62,
                borderWidth: 1.25
            )

        case (true, true):
            let pillBorder = isDark ? 0.60 : 0.52
            appTile = AppTileChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: opaqueBaseWhite,
                normalFillOpacity: isDark ? 0.05 : 0.03,
                hoveredFillOpacity: isDark ? 0.12 : 0.08,
                pressedFillOpacity: isDark ? 0.18 : 0.12,
                normalBorderOpacity: isDark ? 0.58 : 0.50,
                hoveredBorderOpacity: isDark ? 0.72 : 0.62,
                pressedBorderOpacity: isDark ? 0.80 : 0.70,
                normalBorderWidth: 1.5,
                activeBorderWidth: 1.75,
                topMatchNormalFillOpacity: isDark ? 0.28 : 0.22,
                topMatchHoveredFillOpacity: isDark ? 0.34 : 0.26,
                topMatchPressedFillOpacity: isDark ? 0.40 : 0.32,
                topMatchBorderOpacity: 1.0,
                topMatchBorderWidth: 2.0,
                skeletonFillOpacity: isDark ? 0.04 : 0.03,
                skeletonBorderOpacity: isDark ? 0.54 : 0.46,
                skeletonBorderWidth: 1.5,
                skeletonPulseStaticOpacity: 0.22,
                skeletonPulseMinOpacity: 0.16,
                skeletonPulseMaxOpacity: 0.28
            )
            compactPill = CompactPillChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: opaqueBaseWhite,
                neutralFillOpacity: isDark ? 0.16 : 0.10,
                chipBorderWidth: 1.5,
                metaBorderWidth: 1.5,
                badgeBorderWidth: 1.5,
                borderOpacity: pillBorder,
                badgeBorderOpacity: pillBorder
            )
            doctorBanner = DoctorBannerChrome(
                usesOpaqueBase: true,
                opaqueBaseWhite: opaqueBaseWhite,
                tintFillOpacity: isDark ? 0.24 : 0.18,
                healthyBorderOpacity: 0.78,
                warningBorderOpacity: 0.80,
                borderWidth: 1.5
            )
        }

        return SettingsSecondaryChromePolicy(
            appTile: appTile,
            compactPill: compactPill,
            doctorBanner: doctorBanner
        )
    }
}
