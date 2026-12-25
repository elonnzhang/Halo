import Foundation

/// Coarse "last used" age so a snapshot never carries exact activation timestamps.
public enum SnapshotRecencyBucket: String, Codable, Sendable, CaseIterable {
    case underOneHour = "<1h"
    case underOneDay = "<24h"
    case underOneWeek = "<7d"
    case weekOrOlder = ">=7d"

    /// Future timestamps (clock skew) count as `<1h`.
    public static func bucket(lastUsed: Date, now: Date) -> SnapshotRecencyBucket {
        let age = now.timeIntervalSince(lastUsed)
        if age < 3_600 { return .underOneHour }
        if age < 86_400 { return .underOneDay }
        if age < UsageStore.windowSeconds { return .underOneWeek }
        return .weekOrOlder
    }
}

/// One profile as seen by a debug snapshot. Custom actions are reported as a
/// count only; payloads (paths, URLs, scripts) never enter the snapshot.
public struct SnapshotProfile: Codable, Equatable, Sendable {
    public let label: String
    public let slotCount: Int
    public let slotSource: ProfileSlotSource
    public let frequencyProfile: FrequencyProfile
    public let displayTrigger: ProfileDisplayTrigger
    /// App token (anonymized) or bundle ID per wheel slot; `nil` for empty slots.
    public let pinnedSlots: [String?]
    public let overflowPinCount: Int
    public let triggerAppCount: Int
    /// Custom Action Arc chips bound to apps this profile pins (wheel + overflow).
    public let customActionCount: Int
    /// Whether spatial memory mode is enabled on this profile.
    public let spatialMemoryMode: Bool

    private enum CodingKeys: String, CodingKey {
        case label
        case slotCount
        case slotSource
        case frequencyProfile
        case displayTrigger
        case pinnedSlots
        case overflowPinCount
        case triggerAppCount
        case customActionCount
        case spatialMemoryMode
    }

    public init(
        label: String,
        slotCount: Int,
        slotSource: ProfileSlotSource,
        frequencyProfile: FrequencyProfile,
        displayTrigger: ProfileDisplayTrigger,
        pinnedSlots: [String?],
        overflowPinCount: Int,
        triggerAppCount: Int,
        customActionCount: Int,
        spatialMemoryMode: Bool = false
    ) {
        self.label = label
        self.slotCount = slotCount
        self.slotSource = slotSource
        self.frequencyProfile = frequencyProfile
        self.displayTrigger = displayTrigger
        self.pinnedSlots = pinnedSlots
        self.overflowPinCount = overflowPinCount
        self.triggerAppCount = triggerAppCount
        self.customActionCount = customActionCount
        self.spatialMemoryMode = spatialMemoryMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.label = try c.decode(String.self, forKey: .label)
        self.slotCount = try c.decode(Int.self, forKey: .slotCount)
        self.slotSource = try c.decode(ProfileSlotSource.self, forKey: .slotSource)
        self.frequencyProfile = try c.decode(FrequencyProfile.self, forKey: .frequencyProfile)
        self.displayTrigger = try c.decode(ProfileDisplayTrigger.self, forKey: .displayTrigger)
        self.pinnedSlots = try c.decode([String?].self, forKey: .pinnedSlots)
        self.overflowPinCount = try c.decode(Int.self, forKey: .overflowPinCount)
        self.triggerAppCount = try c.decode(Int.self, forKey: .triggerAppCount)
        self.customActionCount = try c.decode(Int.self, forKey: .customActionCount)
        self.spatialMemoryMode = try c.decodeIfPresent(Bool.self, forKey: .spatialMemoryMode) ?? false
    }
}

/// One app's 7-day usage, keyed by the same token used in `SnapshotProfile.pinnedSlots`.
public struct SnapshotUsageEntry: Codable, Equatable, Sendable {
    public let appToken: String
    public let activations7d: Int
    public let lastUsedBucket: SnapshotRecencyBucket

    public init(appToken: String, activations7d: Int, lastUsedBucket: SnapshotRecencyBucket) {
        self.appToken = appToken
        self.activations7d = activations7d
        self.lastUsedBucket = lastUsedBucket
    }
}

/// Non-sensitive global settings that affect summon, layout, and switching.
public struct SnapshotSettings: Codable, Equatable, Sendable {
    /// Mirrors `AppPreferences.backdropOpacityDefault` for nonisolated decoding/defaults.
    public static let defaultBackdropOpacity: Double = 0.78

    public let summonPosition: SummonPosition
    public let doubleTapTrigger: DoubleTapTrigger
    public let panelScale: Double
    public let iconSize: Double
    public let hudDiameter: Double
    public let showAllProfile: Bool
    public let autoSwitchEnabled: Bool
    public let hapticFeedbackEnabled: Bool
    public let directionalBeamEnabled: Bool
    public let presenterModeEnabled: Bool
    public let appearanceMode: AppearanceMode
    public let backdropOpacity: Double
    public let alwaysShowSlotLabels: Bool
    public let largeSlotNumbers: Bool
    public let highContrastWheel: Bool
    public let scrollToSwitch: Bool
    public let numberKeyCommit: Bool
    public let whitelistCount: Int

    private enum CodingKeys: String, CodingKey {
        case summonPosition
        case doubleTapTrigger
        case panelScale
        case iconSize
        case hudDiameter
        case showAllProfile
        case autoSwitchEnabled
        case hapticFeedbackEnabled
        case directionalBeamEnabled
        case presenterModeEnabled
        case appearanceMode
        case backdropOpacity
        case alwaysShowSlotLabels
        case largeSlotNumbers
        case highContrastWheel
        case scrollToSwitch
        case numberKeyCommit
        case whitelistCount
    }

    public init(
        summonPosition: SummonPosition,
        doubleTapTrigger: DoubleTapTrigger,
        panelScale: Double,
        iconSize: Double,
        hudDiameter: Double,
        showAllProfile: Bool,
        autoSwitchEnabled: Bool,
        hapticFeedbackEnabled: Bool,
        directionalBeamEnabled: Bool,
        presenterModeEnabled: Bool = false,
        appearanceMode: AppearanceMode = .system,
        backdropOpacity: Double = SnapshotSettings.defaultBackdropOpacity,
        alwaysShowSlotLabels: Bool = false,
        largeSlotNumbers: Bool = false,
        highContrastWheel: Bool = false,
        scrollToSwitch: Bool = true,
        numberKeyCommit: Bool = true,
        whitelistCount: Int = 0
    ) {
        self.summonPosition = summonPosition
        self.doubleTapTrigger = doubleTapTrigger
        self.panelScale = panelScale
        self.iconSize = iconSize
        self.hudDiameter = hudDiameter
        self.showAllProfile = showAllProfile
        self.autoSwitchEnabled = autoSwitchEnabled
        self.hapticFeedbackEnabled = hapticFeedbackEnabled
        self.directionalBeamEnabled = directionalBeamEnabled
        self.presenterModeEnabled = presenterModeEnabled
        self.appearanceMode = appearanceMode
        self.backdropOpacity = backdropOpacity
        self.alwaysShowSlotLabels = alwaysShowSlotLabels
        self.largeSlotNumbers = largeSlotNumbers
        self.highContrastWheel = highContrastWheel
        self.scrollToSwitch = scrollToSwitch
        self.numberKeyCommit = numberKeyCommit
        self.whitelistCount = whitelistCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.summonPosition = try c.decode(SummonPosition.self, forKey: .summonPosition)
        self.doubleTapTrigger = try c.decode(DoubleTapTrigger.self, forKey: .doubleTapTrigger)
        self.panelScale = try c.decode(Double.self, forKey: .panelScale)
        self.iconSize = try c.decode(Double.self, forKey: .iconSize)
        self.hudDiameter = try c.decode(Double.self, forKey: .hudDiameter)
        self.showAllProfile = try c.decode(Bool.self, forKey: .showAllProfile)
        self.autoSwitchEnabled = try c.decode(Bool.self, forKey: .autoSwitchEnabled)
        self.hapticFeedbackEnabled = try c.decode(Bool.self, forKey: .hapticFeedbackEnabled)
        self.directionalBeamEnabled = try c.decode(Bool.self, forKey: .directionalBeamEnabled)
        self.presenterModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .presenterModeEnabled) ?? false
        self.appearanceMode = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? .system
        self.backdropOpacity = try c.decodeIfPresent(Double.self, forKey: .backdropOpacity) ?? Self.defaultBackdropOpacity
        self.alwaysShowSlotLabels = try c.decodeIfPresent(Bool.self, forKey: .alwaysShowSlotLabels) ?? false
        self.largeSlotNumbers = try c.decodeIfPresent(Bool.self, forKey: .largeSlotNumbers) ?? false
        self.highContrastWheel = try c.decodeIfPresent(Bool.self, forKey: .highContrastWheel) ?? false
        self.scrollToSwitch = try c.decodeIfPresent(Bool.self, forKey: .scrollToSwitch) ?? true
        self.numberKeyCommit = try c.decodeIfPresent(Bool.self, forKey: .numberKeyCommit) ?? true
        self.whitelistCount = try c.decodeIfPresent(Int.self, forKey: .whitelistCount) ?? 0
    }

    @MainActor
    public init(preferences prefs: AppPreferences) {
        self.init(
            summonPosition: prefs.summonPosition,
            doubleTapTrigger: prefs.doubleTapTrigger,
            panelScale: Double(prefs.panelScale),
            iconSize: Double(prefs.iconSize),
            hudDiameter: Double(prefs.haloDiameter),
            showAllProfile: prefs.showAllProfile,
            autoSwitchEnabled: prefs.autoSwitchProfileEnabled,
            hapticFeedbackEnabled: prefs.hapticFeedbackEnabled,
            directionalBeamEnabled: prefs.directionalBeamEnabled,
            presenterModeEnabled: prefs.presenterModeEnabled,
            appearanceMode: prefs.appearanceMode,
            backdropOpacity: prefs.backdropOpacity,
            alwaysShowSlotLabels: prefs.alwaysShowSlotLabels,
            largeSlotNumbers: prefs.largeSlotNumbers,
            highContrastWheel: prefs.highContrastWheel,
            scrollToSwitch: prefs.scrollToSwitch,
            numberKeyCommit: prefs.numberKeyCommit,
            whitelistCount: prefs.whitelistedBundleIDs.count
        )
    }
}

/// Local, reproducible description of a Halo session for bug reports.
///
/// With `anonymize: true` (the default) every bundle ID becomes `app-01`,
/// `app-02`, … in first-seen order (profiles in order, wheel pins before
/// overflow, then usage), so one app keeps one token across profiles and
/// usage. Profile names become `Profile 1`, `Profile 2`, …. Action payloads,
/// app names, and exact timestamps are never included in either mode.
public struct DebugSessionSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let usageEntryLimit = 30
    public static let defaultFileName = "halo-debug-snapshot.json"

    public let schemaVersion: Int
    public let haloVersion: String
    public let macOSVersion: String
    public let generatedAt: Date
    public let anonymized: Bool
    public let activeProfileIndex: Int
    public let profiles: [SnapshotProfile]
    public let usageSummary: [SnapshotUsageEntry]
    public let settings: SnapshotSettings

    public init(
        schemaVersion: Int = DebugSessionSnapshot.currentSchemaVersion,
        haloVersion: String,
        macOSVersion: String,
        generatedAt: Date,
        anonymized: Bool,
        activeProfileIndex: Int,
        profiles: [SnapshotProfile],
        usageSummary: [SnapshotUsageEntry],
        settings: SnapshotSettings
    ) {
        self.schemaVersion = schemaVersion
        self.haloVersion = haloVersion
        self.macOSVersion = macOSVersion
        self.generatedAt = generatedAt
        self.anonymized = anonymized
        self.activeProfileIndex = activeProfileIndex
        self.profiles = profiles
        self.usageSummary = usageSummary
        self.settings = settings
    }

    /// Builds a snapshot from plain values. `generatedAt` is truncated to whole
    /// seconds so the ISO 8601 JSON round-trips exactly.
    public static func make(
        profiles sourceProfiles: [BindingProfile],
        activeProfileID: UUID,
        actions: [String: [HaloAction]],
        usageRecords: [UsageRecord],
        settings: SnapshotSettings,
        anonymize: Bool = true,
        now: Date = Date(),
        haloVersion: String = Halo.version,
        macOSVersion: String = DebugSessionSnapshot.currentMacOSVersion()
    ) -> DebugSessionSnapshot {
        var tokenizer = AppTokenizer(anonymize: anonymize)

        let profiles = sourceProfiles.enumerated().map { index, profile -> SnapshotProfile in
            let pinnedSlots = profile.pinnedBundleIDs.map { $0.map { tokenizer.token(for: $0) } }
            for bundleID in profile.overflowPinnedBundleIDs {
                _ = tokenizer.token(for: bundleID)
            }
            let referencedApps = Set(profile.pinnedBundleIDs.compactMap { $0 })
                .union(profile.overflowPinnedBundleIDs)
            let customActionCount = referencedApps.reduce(0) { $0 + (actions[$1]?.count ?? 0) }
            return SnapshotProfile(
                label: anonymize ? "Profile \(index + 1)" : profile.name,
                slotCount: profile.slotCount,
                slotSource: profile.slotSource,
                frequencyProfile: profile.frequencyProfile,
                displayTrigger: profile.displayTrigger,
                pinnedSlots: pinnedSlots,
                overflowPinCount: profile.overflowPinnedBundleIDs.count,
                triggerAppCount: profile.triggerBundleIDs.count,
                customActionCount: customActionCount,
                spatialMemoryMode: profile.spatialMemoryMode
            )
        }

        let usageSummary = topUsage(usageRecords).map { usage in
            SnapshotUsageEntry(
                appToken: tokenizer.token(for: usage.bundleID),
                activations7d: usage.activations,
                lastUsedBucket: .bucket(lastUsed: usage.lastUsed, now: now)
            )
        }

        return DebugSessionSnapshot(
            haloVersion: haloVersion,
            macOSVersion: macOSVersion,
            generatedAt: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)),
            anonymized: anonymize,
            activeProfileIndex: sourceProfiles.firstIndex { $0.id == activeProfileID } ?? 0,
            profiles: profiles,
            usageSummary: usageSummary,
            settings: settings
        )
    }

    /// Convenience wrapper that reads profiles, actions, and settings from `AppPreferences`.
    @MainActor
    public static func make(
        preferences prefs: AppPreferences,
        usageRecords: [UsageRecord],
        anonymize: Bool = true,
        now: Date = Date()
    ) -> DebugSessionSnapshot {
        make(
            profiles: prefs.profiles,
            activeProfileID: prefs.activeProfileID,
            actions: prefs.allActionBindings,
            usageRecords: usageRecords,
            settings: SnapshotSettings(preferences: prefs),
            anonymize: anonymize,
            now: now
        )
    }

    public func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decode(from data: Data) throws -> DebugSessionSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DebugSessionSnapshot.self, from: data)
    }

    public static func currentMacOSVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    private struct AggregatedUsage {
        let bundleID: String
        var activations: Int
        var lastUsed: Date
    }

    /// Merges records sharing a bundle ID, then keeps the busiest
    /// `usageEntryLimit` apps (ties: most recent first, then bundle ID).
    private static func topUsage(_ records: [UsageRecord]) -> [AggregatedUsage] {
        var byBundleID: [String: AggregatedUsage] = [:]
        for record in records {
            let bundleID = record.app.bundleID
            if var existing = byBundleID[bundleID] {
                existing.activations += record.activations
                existing.lastUsed = max(existing.lastUsed, record.lastUsed)
                byBundleID[bundleID] = existing
            } else {
                byBundleID[bundleID] = AggregatedUsage(
                    bundleID: bundleID,
                    activations: record.activations,
                    lastUsed: record.lastUsed
                )
            }
        }
        let sorted = byBundleID.values.sorted { lhs, rhs in
            if lhs.activations != rhs.activations { return lhs.activations > rhs.activations }
            if lhs.lastUsed != rhs.lastUsed { return lhs.lastUsed > rhs.lastUsed }
            return lhs.bundleID < rhs.bundleID
        }
        return Array(sorted.prefix(usageEntryLimit))
    }

    private struct AppTokenizer {
        let anonymize: Bool
        private var tokens: [String: String] = [:]

        init(anonymize: Bool) {
            self.anonymize = anonymize
        }

        mutating func token(for bundleID: String) -> String {
            guard anonymize else { return bundleID }
            if let existing = tokens[bundleID] { return existing }
            let next = tokens.count + 1
            let token = next < 10 ? "app-0\(next)" : "app-\(next)"
            tokens[bundleID] = token
            return token
        }
    }
}
