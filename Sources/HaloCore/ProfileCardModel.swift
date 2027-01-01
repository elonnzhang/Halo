import Foundation

/// Visual surface theme for a rendered shareable profile card.
public enum ProfileCardTheme: String, CaseIterable, Sendable, Hashable {
    case dark
    case light
}

/// Pure sRGB RGBA color token for the Share Profile Card surface and typography,
/// shared between `HaloCore` contrast verification and `ProfileCardSheet`.
public struct ProfileCardRGBA: Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    /// Porter-Duff source-over compositing of `self` over `background` in sRGB.
    public func composited(over background: ProfileCardRGBA) -> ProfileCardRGBA {
        let fgA = min(1.0, max(0.0, a.isFinite ? a : 0.0))
        let bgA = min(1.0, max(0.0, background.a.isFinite ? background.a : 0.0))
        let outA = fgA + bgA * (1.0 - fgA)
        guard outA > 0 else {
            return ProfileCardRGBA(r: 0, g: 0, b: 0, a: 0)
        }
        let fgR = min(1.0, max(0.0, r.isFinite ? r : 0.0))
        let fgG = min(1.0, max(0.0, g.isFinite ? g : 0.0))
        let fgB = min(1.0, max(0.0, b.isFinite ? b : 0.0))
        let bgR = min(1.0, max(0.0, background.r.isFinite ? background.r : 0.0))
        let bgG = min(1.0, max(0.0, background.g.isFinite ? background.g : 0.0))
        let bgB = min(1.0, max(0.0, background.b.isFinite ? background.b : 0.0))
        return ProfileCardRGBA(
            r: (fgR * fgA + bgR * bgA * (1.0 - fgA)) / outA,
            g: (fgG * fgA + bgG * bgA * (1.0 - fgA)) / outA,
            b: (fgB * fgA + bgB * bgA * (1.0 - fgA)) / outA,
            a: outA
        )
    }

    /// WCAG 2.1 contrast ratio of `self` composited over `background` against `background`.
    public func wcagContrast(against background: ProfileCardRGBA) -> Double {
        let fg = composited(over: background)
        let fgLum = IdentityColor.relativeLuminance(srgbR: fg.r, srgbG: fg.g, srgbB: fg.b)
        let bgLum = IdentityColor.relativeLuminance(srgbR: background.r, srgbG: background.g, srgbB: background.b)
        return IdentityColor.wcagContrastRatio(fgLum, bgLum)
    }
}

/// WCAG AA-verified monogram tile tokens for `ProfileCardSheet` slots when an
/// app's native icon is unavailable on the current Mac.
public struct ProfileCardMonogramTokens: Equatable, Sendable {
    public let topFill: ProfileCardRGBA
    public let bottomFill: ProfileCardRGBA
    public let border: ProfileCardRGBA
    public let glyphText: ProfileCardRGBA

    public init(
        topFill: ProfileCardRGBA,
        bottomFill: ProfileCardRGBA,
        border: ProfileCardRGBA,
        glyphText: ProfileCardRGBA
    ) {
        self.topFill = topFill
        self.bottomFill = bottomFill
        self.border = border
        self.glyphText = glyphText
    }

    private static let lightGlyphInk = ProfileCardRGBA(r: 0.97, g: 0.98, b: 1.0, a: 1.0)
    private static let darkGlyphInk = ProfileCardRGBA(r: 0.08, g: 0.10, b: 0.15, a: 1.0)

    private static let darkWheelSurfaces: [ProfileCardRGBA] = [
        ProfileCardRGBA(r: 0.134, g: 0.153, b: 0.221, a: 1.0),
        ProfileCardRGBA(r: 0.043, g: 0.051, b: 0.094, a: 1.0),
    ]

    private static let lightWheelSurfaces: [ProfileCardRGBA] = [
        ProfileCardRGBA(r: 0.96, g: 0.97, b: 0.99, a: 1.0),
        ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 1.0),
    ]

    /// Resolves an opaque, hue-preserving tinted monogram tile and high-contrast
    /// glyph ink guaranteed to meet WCAG AA (`>= 4.5:1`) against both `topFill`
    /// and `bottomFill` across the full OKLCH gamut and `nil` tint.
    public static func resolve(
        tint: IdentityColor?,
        theme: ProfileCardTheme
    ) -> ProfileCardMonogramTokens {
        let sanitized = tint?.sanitized()
        let isChromatic = (sanitized?.chroma ?? 0.0) > 0.01
        let hue = isChromatic ? sanitized!.hue : 252.0
        let tileChroma: Double = isChromatic
            ? min(max(sanitized!.chroma, 0.08), 0.19)
            : 0.024

        let useLightPlate: Bool
        switch theme {
        case .dark:
            useLightPlate = false
        case .light:
            if let sanitized {
                useLightPlate = isChromatic ? sanitized.lightness >= 0.72 : sanitized.lightness >= 0.65
            } else {
                useLightPlate = true
            }
        }

        let topL: Double
        let bottomL: Double
        let borderL: Double
        if useLightPlate {
            topL = 0.90
            bottomL = 0.82
            borderL = 0.66
        } else {
            topL = 0.44
            bottomL = 0.34
            borderL = theme == .dark ? 0.58 : 0.28
        }

        let topFill = profileCardGamutMappedRGBA(
            lightness: topL,
            chroma: tileChroma,
            hue: hue,
            alpha: 1.0
        )
        let bottomFill = profileCardGamutMappedRGBA(
            lightness: bottomL,
            chroma: tileChroma,
            hue: hue,
            alpha: 1.0
        )
        let border = profileCardGamutMappedRGBA(
            lightness: borderL,
            chroma: tileChroma,
            hue: hue,
            alpha: 0.88
        )

        let referenceSurfaces = theme == .dark ? darkWheelSurfaces : lightWheelSurfaces
        let effectivePlates = referenceSurfaces.flatMap { surface in
            [topFill.composited(over: surface), bottomFill.composited(over: surface)]
        }

        let lightMinContrast = effectivePlates
            .map { lightGlyphInk.wcagContrast(against: $0) }
            .min() ?? 1.0
        let darkMinContrast = effectivePlates
            .map { darkGlyphInk.wcagContrast(against: $0) }
            .min() ?? 1.0

        let glyphText = lightMinContrast >= darkMinContrast ? lightGlyphInk : darkGlyphInk

        return ProfileCardMonogramTokens(
            topFill: topFill,
            bottomFill: bottomFill,
            border: border,
            glyphText: glyphText
        )
    }
}

/// Unified, WCAG AA-verified surface and typography palette tokens for
/// `ProfileCardSheet`, keeping rendered exports and unit tests in lockstep.
public struct ProfileCardPaletteTokens: Equatable, Sendable {
    public let bgTop: ProfileCardRGBA
    public let bgMid: ProfileCardRGBA
    public let bgBottom: ProfileCardRGBA
    public let legendRowFill: ProfileCardRGBA
    public let primaryText: ProfileCardRGBA
    public let secondaryText: ProfileCardRGBA
    public let eyebrowText: ProfileCardRGBA
    public let footerText: ProfileCardRGBA
    public let slotNumberText: ProfileCardRGBA
    public let badgeFill: ProfileCardRGBA
    public let badgeText: ProfileCardRGBA
    public let neutralDot: ProfileCardRGBA

    public var backgroundStops: [ProfileCardRGBA] {
        [bgTop, bgMid, bgBottom]
    }

    public init(
        bgTop: ProfileCardRGBA,
        bgMid: ProfileCardRGBA,
        bgBottom: ProfileCardRGBA,
        legendRowFill: ProfileCardRGBA,
        primaryText: ProfileCardRGBA,
        secondaryText: ProfileCardRGBA,
        eyebrowText: ProfileCardRGBA,
        footerText: ProfileCardRGBA,
        slotNumberText: ProfileCardRGBA,
        badgeFill: ProfileCardRGBA = ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.075),
        badgeText: ProfileCardRGBA = ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.88),
        neutralDot: ProfileCardRGBA = ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.45)
    ) {
        self.bgTop = bgTop
        self.bgMid = bgMid
        self.bgBottom = bgBottom
        self.legendRowFill = legendRowFill
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.eyebrowText = eyebrowText
        self.footerText = footerText
        self.slotNumberText = slotNumberText
        self.badgeFill = badgeFill
        self.badgeText = badgeText
        self.neutralDot = neutralDot
    }

    public static func resolve(for theme: ProfileCardTheme) -> ProfileCardPaletteTokens {
        switch theme {
        case .dark:
            return ProfileCardPaletteTokens(
                bgTop: ProfileCardRGBA(r: 0.055, g: 0.067, b: 0.118, a: 1.0),
                bgMid: ProfileCardRGBA(r: 0.043, g: 0.051, b: 0.094, a: 1.0),
                bgBottom: ProfileCardRGBA(r: 0.031, g: 0.035, b: 0.067, a: 1.0),
                legendRowFill: ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.052),
                primaryText: ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.95),
                secondaryText: ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.68),
                eyebrowText: ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.62),
                footerText: ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.48),
                slotNumberText: ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.56),
                badgeFill: ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.075),
                badgeText: ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.88),
                neutralDot: ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.45)
            )
        case .light:
            return ProfileCardPaletteTokens(
                bgTop: ProfileCardRGBA(r: 0.976, g: 0.980, b: 0.992, a: 1.0),
                bgMid: ProfileCardRGBA(r: 0.941, g: 0.953, b: 0.976, a: 1.0),
                bgBottom: ProfileCardRGBA(r: 0.914, g: 0.929, b: 0.961, a: 1.0),
                legendRowFill: ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.68),
                primaryText: ProfileCardRGBA(r: 0.09, g: 0.11, b: 0.16, a: 1.0),
                secondaryText: ProfileCardRGBA(r: 0.28, g: 0.32, b: 0.42, a: 1.0),
                eyebrowText: ProfileCardRGBA(r: 0.30, g: 0.34, b: 0.45, a: 1.0),
                footerText: ProfileCardRGBA(r: 0.36, g: 0.40, b: 0.50, a: 1.0),
                slotNumberText: ProfileCardRGBA(r: 0.35, g: 0.39, b: 0.49, a: 1.0),
                badgeFill: ProfileCardRGBA(r: 1.0, g: 1.0, b: 1.0, a: 0.74),
                badgeText: ProfileCardRGBA(r: 0.16, g: 0.20, b: 0.29, a: 1.0),
                neutralDot: ProfileCardRGBA(r: 0.0, g: 0.0, b: 0.0, a: 0.45)
            )
        }
    }

    /// Resolves a legend-row slot indicator dot color meeting WCAG non-text AA
    /// (`>= 3.0:1`) over `legendRowFill` composited on any card background stop.
    /// Chromatic app identity colors preserve their hue via `readableAccent`;
    /// neutral or missing colors fall back to `neutralDot`.
    public static func slotDotColor(
        for identityColor: IdentityColor?,
        theme: ProfileCardTheme
    ) -> ProfileCardRGBA {
        if let color = identityColor?.sanitized(), color.chroma > 0.01 {
            return readableAccent(from: color, for: theme)
        }
        return resolve(for: theme).neutralDot
    }

    /// Resolves a hue-preserving, gamut-mapped accent color for badge icons,
    /// eyebrow dots, and overflow glyphs that guarantees `>= 3.0:1` WCAG
    /// non-text contrast against both direct card background stops and
    /// `badgeFill` / `legendRowFill` surfaces across every input `IdentityColor`.
    public static func readableAccent(
        from tint: IdentityColor?,
        for theme: ProfileCardTheme
    ) -> ProfileCardRGBA {
        let tokens = resolve(for: theme)
        let surfaces: [ProfileCardRGBA] = tokens.backgroundStops
            + tokens.backgroundStops.map { tokens.badgeFill.composited(over: $0) }
            + tokens.backgroundStops.map { tokens.legendRowFill.composited(over: $0) }

        let hue: Double
        let chroma: Double
        var lightness: Double

        if let sanitized = tint?.sanitized() {
            let isChromatic = sanitized.chroma > 0.01
            hue = isChromatic ? sanitized.hue : 256.0
            chroma = isChromatic ? min(max(sanitized.chroma, 0.11), 0.21) : 0.0
            switch theme {
            case .dark:
                lightness = min(0.84, max(0.72, sanitized.lightness))
            case .light:
                lightness = min(0.50, max(0.36, sanitized.lightness))
            }
        } else {
            hue = 256.0
            switch theme {
            case .dark:
                chroma = 0.16
                lightness = 0.74
            case .light:
                chroma = 0.18
                lightness = 0.46
            }
        }

        let targetContrast = 4.0
        var candidate = profileCardGamutMappedRGBA(
            lightness: lightness,
            chroma: chroma,
            hue: hue,
            alpha: 1.0
        )

        for _ in 0..<24 {
            let minContrast = surfaces
                .map { candidate.wcagContrast(against: $0) }
                .min() ?? 1.0
            if minContrast >= targetContrast {
                break
            }
            switch theme {
            case .dark:
                lightness = min(0.96, lightness + 0.02)
            case .light:
                lightness = max(0.20, lightness - 0.02)
            }
            candidate = profileCardGamutMappedRGBA(
                lightness: lightness,
                chroma: chroma,
                hue: hue,
                alpha: 1.0
            )
        }

        return candidate
    }
}

private func profileCardOKLCHToLinearRGB(
    lightness: Double,
    chroma: Double,
    hue: Double
) -> (r: Double, g: Double, b: Double) {
    let h = IdentityColor.wrapHue(hue) * .pi / 180.0
    let a = chroma * cos(h)
    let b = chroma * sin(h)

    let l = lightness + 0.3963377774 * a + 0.2158037573 * b
    let m = lightness - 0.1055613458 * a - 0.0638541728 * b
    let s = lightness - 0.0894841775 * a - 1.2914855480 * b

    let lc = l * l * l
    let mc = m * m * m
    let sc = s * s * s

    let lr = 4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc
    let lg = -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc
    let lb = -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc
    return (lr, lg, lb)
}

private func profileCardIsInSRGBGamut(_ rgb: (r: Double, g: Double, b: Double)) -> Bool {
    rgb.r >= 0.0 && rgb.r <= 1.0
        && rgb.g >= 0.0 && rgb.g <= 1.0
        && rgb.b >= 0.0 && rgb.b <= 1.0
}

private func profileCardGamutMappedRGBA(
    lightness: Double,
    chroma: Double,
    hue: Double,
    alpha: Double = 1.0
) -> ProfileCardRGBA {
    let safeL = min(1.0, max(0.0, lightness.isFinite ? lightness : 0.5))
    let safeC = min(0.5, max(0.0, chroma.isFinite ? chroma : 0.0))
    let safeH = IdentityColor.wrapHue(hue)

    var resolvedC = safeC
    if resolvedC > 0, !profileCardIsInSRGBGamut(profileCardOKLCHToLinearRGB(lightness: safeL, chroma: resolvedC, hue: safeH)) {
        var lo = 0.0
        var hi = resolvedC
        for _ in 0..<12 {
            let mid = (lo + hi) * 0.5
            if profileCardIsInSRGBGamut(profileCardOKLCHToLinearRGB(lightness: safeL, chroma: mid, hue: safeH)) {
                lo = mid
            } else {
                hi = mid
            }
        }
        resolvedC = lo
    }

    let srgb = IdentityColor(lightness: safeL, chroma: resolvedC, hue: safeH).toSRGB()
    return ProfileCardRGBA(r: srgb.r, g: srgb.g, b: srgb.b, a: alpha)
}

/// Kind of export currently in flight for `ProfileCardSheet`.
public enum ProfileCardExportKind: Equatable, Sendable {
    case clipboardCopy
    case savePNG
}

/// Routing destination for completion or error feedback when a Profile Card
/// export finishes.
public enum ProfileCardExportFeedbackRoute: Equatable, Sendable {
    case inSheetConfirmation
    case settingsToast
    case modalAlert
    case drop
}

/// Pure, window-scoped lifecycle policy governing `ProfileCardExportCoordinator`.
public enum ProfileCardExportLifecyclePolicy {
    /// Whether a new Profile Card export (clipboard copy or PNG save) may start.
    public static func canStartExport(
        activeKind: ProfileCardExportKind?,
        isPresentingSavePanel: Bool,
        isWindowOpen: Bool,
        isSheetVisible: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasActiveModalWindow: Bool
    ) -> Bool {
        activeKind == nil
            && !isPresentingSavePanel
            && isWindowOpen
            && isSheetVisible
            && !isMiniaturized
            && !isSystemSuspended
            && !hasActiveModalWindow
    }

    /// Whether an active Profile Card export should be cancelled immediately
    /// when the Settings host window is miniaturized or the system suspends.
    ///
    /// Slow-path clipboard copies abort on pause so icon/color warmup never
    /// continues in the background or silently overwrites the clipboard on
    /// resume. Confirmed PNG file saves are allowed to finish cleanly while
    /// Settings remains open (closing Settings still cancels both).
    public static func shouldCancelActiveExportOnPause(
        activeKind: ProfileCardExportKind?,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        activeKind == .clipboardCopy && (isMiniaturized || isSystemSuspended)
    }

    /// Determines where completion or error feedback should be delivered when a
    /// Profile Card export finishes.
    ///
    /// Matches Halo's Settings window feedback contract:
    /// - Closed Settings (`!isWindowOpen`) drops all feedback.
    /// - Errors present a modal alert only when a sheet is visible, no save
    ///   panel or other modal window is active, and Settings is neither
    ///   miniaturized nor system-suspended; otherwise they fall back to a
    ///   non-blocking Settings toast while Settings remains open.
    /// - Successes animate the in-sheet confirmation badge only when the
    ///   originating sheet instance is still mounted and visible on an active
    ///   Settings window; otherwise they fall back to a non-blocking Settings
    ///   toast while Settings remains open.
    public static func feedbackDelivery(
        isError: Bool,
        isOriginSheetStillMounted: Bool,
        isAnySheetVisible: Bool,
        isWindowOpen: Bool,
        isPresentingSavePanel: Bool,
        hasActiveModalWindow: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> ProfileCardExportFeedbackRoute {
        guard isWindowOpen else { return .drop }
        if isError {
            if isAnySheetVisible
                && !isPresentingSavePanel
                && !hasActiveModalWindow
                && !isMiniaturized
                && !isSystemSuspended {
                return .modalAlert
            }
            return .settingsToast
        }
        if isOriginSheetStillMounted
            && isAnySheetVisible
            && !isMiniaturized
            && !isSystemSuspended {
            return .inSheetConfirmation
        }
        return .settingsToast
    }
}

/// Privacy-clean description of a single radial wheel slot on a profile card.
/// Deliberately carries no bundle IDs, file paths, or usage metrics.
public struct ProfileCardSlot: Identifiable, Equatable, Sendable {
    public let index: Int
    public let displayName: String?
    public let identityColor: IdentityColor?
    public let isPinned: Bool
    public let isEmpty: Bool

    public var id: Int { index }

    public init(
        index: Int,
        displayName: String?,
        identityColor: IdentityColor?,
        isPinned: Bool,
        isEmpty: Bool
    ) {
        self.index = index
        self.displayName = displayName
        self.identityColor = identityColor?.sanitized()
        self.isPinned = isPinned
        self.isEmpty = isEmpty
    }
}

/// Pure, UI-free, privacy-clean snapshot used to render a shareable Halo Profile Card.
/// Contains only user-facing profile metadata, sanitized app display names, ambient tint,
/// and resolved OKLCH identity colors — never bundle IDs, local paths, or usage counts.
public struct ProfileCardModel: Equatable, Sendable {
    public static let defaultFooterTagline = "Halo · Radial Launcher for macOS"

    public let profileName: String
    public let slotCount: Int
    public let pinnedCount: Int
    public let frequencyProfile: FrequencyProfile
    public let slotSource: ProfileSlotSource
    public let isSpatialMemoryActive: Bool
    public let ambientTint: IdentityColor?
    public let slots: [ProfileCardSlot]
    public let footerTagline: String

    /// Number of non-empty slots on the card, including pinned, usage auto-filled,
    /// and open Dock app slots.
    public var populatedCount: Int {
        slots.filter { !$0.isEmpty }.count
    }

    /// True when the card mirrors a concentric multi-ring wheel (13–36 slots).
    public var isMultiRing: Bool { slotCount > 12 }

    /// Whether the Share Profile Card sheet should invalidate its cached Dock
    /// app snapshot and re-scan when open Dock apps change.
    public static func shouldRefreshRunningDockSnapshot(
        slotSource: ProfileSlotSource,
        isVisible: Bool,
        isPaused: Bool = false
    ) -> Bool {
        isVisible && !isPaused && slotSource == .runningDockApps
    }

    /// Whether the Share Profile Card sheet should rebuild its cached snapshot
    /// when 7-day usage history is cleared.
    public static func shouldRefreshUsageSnapshot(
        slotSource: ProfileSlotSource,
        isVisible: Bool,
        isPaused: Bool = false
    ) -> Bool {
        isVisible && !isPaused && slotSource == .usageAndPins
    }

    /// Whether the Share Profile Card sheet should remain open for `profileID`
    /// given the current profile IDs and Settings window visibility.
    public static func shouldKeepSheetOpen(
        profileID: UUID,
        in profileIDs: [UUID],
        isWindowOpen: Bool
    ) -> Bool {
        isWindowOpen && profileIDs.contains(profileID)
    }

    /// Whether an in-flight Profile Card export task should apply its final
    /// side effects (confirmed PNG file write, confirmation UI, toast, or error alert).
    public static func shouldApplyExportSideEffect(
        isTaskCancelled: Bool,
        isMatchingTaskID: Bool,
        isWindowOpen: Bool
    ) -> Bool {
        !isTaskCancelled && isMatchingTaskID && isWindowOpen
    }

    /// Whether the Share Profile Card sheet may be dismissed.
    /// Locked only while `NSSavePanel` is actively presented so dismissing the
    /// sheet remains allowed after confirmation while the PNG write finishes.
    public static func canDismissSheet(
        isPresentingSavePanel: Bool
    ) -> Bool {
        !isPresentingSavePanel
    }

    /// Whether preview controls (such as theme selection) may be mutated.
    public static func canMutatePreviewOptions(
        isPresentingSavePanel: Bool
    ) -> Bool {
        !isPresentingSavePanel
    }

    /// Whether a user-initiated Profile Card PNG save may start.
    public static func canInitiateSavePNG(
        isWindowOpen: Bool,
        isSheetVisible: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        hasActiveModalWindow: Bool,
        isPresentingSavePanel: Bool,
        isExportBusy: Bool
    ) -> Bool {
        isWindowOpen
            && isSheetVisible
            && !isMiniaturized
            && !isSystemSuspended
            && !hasActiveModalWindow
            && !isPresentingSavePanel
            && !isExportBusy
    }

    /// Whether a user-initiated Profile Card clipboard copy may start.
    /// Disallowed when Settings is closed, miniaturized, or system-suspended,
    /// when the sheet is not visible, or while another export is in flight.
    public static func canInitiateClipboardCopy(
        isWindowOpen: Bool,
        isSheetVisible: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        isExportBusy: Bool
    ) -> Bool {
        isWindowOpen && isSheetVisible && !isMiniaturized && !isSystemSuspended && !isExportBusy
    }

    /// Whether an in-flight Profile Card clipboard copy task should mutate
    /// `NSPasteboard` or present completion/error side effects.
    /// Unlike confirmed file saves, clipboard copies abort if Settings is
    /// miniaturized or the session suspends so the user's clipboard in another
    /// app is never overwritten behind their back.
    public static func shouldApplyClipboardCopySideEffect(
        isTaskCancelled: Bool,
        isMatchingTaskID: Bool,
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        !isTaskCancelled && isMatchingTaskID && isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    public init(
        profileName: String,
        slotCount: Int,
        pinnedCount: Int,
        frequencyProfile: FrequencyProfile,
        slotSource: ProfileSlotSource = .usageAndPins,
        isSpatialMemoryActive: Bool = false,
        ambientTint: IdentityColor?,
        slots: [ProfileCardSlot],
        footerTagline: String = Self.defaultFooterTagline
    ) {
        self.profileName = profileName
        self.slotCount = slotCount
        self.pinnedCount = pinnedCount
        self.frequencyProfile = frequencyProfile
        self.slotSource = slotSource
        self.isSpatialMemoryActive = isSpatialMemoryActive
        self.ambientTint = ambientTint?.sanitized()
        self.slots = slots
        self.footerTagline = footerTagline
    }

    /// Resolves an explicit identity color override for `bundleID`, checking
    /// exact trimmed key first and falling back deterministically to a
    /// case-insensitive trimmed match (via `ProfileTransfer.canonicalFirstKeys`).
    /// Returns `nil` when `bundleID` is blank or no override matches.
    public static func resolvedIdentityOverride(
        for bundleID: String,
        in overrides: [String: IdentityColor]
    ) -> IdentityColor? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = overrides[trimmed] {
            return exact
        }
        let targetKey = trimmed.lowercased()
        for key in ProfileTransfer.canonicalFirstKeys(in: overrides) {
            let candidate = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty, candidate.lowercased() == targetKey {
                return overrides[key]
            }
        }
        return nil
    }

    /// Build a privacy-safe card model from a `BindingProfile`.
    ///
    /// - Parameters:
    ///   - profile: Source profile to project onto the card.
    ///   - displayNameForBundleID: Lookup returning a human-readable app name (or `nil`).
    ///     Any returned value that looks like a local path or raw reverse-DNS bundle ID is sanitized.
    ///   - extractedColorForBundleID: Lookup returning the icon-extracted OKLCH color when no
    ///     explicit `identityOverrides` entry exists for the app.
    ///   - resolver: Hue-collision resolver applied in slot order (`0..<slotCount`).
    ///   - footerTagline: Subtle brand mark displayed at the bottom of the card.
    public static func build(
        profile: BindingProfile,
        displayNameForBundleID: (String) -> String?,
        extractedColorForBundleID: (String) -> IdentityColor?,
        resolver: IdentityConflictResolver = IdentityConflictResolver(),
        footerTagline: String = Self.defaultFooterTagline
    ) -> ProfileCardModel {
        let clampedSlotCount = max(4, min(12, profile.slotCount))
        let trimmedProfileName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedProfileName = trimmedProfileName.isEmpty ? "Default" : trimmedProfileName

        var seenBundleIDs: Set<String> = []
        let normalizedBundleIDs: [String?] = (0..<clampedSlotCount).map { index in
            guard index < profile.pinnedBundleIDs.count,
                  let raw = profile.pinnedBundleIDs[index]
            else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenBundleIDs.insert(trimmed.lowercased()).inserted else { return nil }
            return trimmed
        }

        let candidates: [IdentityColor?] = normalizedBundleIDs.map { bundleID in
            guard let bundleID else { return nil }
            if let override = Self.resolvedIdentityOverride(for: bundleID, in: profile.identityOverrides) {
                return override.sanitized()
            }
            return extractedColorForBundleID(bundleID)?.sanitized()
        }

        let resolvedPalette = resolver.resolve(
            candidates: candidates,
            usageOrder: Array(0..<clampedSlotCount),
            n: clampedSlotCount
        )

        var pinnedCount = 0
        let slots: [ProfileCardSlot] = (0..<clampedSlotCount).map { index in
            guard let bundleID = normalizedBundleIDs[index] else {
                return ProfileCardSlot(
                    index: index,
                    displayName: nil,
                    identityColor: nil,
                    isPinned: false,
                    isEmpty: true
                )
            }
            pinnedCount += 1
            let rawName = displayNameForBundleID(bundleID)
            let safeName = sanitizeDisplayName(rawName, fallbackBundleID: bundleID)
            return ProfileCardSlot(
                index: index,
                displayName: safeName,
                identityColor: resolvedPalette[index],
                isPinned: true,
                isEmpty: false
            )
        }

        return ProfileCardModel(
            profileName: resolvedProfileName,
            slotCount: clampedSlotCount,
            pinnedCount: pinnedCount,
            frequencyProfile: profile.frequencyProfile,
            slotSource: profile.slotSource,
            isSpatialMemoryActive: profile.isSpatialMemoryActive,
            ambientTint: profile.tint?.sanitized(),
            slots: slots,
            footerTagline: footerTagline
        )
    }

    /// Build a privacy-safe card model from a live `WheelSlotSnapshot`, so the card shows
    /// exactly what the wheel shows: pinned apps, usage auto-filled apps, and open Dock apps
    /// across 1–36 slots in their real order with their conflict-resolved identity colors.
    ///
    /// - Parameters:
    ///   - profile: Source profile supplying the name, frequency profile, tint, and pins.
    ///   - snapshot: Resolved live wheel slots for `profile`.
    ///   - footerTagline: Subtle brand mark displayed at the bottom of the card.
    public static func build(
        profile: BindingProfile,
        snapshot: WheelSlotSnapshot,
        footerTagline: String = Self.defaultFooterTagline
    ) -> ProfileCardModel {
        let trimmedProfileName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedProfileName = trimmedProfileName.isEmpty ? "Default" : trimmedProfileName

        let pinnedKeys: Set<String> = Set(profile.pinnedBundleIDs.compactMap { raw in
            guard let raw else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed.lowercased()
        })

        let liveSlots = Array(snapshot.slots.prefix(WheelSlotResolver.maxDynamicSlotCount))
        var slots: [ProfileCardSlot] = liveSlots.enumerated().map { position, slot in
            guard let app = slot.app else {
                return ProfileCardSlot(
                    index: position,
                    displayName: nil,
                    identityColor: nil,
                    isPinned: false,
                    isEmpty: true
                )
            }
            let bundleID = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            return ProfileCardSlot(
                index: position,
                displayName: sanitizeDisplayName(app.name, fallbackBundleID: bundleID),
                identityColor: slot.hasCandidateColor ? slot.identityColor.sanitized() : nil,
                isPinned: slot.isPinned && pinnedKeys.contains(bundleID.lowercased()),
                isEmpty: false
            )
        }
        if slots.isEmpty {
            slots = [ProfileCardSlot(index: 0, displayName: nil, identityColor: nil, isPinned: false, isEmpty: true)]
        }

        return ProfileCardModel(
            profileName: resolvedProfileName,
            slotCount: slots.count,
            pinnedCount: slots.filter(\.isPinned).count,
            frequencyProfile: profile.frequencyProfile,
            slotSource: profile.slotSource,
            isSpatialMemoryActive: profile.isSpatialMemoryActive,
            ambientTint: profile.tint?.sanitized(),
            slots: slots,
            footerTagline: footerTagline
        )
    }

    // MARK: - Privacy-Safe Name Sanitization

    private static let commonReverseDNSTLDs: Set<String> = [
        "com", "org", "net", "io", "app", "dev", "co", "edu", "gov",
        "me", "ai", "uk", "de", "jp", "cn", "fr", "ch", "nl", "se",
        "ca", "au", "tv", "gg", "sh", "so", "to", "xyz", "info", "biz",
        "tech", "cloud", "studio", "design", "software", "systems", "company",
    ]

    /// Sanitize an app display name so raw reverse-DNS bundle IDs or local filesystem paths
    /// never leak into an exported profile card.
    public static func sanitizeDisplayName(
        _ rawName: String?,
        fallbackBundleID bundleID: String
    ) -> String {
        let trimmedBundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)

        if let rawName {
            let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let candidate = stripPathAndAppExtension(trimmed)
                let isEchoedBundleID = candidate.caseInsensitiveCompare(trimmedBundleID) == .orderedSame
                if !candidate.isEmpty, !isEchoedBundleID {
                    if !looksLikeReverseDNS(candidate) {
                        return candidate
                    }
                    return lastReverseDNSComponent(from: candidate)
                }
            }
        }

        let fallback = stripPathAndAppExtension(trimmedBundleID)
        guard !fallback.isEmpty else { return "App" }
        return lastReverseDNSComponent(from: fallback)
    }

    private static func stripPathAndAppExtension(_ input: String) -> String {
        var value = input
        let hasPath = value.contains("/") || value.contains("\\")
        if hasPath {
            let normalized = value.replacingOccurrences(of: "\\", with: "/")
            let parts = normalized.split(separator: "/").filter { !$0.isEmpty }
            value = parts.last.map(String.init) ?? ""
        }
        if (hasPath || !looksLikeReverseDNS(value)), value.lowercased().hasSuffix(".app"), value.count > 4 {
            value = String(value.dropLast(4))
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func looksLikeReverseDNS(_ value: String) -> Bool {
        guard value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !value.contains("/"),
              !value.contains("\\")
        else { return false }

        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }) else { return false }

        let first = String(parts[0])
        if parts.count >= 3 {
            let isLowercaseFirstSegment = first.first.map { $0.isASCII && $0.isLowercase } == true
                && first.allSatisfy { ch in
                    ch.isASCII && (ch.isLowercase || ch.isNumber || ch == "-")
                }
            if isLowercaseFirstSegment {
                return true
            }
            let allValidIdentifierSegments = parts.allSatisfy { segment in
                segment.allSatisfy { ch in
                    ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")
                }
            }
            return allValidIdentifierSegments && commonReverseDNSTLDs.contains(first.lowercased())
        }
        return first.allSatisfy { $0.isASCII && $0.isLowercase }
            && commonReverseDNSTLDs.contains(first)
            && parts[1].lowercased() != "app"
    }

    private static func lastReverseDNSComponent(from identifier: String) -> String {
        let parts = identifier.split(separator: ".").filter { !$0.isEmpty }
        if let last = parts.last, !last.isEmpty {
            return String(last)
        }
        return "App"
    }
}
