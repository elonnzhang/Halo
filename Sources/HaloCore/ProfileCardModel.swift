import Foundation

/// Visual surface theme for a rendered shareable profile card.
public enum ProfileCardTheme: String, CaseIterable, Sendable, Hashable {
    case dark
    case light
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
            guard !trimmed.isEmpty, seenBundleIDs.insert(trimmed).inserted else { return nil }
            return trimmed
        }

        let candidates: [IdentityColor?] = normalizedBundleIDs.map { bundleID in
            guard let bundleID else { return nil }
            if let override = profile.identityOverrides[bundleID] {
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

        let pinnedSet: Set<String> = Set(profile.pinnedBundleIDs.compactMap { raw in
            guard let raw else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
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
                isPinned: slot.isPinned && pinnedSet.contains(bundleID),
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
        return first.allSatisfy { $0.isASCII && $0.isLowercase } && commonReverseDNSTLDs.contains(first)
    }

    private static func lastReverseDNSComponent(from identifier: String) -> String {
        let parts = identifier.split(separator: ".").filter { !$0.isEmpty }
        if let last = parts.last, !last.isEmpty {
            return String(last)
        }
        return "App"
    }
}
