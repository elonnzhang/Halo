import Darwin
import Foundation

/// Typed errors returned when reading a bounded `.haloprofile` / `.json` file from disk.
public enum ProfileTransferImportFileError: Error, Equatable, Sendable {
    case fileTooLarge(maxBytes: Int)
    case nonRegularFile
    case readFailed(Int32)
}

/// Typed errors returned when encoding or decoding a `.haloprofile` document.
public enum ProfileTransferError: Error, LocalizedError, Equatable, Sendable {
    case invalidJSON(String)
    case unsupportedSchemaVersion(Int)
    case emptyProfiles

    public var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail):
            return "Invalid profile file: \(detail)"
        case .unsupportedSchemaVersion(let version):
            return "Unsupported profile schema version \(version). Update Halo to import this file."
        case .emptyProfiles:
            return "The profile file does not contain any profiles."
        }
    }
}

/// Privacy-safe wire representation of a single `BindingProfile`.
/// Contains only profile configuration (slot layout, pins, tint, ranking,
/// identity color overrides, sanitized custom actions) — never usage
/// history, machine identifiers, AppleScript sources, or paths that name
/// a local user.
public struct ExportedProfile: Codable, Equatable, Sendable {
    public static let minSlotCount = 4
    public static let maxSlotCount = 12

    public let name: String
    public let slotCount: Int
    public let ambientTint: IdentityColor?
    public let frequencyProfile: FrequencyProfile
    public let pinnedBundleIDs: [String?]
    public let overflowPins: [String]
    public let identityOverrides: [String: IdentityColor]
    /// Optional auto-switch trigger bundle IDs (added in v1 schema as a
    /// backwards-compatible optional field). Older `.haloprofile` files
    /// decode this as `nil`.
    public let triggerBundleIDs: [String]?
    /// Optional slot fill source (added in v1 schema as a backwards-compatible
    /// optional field). Older `.haloprofile` files decode this as `nil`
    /// (interpreted as `.usageAndPins`).
    public let slotSource: ProfileSlotSource?
    /// Optional display topology trigger (added in v1 schema as a
    /// backwards-compatible optional field). Older `.haloprofile` files
    /// decode this as `nil` (interpreted as `.any`).
    public let displayTrigger: ProfileDisplayTrigger?
    /// Optional per-app custom Action Arc chips (`bundleID` → actions),
    /// added as a backwards-compatible optional field. Older `.haloprofile`
    /// files decode this as `nil`. Always passes through
    /// `ProfileTransfer.importSafeActions`, so `.appleScript` never
    /// survives decoding and each app keeps at most
    /// `HaloAction.maxCustomChipsPerApp` entries.
    public let customActions: [String: [HaloAction]]?
    /// Optional Spatial Memory Mode flag (backwards-compatible optional
    /// field). Only written when `true`; older `.haloprofile` files decode
    /// this as `nil` (interpreted as `false`).
    public let spatialMemoryMode: Bool?

    public init(
        name: String,
        slotCount: Int,
        ambientTint: IdentityColor? = nil,
        frequencyProfile: FrequencyProfile = .balanced,
        pinnedBundleIDs: [String?],
        overflowPins: [String] = [],
        identityOverrides: [String: IdentityColor] = [:],
        triggerBundleIDs: [String]? = nil,
        slotSource: ProfileSlotSource? = nil,
        displayTrigger: ProfileDisplayTrigger? = nil,
        customActions: [String: [HaloAction]]? = nil,
        spatialMemoryMode: Bool? = nil
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmedName.isEmpty ? "Imported Profile" : trimmedName

        let clampedSlotCount = max(Self.minSlotCount, min(Self.maxSlotCount, slotCount))
        self.slotCount = clampedSlotCount
        self.ambientTint = ambientTint?.sanitized()
        self.frequencyProfile = frequencyProfile

        // Sanitize empty/whitespace bundle IDs and align the pin array length
        // to the clamped slot count. Excess non-nil pins spill into overflow
        // so clamping never silently discards user bindings.
        let sanitizedPins: [String?] = pinnedBundleIDs.map { raw in
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty
            else { return nil }
            return trimmed
        }

        var alignedPins: [String?]
        var spilledPins: [String] = []
        if sanitizedPins.count > clampedSlotCount {
            alignedPins = Array(sanitizedPins.prefix(clampedSlotCount))
            spilledPins = sanitizedPins[clampedSlotCount...].compactMap { $0 }
        } else if sanitizedPins.count < clampedSlotCount {
            alignedPins = sanitizedPins + Array(repeating: nil, count: clampedSlotCount - sanitizedPins.count)
        } else {
            alignedPins = sanitizedPins
        }

        var seenVisiblePinKeys: Set<String> = []
        self.pinnedBundleIDs = alignedPins.map { bundleID in
            guard let bundleID, seenVisiblePinKeys.insert(bundleID.lowercased()).inserted else { return nil }
            return bundleID
        }

        var seenOverflowKeys: Set<String> = seenVisiblePinKeys
        let combinedOverflow = overflowPins + spilledPins
        self.overflowPins = combinedOverflow.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenOverflowKeys.insert(trimmed.lowercased()).inserted else { return nil }
            return trimmed
        }

        var cleanedOverrides: [String: IdentityColor] = [:]
        var seenOverrideKeys: Set<String> = []
        for bundleID in ProfileTransfer.canonicalFirstKeys(in: identityOverrides) {
            guard let color = identityOverrides[bundleID] else { continue }
            let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenOverrideKeys.insert(trimmed.lowercased()).inserted else { continue }
            cleanedOverrides[trimmed] = color.sanitized()
        }
        self.identityOverrides = cleanedOverrides

        if let triggerBundleIDs {
            var seenTriggerKeys: Set<String> = []
            let cleanedTriggers = triggerBundleIDs.compactMap { raw -> String? in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, seenTriggerKeys.insert(trimmed.lowercased()).inserted else { return nil }
                return trimmed
            }
            self.triggerBundleIDs = cleanedTriggers.isEmpty ? nil : cleanedTriggers
        } else {
            self.triggerBundleIDs = nil
        }
        self.slotSource = slotSource
        self.displayTrigger = displayTrigger
        self.customActions = customActions.flatMap(ProfileTransfer.importSafeActions)
        let resolvedSlotSource = slotSource ?? .usageAndPins
        self.spatialMemoryMode = (resolvedSlotSource == .usageAndPins && spatialMemoryMode == true) ? true : nil
    }

    /// Export `profile`, attaching the sanitized custom actions of the apps
    /// it pins (slots + overflow). See
    /// `ProfileTransfer.sanitizedActionsForExport` for the privacy rules.
    public init(
        from profile: BindingProfile,
        actions: [String: [HaloAction]] = [:],
        homeDirectoryPath: String = NSHomeDirectory()
    ) {
        let relevant = Set(
            (profile.pinnedBundleIDs.compactMap { $0 } + profile.overflowPinnedBundleIDs).compactMap { raw -> String? in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed.lowercased()
            }
        )
        self.init(
            name: profile.name,
            slotCount: profile.slotCount,
            ambientTint: profile.tint,
            frequencyProfile: profile.frequencyProfile,
            pinnedBundleIDs: profile.pinnedBundleIDs,
            overflowPins: profile.overflowPinnedBundleIDs,
            identityOverrides: profile.identityOverrides,
            triggerBundleIDs: profile.triggerBundleIDs.isEmpty ? nil : profile.triggerBundleIDs,
            slotSource: profile.slotSource == .usageAndPins ? nil : profile.slotSource,
            displayTrigger: profile.displayTrigger == .any ? nil : profile.displayTrigger,
            customActions: ProfileTransfer.sanitizedActionsForExport(
                actions,
                relevantBundleIDs: relevant,
                homeDirectoryPath: homeDirectoryPath
            ),
            spatialMemoryMode: profile.isSpatialMemoryActive ? true : nil
        )
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case slotCount
        case ambientTint
        case frequencyProfile
        case pinnedBundleIDs
        case overflowPins
        case identityOverrides
        case triggerBundleIDs
        case slotSource
        case displayTrigger
        case customActions
        case spatialMemoryMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = try c.decode(String.self, forKey: .name)
        let slotCount = try c.decode(Int.self, forKey: .slotCount)
        let ambientTint = try c.decodeIfPresent(IdentityColor.self, forKey: .ambientTint)
        let frequencyProfile = try c.decodeIfPresent(FrequencyProfile.self, forKey: .frequencyProfile) ?? .balanced
        let pinnedBundleIDs = try c.decode([String?].self, forKey: .pinnedBundleIDs)
        let overflowPins = try c.decodeIfPresent([String].self, forKey: .overflowPins) ?? []
        let identityOverrides = try c.decodeIfPresent([String: IdentityColor].self, forKey: .identityOverrides) ?? [:]
        let triggerBundleIDs = try c.decodeIfPresent([String].self, forKey: .triggerBundleIDs)
        let slotSource = try c.decodeIfPresent(ProfileSlotSource.self, forKey: .slotSource)
        let displayTrigger = try c.decodeIfPresent(ProfileDisplayTrigger.self, forKey: .displayTrigger)
        let customActions = try c.decodeIfPresent([String: [HaloAction]].self, forKey: .customActions)
        let spatialMemoryMode = try c.decodeIfPresent(Bool.self, forKey: .spatialMemoryMode)

        self.init(
            name: name,
            slotCount: slotCount,
            ambientTint: ambientTint,
            frequencyProfile: frequencyProfile,
            pinnedBundleIDs: pinnedBundleIDs,
            overflowPins: overflowPins,
            identityOverrides: identityOverrides,
            triggerBundleIDs: triggerBundleIDs,
            slotSource: slotSource,
            displayTrigger: displayTrigger,
            customActions: customActions,
            spatialMemoryMode: spatialMemoryMode
        )
    }

    /// Materialize a fresh `BindingProfile` with a brand-new UUID.
    /// Pass `skipMissingApps` to drop uninstalled bundle IDs on import;
    /// omit (`nil`) to preserve all pins and trigger rules intact.
    public func makeBindingProfile(
        name resolvedName: String,
        skipMissingApps isAppInstalled: ((String) -> Bool)? = nil
    ) -> BindingProfile {
        let finalPins: [String?]
        let finalOverflow: [String]
        let rawTriggers = triggerBundleIDs ?? []
        let finalTriggers: [String]
        let finalOverrides: [String: IdentityColor]

        if let isAppInstalled {
            finalPins = pinnedBundleIDs.map { id in
                guard let id, isAppInstalled(id) else { return nil }
                return id
            }
            finalOverflow = overflowPins.filter { isAppInstalled($0) }
            finalTriggers = rawTriggers.filter { isAppInstalled($0) }
            finalOverrides = identityOverrides.filter { isAppInstalled($0.key) }
        } else {
            finalPins = pinnedBundleIDs
            finalOverflow = overflowPins
            finalTriggers = rawTriggers
            finalOverrides = identityOverrides
        }

        let resolvedSlotSource = slotSource ?? .usageAndPins
        let resolvedSpatialMemoryMode = resolvedSlotSource == .usageAndPins && (spatialMemoryMode ?? false)
        return BindingProfile(
            id: UUID(),
            name: resolvedName,
            pinnedBundleIDs: finalPins,
            overflowPinnedBundleIDs: finalOverflow,
            identityOverrides: finalOverrides,
            slotCount: slotCount,
            tint: ambientTint,
            frequencyProfile: frequencyProfile,
            triggerBundleIDs: finalTriggers,
            slotSource: resolvedSlotSource,
            displayTrigger: displayTrigger ?? .any,
            spatialMemoryMode: resolvedSpatialMemoryMode
        )
    }
}

/// Versioned, privacy-safe `.haloprofile` transfer document containing one
/// or more exported profiles.
public struct ProfileTransferDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let exportedAt: Date?
    public let profiles: [ExportedProfile]

    public init(
        schemaVersion: Int = ProfileTransferDocument.currentSchemaVersion,
        exportedAt: Date? = Date(),
        profiles: [ExportedProfile]
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.profiles = profiles
    }

    /// Pass `actions` (usually `AppPreferences.allActionBindings`) to attach
    /// each profile's sanitized custom actions; the default exports none.
    public init(
        profiles: [BindingProfile],
        exportedAt: Date? = Date(),
        actions: [String: [HaloAction]] = [:],
        homeDirectoryPath: String = NSHomeDirectory()
    ) {
        self.init(
            schemaVersion: Self.currentSchemaVersion,
            exportedAt: exportedAt,
            profiles: profiles.map {
                ExportedProfile(from: $0, actions: actions, homeDirectoryPath: homeDirectoryPath)
            }
        )
    }
}

/// Partition of incoming privacy-safe custom actions into those that will be
/// added vs. those skipped to preserve existing local actions on this Mac.
public struct ActionImportBreakdown: Equatable, Sendable {
    public let willAddCount: Int
    public let skippedExistingCount: Int

    public init(willAddCount: Int = 0, skippedExistingCount: Int = 0) {
        self.willAddCount = willAddCount
        self.skippedExistingCount = skippedExistingCount
    }

    public var totalCount: Int {
        willAddCount + skippedExistingCount
    }

    public var isEmpty: Bool {
        totalCount == 0
    }
}

/// Partition of incoming app auto-switch trigger rules for a profile into
/// those that will be imported vs. those skipped because an existing local
/// profile or an earlier profile in the same document already claims them.
public struct TriggerImportBreakdown: Equatable, Sendable {
    public let willAddBundleIDs: [String]
    public let skippedConflictingBundleIDs: [String]

    public init(
        willAddBundleIDs: [String] = [],
        skippedConflictingBundleIDs: [String] = []
    ) {
        self.willAddBundleIDs = willAddBundleIDs
        self.skippedConflictingBundleIDs = skippedConflictingBundleIDs
    }

    public var willAddCount: Int {
        willAddBundleIDs.count
    }

    public var skippedConflictingCount: Int {
        skippedConflictingBundleIDs.count
    }

    public var totalCount: Int {
        willAddCount + skippedConflictingCount
    }

    public var hasConflicts: Bool {
        skippedConflictingCount > 0
    }

    public var isEmpty: Bool {
        totalCount == 0
    }
}

/// Pre-import inspection summary showing each profile's resolved name,
/// slot count, mode/trigger metadata, custom action merge breakdown, and
/// which referenced bundle IDs are installed vs missing on this Mac.
public struct ProfileImportPreview: Equatable, Sendable {
    public struct ProfileEntry: Identifiable, Equatable, Sendable {
        public let id: Int
        public let originalName: String
        public let resolvedName: String
        public let slotCount: Int
        public let ambientTint: IdentityColor?
        public let frequencyProfile: FrequencyProfile
        public let slotSource: ProfileSlotSource
        public let spatialMemoryMode: Bool
        public let displayTrigger: ProfileDisplayTrigger
        /// `true` when `displayTrigger` is non-`.any` and will be reset to
        /// `.any` on import because an existing local profile or an earlier
        /// profile in the same document already claims it.
        public let willDropConflictingDisplayTrigger: Bool
        /// Partition of this profile's app auto-switch triggers into rules that
        /// will be imported vs. rules skipped due to conflicts when preserving
        /// missing apps.
        public let triggerBreakdown: TriggerImportBreakdown
        /// Same partition when uninstalled apps are skipped during import.
        public let triggerBreakdownSkippingMissing: TriggerImportBreakdown
        public let installedBundleIDs: [String]
        public let missingBundleIDs: [String]
        /// Safe custom actions bundled with this profile (AppleScript is
        /// already stripped at decode time).
        public let customActionCount: Int
        /// Partition of this profile's bundled custom actions into actions
        /// that will be added vs. skipped because those apps already have
        /// local custom actions on this Mac.
        public let actionBreakdown: ActionImportBreakdown
        /// Same partition when uninstalled apps are skipped during import.
        public let actionBreakdownSkippingMissing: ActionImportBreakdown

        public init(
            id: Int,
            originalName: String,
            resolvedName: String,
            slotCount: Int,
            ambientTint: IdentityColor?,
            frequencyProfile: FrequencyProfile,
            slotSource: ProfileSlotSource = .usageAndPins,
            spatialMemoryMode: Bool = false,
            displayTrigger: ProfileDisplayTrigger = .any,
            willDropConflictingDisplayTrigger: Bool = false,
            triggerBreakdown: TriggerImportBreakdown = TriggerImportBreakdown(),
            triggerBreakdownSkippingMissing: TriggerImportBreakdown = TriggerImportBreakdown(),
            installedBundleIDs: [String],
            missingBundleIDs: [String],
            customActionCount: Int,
            actionBreakdown: ActionImportBreakdown? = nil,
            actionBreakdownSkippingMissing: ActionImportBreakdown? = nil
        ) {
            self.id = id
            self.originalName = originalName
            self.resolvedName = resolvedName
            self.slotCount = slotCount
            self.ambientTint = ambientTint?.sanitized()
            self.frequencyProfile = frequencyProfile
            self.slotSource = slotSource
            self.spatialMemoryMode = spatialMemoryMode
            self.displayTrigger = displayTrigger
            self.willDropConflictingDisplayTrigger = willDropConflictingDisplayTrigger
            self.triggerBreakdown = triggerBreakdown
            self.triggerBreakdownSkippingMissing = triggerBreakdownSkippingMissing
            self.installedBundleIDs = installedBundleIDs
            self.missingBundleIDs = missingBundleIDs
            self.customActionCount = customActionCount
            let defaultBreakdown = actionBreakdown ?? ActionImportBreakdown(
                willAddCount: customActionCount,
                skippedExistingCount: 0
            )
            self.actionBreakdown = defaultBreakdown
            self.actionBreakdownSkippingMissing = actionBreakdownSkippingMissing ?? defaultBreakdown
        }

        public var totalAppCount: Int {
            installedBundleIDs.count + missingBundleIDs.count
        }

        public func actionBreakdown(skipMissingApps: Bool) -> ActionImportBreakdown {
            skipMissingApps ? actionBreakdownSkippingMissing : actionBreakdown
        }

        public func triggerBreakdown(skipMissingApps: Bool) -> TriggerImportBreakdown {
            skipMissingApps ? triggerBreakdownSkippingMissing : triggerBreakdown
        }
    }

    public let document: ProfileTransferDocument
    public let profiles: [ProfileEntry]
    /// Document-level breakdown of incoming custom actions (first profile
    /// wins per bundle ID, matching `ProfileTransfer.restorableActions`).
    public let actionBreakdown: ActionImportBreakdown
    /// Document-level breakdown when uninstalled apps are skipped during import.
    public let actionBreakdownSkippingMissing: ActionImportBreakdown

    public init(
        document: ProfileTransferDocument,
        existingProfileNames: [String] = [],
        existingActionBundleIDs: Set<String> = [],
        existingDisplayTriggers: Set<ProfileDisplayTrigger> = [],
        existingTriggerBundleIDs: Set<String> = [],
        isAppInstalled: (String) -> Bool
    ) {
        self.document = document
        var usedNames = existingProfileNames
        var claimedDisplayTriggers = existingDisplayTriggers.filter { $0 != .any }
        let normalizedExistingTriggerKeys = ProfileTransfer.normalizedBundleIDKeySet(existingTriggerBundleIDs)
        var claimedTriggerKeysAll = normalizedExistingTriggerKeys
        var claimedTriggerKeysSkippingMissing = normalizedExistingTriggerKeys
        var entries: [ProfileEntry] = []
        entries.reserveCapacity(document.profiles.count)

        for (index, profile) in document.profiles.enumerated() {
            let resolved = ProfileTransfer.uniqueProfileName(
                base: profile.name,
                existingNames: usedNames
            )
            usedNames.append(resolved)

            var installed: [String] = []
            var missing: [String] = []

            for bundleID in ProfileTransfer.referencedBundleIDs(in: profile) {
                if isAppInstalled(bundleID) {
                    installed.append(bundleID)
                } else {
                    missing.append(bundleID)
                }
            }

            let entryBreakdown = ProfileTransfer.computeProfileActionBreakdown(
                customActions: profile.customActions,
                existingActionBundleIDs: existingActionBundleIDs,
                includeBundleID: { _ in true }
            )
            let entryBreakdownSkippingMissing = ProfileTransfer.computeProfileActionBreakdown(
                customActions: profile.customActions,
                existingActionBundleIDs: existingActionBundleIDs,
                includeBundleID: isAppInstalled
            )

            let rawTriggers = profile.triggerBundleIDs ?? []
            var willAddTriggersAll: [String] = []
            var skippedConflictingTriggersAll: [String] = []
            var willAddTriggersInstalled: [String] = []
            var skippedConflictingTriggersInstalled: [String] = []
            var seenInProfileKeys: Set<String> = []
            for raw in rawTriggers {
                let bid = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = bid.lowercased()
                guard !bid.isEmpty, seenInProfileKeys.insert(key).inserted else { continue }
                if claimedTriggerKeysAll.insert(key).inserted {
                    willAddTriggersAll.append(bid)
                } else {
                    skippedConflictingTriggersAll.append(bid)
                }
                if isAppInstalled(bid) {
                    if claimedTriggerKeysSkippingMissing.insert(key).inserted {
                        willAddTriggersInstalled.append(bid)
                    } else {
                        skippedConflictingTriggersInstalled.append(bid)
                    }
                }
            }
            let entryTriggerBreakdown = TriggerImportBreakdown(
                willAddBundleIDs: willAddTriggersAll,
                skippedConflictingBundleIDs: skippedConflictingTriggersAll
            )
            let entryTriggerBreakdownSkippingMissing = TriggerImportBreakdown(
                willAddBundleIDs: willAddTriggersInstalled,
                skippedConflictingBundleIDs: skippedConflictingTriggersInstalled
            )

            let resolvedSlotSource = profile.slotSource ?? .usageAndPins
            let resolvedSpatialMemoryMode = resolvedSlotSource == .usageAndPins && (profile.spatialMemoryMode ?? false)
            let resolvedDisplayTrigger = profile.displayTrigger ?? .any
            let willDropConflictingDisplayTrigger: Bool
            if resolvedDisplayTrigger != .any {
                willDropConflictingDisplayTrigger = !claimedDisplayTriggers.insert(resolvedDisplayTrigger).inserted
            } else {
                willDropConflictingDisplayTrigger = false
            }

            entries.append(ProfileEntry(
                id: index,
                originalName: profile.name,
                resolvedName: resolved,
                slotCount: profile.slotCount,
                ambientTint: profile.ambientTint,
                frequencyProfile: profile.frequencyProfile,
                slotSource: resolvedSlotSource,
                spatialMemoryMode: resolvedSpatialMemoryMode,
                displayTrigger: resolvedDisplayTrigger,
                willDropConflictingDisplayTrigger: willDropConflictingDisplayTrigger,
                triggerBreakdown: entryTriggerBreakdown,
                triggerBreakdownSkippingMissing: entryTriggerBreakdownSkippingMissing,
                installedBundleIDs: installed,
                missingBundleIDs: missing,
                customActionCount: profile.customActions?.values.reduce(0) { $0 + $1.count } ?? 0,
                actionBreakdown: entryBreakdown,
                actionBreakdownSkippingMissing: entryBreakdownSkippingMissing
            ))
        }

        self.profiles = entries
        self.actionBreakdown = ProfileTransfer.computeDocumentActionBreakdown(
            profiles: document.profiles,
            existingActionBundleIDs: existingActionBundleIDs,
            includeBundleID: { _ in true }
        )
        self.actionBreakdownSkippingMissing = ProfileTransfer.computeDocumentActionBreakdown(
            profiles: document.profiles,
            existingActionBundleIDs: existingActionBundleIDs,
            includeBundleID: isAppInstalled
        )
    }

    public func actionBreakdown(skipMissingApps: Bool) -> ActionImportBreakdown {
        skipMissingApps ? actionBreakdownSkippingMissing : actionBreakdown
    }

    public var totalInstalledCount: Int {
        profiles.reduce(0) { $0 + $1.installedBundleIDs.count }
    }

    public var totalMissingCount: Int {
        profiles.reduce(0) { $0 + $1.missingBundleIDs.count }
    }

    public var hasMissingApps: Bool {
        totalMissingCount > 0
    }

    /// Total unique custom actions across all profiles in the document
    /// (deduplicated by bundle ID, matching `actionBreakdown` and import restoration).
    public var totalCustomActionCount: Int {
        actionBreakdown.totalCount
    }

    /// Unique missing bundle IDs across all profiles, in first-seen order.
    public var allMissingBundleIDs: [String] {
        var seenKeys: Set<String> = []
        var out: [String] = []
        for entry in profiles {
            for id in entry.missingBundleIDs where seenKeys.insert(id.lowercased()).inserted {
                out.append(id)
            }
        }
        return out
    }
}

/// Token-scoped state machine guarding `.haloprofile` modal file panels and
/// detached export/import workers.
///
/// Using an opaque per-transfer `UUID` token lets cancellation release the
/// gate immediately — even while a detached worker is still finishing a
/// blocking disk write or LaunchServices probe — without allowing a late
/// stale worker to clear a newer transfer's lock when it unwinds.
public struct ProfileTransferGate: Equatable, Sendable {
    public private(set) var isPresentingFilePanel: Bool = false
    public private(set) var activeExportToken: UUID? = nil
    public private(set) var activeImportToken: UUID? = nil

    public init(
        isPresentingFilePanel: Bool = false,
        activeExportToken: UUID? = nil,
        activeImportToken: UUID? = nil
    ) {
        self.isPresentingFilePanel = isPresentingFilePanel
        self.activeExportToken = activeExportToken
        self.activeImportToken = activeImportToken
    }

    public var isExporting: Bool { activeExportToken != nil }
    public var isImporting: Bool { activeImportToken != nil }
    public var isBusy: Bool { isPresentingFilePanel || isExporting || isImporting }

    @discardableResult
    public mutating func beginFilePanel() -> Bool {
        guard !isBusy else { return false }
        isPresentingFilePanel = true
        return true
    }

    public mutating func endFilePanel() {
        isPresentingFilePanel = false
    }

    @discardableResult
    public mutating func beginExport(token: UUID = UUID()) -> UUID? {
        guard !isPresentingFilePanel, !isExporting, !isImporting else { return nil }
        activeExportToken = token
        return token
    }

    @discardableResult
    public mutating func beginImport(token: UUID = UUID()) -> UUID? {
        guard !isPresentingFilePanel, !isExporting, !isImporting else { return nil }
        activeImportToken = token
        return token
    }

    /// Atomically transitions from an active modal file panel directly into a
    /// token-scoped export lock with zero unlocked gap.
    @discardableResult
    public mutating func transitionFilePanelToExport(token: UUID = UUID()) -> UUID? {
        guard isPresentingFilePanel, !isExporting, !isImporting else { return nil }
        isPresentingFilePanel = false
        activeExportToken = token
        return token
    }

    /// Atomically transitions from an active modal file panel directly into a
    /// token-scoped import lock with zero unlocked gap.
    @discardableResult
    public mutating func transitionFilePanelToImport(token: UUID = UUID()) -> UUID? {
        guard isPresentingFilePanel, !isExporting, !isImporting else { return nil }
        isPresentingFilePanel = false
        activeImportToken = token
        return token
    }

    public mutating func releaseExport(token: UUID) {
        if activeExportToken == token {
            activeExportToken = nil
        }
    }

    public mutating func releaseImport(token: UUID) {
        if activeImportToken == token {
            activeImportToken = nil
        }
    }
}

/// Pure, UI-free codec and helper namespace for `.haloprofile` export/import.
public enum ProfileTransfer {
    public static let fileExtension = "haloprofile"

    /// Case-insensitive, whitespace-trimmed lookup table of macOS application
    /// installation states built once in O(n) for O(1) queries during import
    /// preview and "Skip missing apps" import confirmation.
    public struct InstalledAppLookup: Equatable, Sendable {
        private let statusByLowercasedID: [String: Bool]

        /// Creates a lookup table from a raw `bundleID -> isInstalled` map.
        /// Trims surrounding whitespace/newlines, ignores blank keys, and
        /// resolves any conflicting case-variant keys deterministically
        /// (`true` wins when any variant is reported installed).
        public init(_ raw: [String: Bool] = [:]) {
            var normalized: [String: Bool] = [:]
            normalized.reserveCapacity(raw.count)
            for (rawBundleID, isInstalled) in raw {
                let key = ProfileTransfer.bundleIDKey(rawBundleID)
                guard !key.isEmpty else { continue }
                if isInstalled || normalized[key] == nil {
                    normalized[key] = isInstalled
                }
            }
            self.statusByLowercasedID = normalized
        }

        fileprivate init(normalizedStatusByKey: [String: Bool]) {
            self.statusByLowercasedID = normalizedStatusByKey
        }

        public var count: Int { statusByLowercasedID.count }
        public var isEmpty: Bool { statusByLowercasedID.isEmpty }

        /// Returns `true` when any trimmed case-variant of `bundleID` is
        /// recorded as installed; returns `false` for blank or unknown IDs.
        public func isInstalled(_ bundleID: String) -> Bool {
            let key = ProfileTransfer.bundleIDKey(bundleID)
            guard !key.isEmpty else { return false }
            return statusByLowercasedID[key] ?? false
        }
    }

    /// Probes installation status for `bundleIDs` once per distinct trimmed
    /// case-insensitive bundle ID (preserving first-seen trimmed casing for
    /// the probe argument) and returns a reusable `InstalledAppLookup`.
    public static func makeInstalledLookup<S: Sequence>(
        for bundleIDs: S,
        isAppInstalled: (String) throws -> Bool
    ) rethrows -> InstalledAppLookup where S.Element == String {
        var statusByKey: [String: Bool] = [:]
        statusByKey.reserveCapacity(bundleIDs.underestimatedCount)
        for rawBundleID in bundleIDs {
            let trimmed = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = trimmed.lowercased()
            guard !key.isEmpty, statusByKey[key] == nil else { continue }
            statusByKey[key] = try isAppInstalled(trimmed)
        }
        return InstalledAppLookup(normalizedStatusByKey: statusByKey)
    }

    /// Read up to `maxBytes` from a regular local file without blocking on FIFOs
    /// or loading arbitrarily large files into memory. Captures `errno` atomically
    /// at every POSIX boundary, retries `EINTR`, and checks `isCancelled` before
    /// opening, before statting, before retrying `EINTR`, and on every read chunk
    /// iteration.
    public static func readBoundedImportFile(
        at url: URL,
        maxBytes: Int,
        isCancelled: () -> Bool = { false }
    ) throws -> Data {
        if isCancelled() {
            throw CancellationError()
        }
        guard maxBytes >= 0, url.isFileURL else {
            throw ProfileTransferImportFileError.readFailed(EINVAL)
        }
        guard !url.hasDirectoryPath else {
            throw ProfileTransferImportFileError.nonRegularFile
        }
        let path = url.path(percentEncoded: false)
        guard !path.isEmpty, !path.utf8.contains(0) else {
            throw ProfileTransferImportFileError.readFailed(EINVAL)
        }

        let (fd, openErr) = try path.withCString { cPath in
            try DiagnosticLog.retryOnEINTR(isCancelled: isCancelled) {
                let descriptor = Darwin.open(cPath, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
                return (descriptor, descriptor < 0 ? errno : 0)
            }
        }
        guard fd >= 0 else {
            throw ProfileTransferImportFileError.readFailed(openErr)
        }
        defer { _ = Darwin.close(fd) }

        var st = Darwin.stat()
        let (statRC, statErr) = try DiagnosticLog.retryOnEINTR(isCancelled: isCancelled) {
            let rc = Darwin.fstat(fd, &st)
            return (rc, rc < 0 ? errno : 0)
        }
        if statRC != 0 {
            throw ProfileTransferImportFileError.readFailed(statErr)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw ProfileTransferImportFileError.nonRegularFile
        }
        guard st.st_size >= 0 else {
            throw ProfileTransferImportFileError.readFailed(EINVAL)
        }
        guard st.st_size <= Int64(maxBytes) else {
            throw ProfileTransferImportFileError.fileTooLarge(maxBytes: maxBytes)
        }

        var data = Data()
        data.reserveCapacity(min(Int(st.st_size), min(maxBytes, 512 * 1024)))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            if isCancelled() {
                throw CancellationError()
            }
            let remaining = maxBytes - data.count
            let want = remaining >= buffer.count ? buffer.count : (remaining + 1)
            let (count, readErr): (ssize_t, Int32) = buffer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return (-1, EFAULT) }
                let n = Darwin.read(fd, base, want)
                return (n, n < 0 ? errno : 0)
            }
            if count > 0 {
                if count > remaining {
                    throw ProfileTransferImportFileError.fileTooLarge(maxBytes: maxBytes)
                }
                data.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if readErr == EINTR {
                continue
            } else if readErr == EAGAIN || readErr == EWOULDBLOCK {
                throw ProfileTransferImportFileError.readFailed(readErr)
            } else {
                throw ProfileTransferImportFileError.readFailed(readErr)
            }
        }
        return data
    }

    private struct SchemaHeader: Decodable {
        let schemaVersion: Int
    }

    public static func encode(_ document: ProfileTransferDocument) throws -> Data {
        guard document.schemaVersion == ProfileTransferDocument.currentSchemaVersion else {
            throw ProfileTransferError.unsupportedSchemaVersion(document.schemaVersion)
        }
        guard !document.profiles.isEmpty else {
            throw ProfileTransferError.emptyProfiles
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            return try encoder.encode(document)
        } catch {
            throw ProfileTransferError.invalidJSON(error.localizedDescription)
        }
    }

    public static func encode(
        profiles: [BindingProfile],
        exportedAt: Date? = Date(),
        actions: [String: [HaloAction]] = [:],
        homeDirectoryPath: String = NSHomeDirectory()
    ) throws -> Data {
        try encode(ProfileTransferDocument(
            profiles: profiles,
            exportedAt: exportedAt,
            actions: actions,
            homeDirectoryPath: homeDirectoryPath
        ))
    }

    /// Encode one profile, attaching its apps' sanitized custom actions.
    public static func exportProfile(
        _ profile: BindingProfile,
        actions: [String: [HaloAction]] = [:],
        exportedAt: Date? = Date(),
        homeDirectoryPath: String = NSHomeDirectory()
    ) throws -> Data {
        try encode(profiles: [profile], exportedAt: exportedAt, actions: actions, homeDirectoryPath: homeDirectoryPath)
    }

    /// Encode every profile, each carrying its own apps' sanitized custom actions.
    public static func exportAllProfiles(
        _ profiles: [BindingProfile],
        actions: [String: [HaloAction]] = [:],
        exportedAt: Date? = Date(),
        homeDirectoryPath: String = NSHomeDirectory()
    ) throws -> Data {
        try encode(profiles: profiles, exportedAt: exportedAt, actions: actions, homeDirectoryPath: homeDirectoryPath)
    }

    // MARK: - Custom action privacy rules

    /// Privacy-safe subset of `actions` for a `.haloprofile`:
    /// - only apps in `relevantBundleIDs`, at most
    ///   `HaloAction.maxCustomChipsPerApp` actions each (the ones the arc shows);
    /// - `.appleScript` is always dropped so shared files never carry scripts;
    /// - `.openFolder` paths under `homeDirectoryPath` fold to `~`; paths
    ///   still naming a user folder (`/Users/<name>`) and empty payloads are dropped;
    /// - `.openURL` links that embed the home path, `/private/users`, `file://`,
    ///   any `/Users/` segment in an HTTP(S) query/fragment, or any `/Users/`
    ///   segment in a non-HTTP deep link (e.g. `vscode://file/Users/<name>/…`)
    ///   are dropped; regular `http://`/`https://` web paths containing `/users/`
    ///   (e.g. `https://github.com/users/octocat`) are preserved;
    /// - every remaining action must pass `ActionExecutor.validate(kind:payload:)`
    ///   (matching `importSafeActions` on import).
    /// Returns `nil` when nothing is left, keeping the JSON free of empty keys.
    public static func sanitizedActionsForExport(
        _ actions: [String: [HaloAction]],
        relevantBundleIDs: Set<String>,
        homeDirectoryPath: String = NSHomeDirectory()
    ) -> [String: [HaloAction]]? {
        var home = homeDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        while home.count > 1, home.hasSuffix("/") { home.removeLast() }
        if home == "/" { home = "" }

        let normalizedRelevantKeys: Set<String> = Set(relevantBundleIDs.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed.lowercased()
        })
        guard !normalizedRelevantKeys.isEmpty else { return nil }

        var out: [String: [HaloAction]] = [:]
        var seenKeys: Set<String> = []
        for rawBundleID in orderedActionKeys(in: actions) {
            guard let list = actions[rawBundleID] else { continue }
            let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = bundleID.lowercased()
            guard !bundleID.isEmpty, normalizedRelevantKeys.contains(key), !seenKeys.contains(key) else {
                continue
            }
            let safe = list
                .prefix(HaloAction.maxCustomChipsPerApp)
                .compactMap { sanitizedForExport($0, home: home) }
            if !safe.isEmpty {
                out[bundleID] = safe
                seenKeys.insert(key)
            }
        }
        return out.isEmpty ? nil : out
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// Normalizes an absolute local home directory path and produces both its
    /// canonical form and bidirectional `/private` alias (when valid). Shared
    /// by `.openFolder` home folding and `.openURL` export redaction so the two
    /// paths stay in lockstep. Rejects empty/relative paths, `"/"`, and
    /// `"/private"`.
    internal static func exportHomeCandidates(for homeDirectoryPath: String) -> [String] {
        let trimmed = homeDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return [] }

        var stack: [Substring] = []
        for segment in normalizePathSlashes(trimmed).split(separator: "/") {
            if segment.isEmpty || segment == "." {
                continue
            }
            if segment == ".." {
                if !stack.isEmpty {
                    stack.removeLast()
                }
            } else {
                stack.append(segment)
            }
        }
        guard !stack.isEmpty else { return [] }

        let homePrefix = "/" + stack.joined(separator: "/")
        if homePrefix.compare("/private", options: .caseInsensitive, locale: posixLocale) == .orderedSame {
            return []
        }

        var candidates = [homePrefix]
        let privatePrefix = "/private/"
        if let range = homePrefix.range(
            of: privatePrefix,
            options: [.anchored, .caseInsensitive],
            locale: posixLocale
        ) {
            let stripped = "/" + String(homePrefix[range.upperBound...])
            if stripped != "/",
               stripped.compare("/private", options: .caseInsensitive, locale: posixLocale) != .orderedSame {
                candidates.append(stripped)
            }
        } else {
            candidates.append("/private" + homePrefix)
        }
        return candidates
    }

    private static func sanitizedForExport(_ action: HaloAction, home: String) -> HaloAction? {
        let label = action.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = action.payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, !payload.isEmpty else { return nil }
        var copy = action
        copy.label = label
        switch action.kind {
        case .appleScript:
            return nil
        case .openFolder:
            guard let path = normalizedExportFolderPath(
                payload,
                homeDirectoryPath: home
            ) else {
                return nil
            }
            copy.payload = path
        case .openURL:
            // Inspect raw and iteratively percent-decoded forms (catches single- and
            // multi-encoded deep links like `obsidian://open?path=%252FUsers%252F<name>%252FNotes`
            // and `vscode://open?target=file%253A%252F%252F%252FUsers%252F<name>%252Frepo`).
            let homeCandidates = exportHomeCandidates(for: home)
            for candidate in percentDecodingCandidates(for: payload) {
                if candidate.range(of: "file://", options: .caseInsensitive, locale: posixLocale) != nil {
                    return nil
                }
                let normalized = normalizePathSlashes(candidate)
                if containsSensitiveUserPathInURL(normalized, homeCandidates: homeCandidates) {
                    return nil
                }
            }
            copy.payload = payload
        case .keyboardShortcut, .runShortcut:
            copy.payload = payload
        }
        guard ActionExecutor.validate(kind: copy.kind, payload: copy.payload).isValid else {
            return nil
        }
        return copy
    }

    /// Iteratively percent-decodes `raw` up to `maxRounds` times using a lenient
    /// byte-level decoder so bare `%` or malformed `%ZZ` sequences elsewhere in
    /// the string never abort decoding of valid `%HH` escapes. Always includes
    /// `raw` first and stops early once decoding produces no change.
    internal static func percentDecodingCandidates(for raw: String, maxRounds: Int = 4) -> [String] {
        var candidates: [String] = [raw]
        guard maxRounds > 0 else { return candidates }
        var current = raw
        for _ in 0..<maxRounds {
            let decoded = lenientPercentDecode(current)
            guard decoded != current else { break }
            candidates.append(decoded)
            current = decoded
        }
        return candidates
    }

    /// Pure-Foundation byte-level percent decoder: decodes every valid `%HH`
    /// escape into its byte value while preserving bare `%` and malformed `%ZZ`
    /// sequences verbatim. Multi-byte UTF-8 sequences (e.g. `%E5%BC%A0%E4%B8%89`)
    /// decode cleanly via `String(decoding:as:UTF8.self)`.
    internal static func lenientPercentDecode(_ input: String) -> String {
        guard input.utf8.contains(0x25) else { return input }
        let bytes = Array(input.utf8)
        var decoded: [UInt8] = []
        decoded.reserveCapacity(bytes.count)
        var i = 0
        let count = bytes.count
        while i < count {
            if bytes[i] == 0x25, i + 2 < count,
               let hi = hexNibble(bytes[i + 1]),
               let lo = hexNibble(bytes[i + 2]) {
                decoded.append((hi << 4) | lo)
                i += 3
            } else {
                decoded.append(bytes[i])
                i += 1
            }
        }
        return String(decoding: decoded, as: UTF8.self)
    }

    private static func hexNibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: byte - 0x30        // '0'...'9'
        case 0x41...0x46: byte - 0x41 + 10   // 'A'...'F'
        case 0x61...0x66: byte - 0x61 + 10   // 'a'...'f'
        default: nil
        }
    }

    /// Pure-Foundation lexical `.` / `..` normalization for `.openFolder` export
    /// privacy. Resolves traversal segments before folding the current user's
    /// home prefix (including bidirectional `/private` aliases and APFS
    /// case-insensitive variants under `en_US_POSIX`) to `~` and checking
    /// `hasRootUserHomePrefix`, so paths like `/Users/alice/../bob/Secrets` or
    /// `~/../bob/Secrets` cannot bypass home scrubbing and leak sibling account
    /// names into exported profiles.
    internal static func normalizedExportFolderPath(
        _ raw: String,
        homeDirectoryPath: String
    ) -> String? {
        guard !raw.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return nil
        }
        let path = normalizePathSlashes(raw)
        // Block ~otheruser/... (names a local account) while allowing "~" and "~/..."
        if path.hasPrefix("~") && path != "~" && !path.hasPrefix("~/") {
            return nil
        }

        var resolved: String
        if path == "~" || path.hasPrefix("~/") {
            let suffix = path.dropFirst(1)
            var stack: [Substring] = []
            for segment in suffix.split(separator: "/") {
                if segment.isEmpty || segment == "." {
                    continue
                }
                if segment == ".." {
                    guard !stack.isEmpty else { return nil }
                    stack.removeLast()
                } else {
                    stack.append(segment)
                }
            }
            resolved = stack.isEmpty ? "~" : "~/" + stack.joined(separator: "/")
        } else if path.hasPrefix("/") {
            var stack: [Substring] = []
            for segment in path.split(separator: "/") {
                if segment.isEmpty || segment == "." {
                    continue
                }
                if segment == ".." {
                    if !stack.isEmpty {
                        stack.removeLast()
                    }
                } else {
                    stack.append(segment)
                }
            }
            resolved = "/" + stack.joined(separator: "/")

            let homeCandidates = exportHomeCandidates(for: homeDirectoryPath)
            for candidate in homeCandidates {
                guard let matchRange = resolved.range(
                    of: candidate,
                    options: [.anchored, .caseInsensitive],
                    locale: posixLocale
                ) else {
                    continue
                }
                let remainder = resolved[matchRange.upperBound...]
                if remainder.isEmpty {
                    resolved = "~"
                    break
                } else if remainder.first == "/" {
                    resolved = "~" + String(remainder)
                    break
                }
            }
        } else {
            return nil
        }

        if hasRootUserHomePrefix(resolved) { return nil }
        return resolved
    }

    private static func normalizePathSlashes(_ value: String) -> String {
        var result = value
        while result.contains("//") {
            // Preserve URL scheme separator `://` while collapsing path slashes.
            if let schemeRange = result.range(of: "://") {
                let prefix = result[..<schemeRange.upperBound]
                var rest = String(result[schemeRange.upperBound...])
                while rest.contains("//") {
                    rest = rest.replacingOccurrences(of: "//", with: "/")
                }
                return String(prefix) + rest
            }
            result = result.replacingOccurrences(of: "//", with: "/")
        }
        return result
    }

    private static func containsSensitiveUserPathInURL(
        _ normalized: String,
        homeCandidates: [String]
    ) -> Bool {
        if ActionExecutor.hasBlockedURLScheme(normalized) {
            return true
        }
        if !homeCandidates.isEmpty,
           containsHomePathSegment(in: normalized, homeCandidates: homeCandidates) {
            return true
        }
        if normalized.range(of: "/private/users", options: .caseInsensitive, locale: posixLocale) != nil
            || normalized.range(of: "file://", options: .caseInsensitive, locale: posixLocale) != nil {
            return true
        }
        let isHTTP = normalized.range(of: "http://", options: [.anchored, .caseInsensitive], locale: posixLocale) != nil
            || normalized.range(of: "https://", options: [.anchored, .caseInsensitive], locale: posixLocale) != nil
        if isHTTP {
            if let suffixStart = normalized.firstIndex(where: { $0 == "?" || $0 == "#" }) {
                let queryOrFragment = String(normalized[suffixStart...])
                if containsUserHomeSegment(queryOrFragment) {
                    return true
                }
            }
            return false
        }
        return containsUserHomeSegment(normalized)
    }

    private static func containsHomePathSegment(
        in value: String,
        homeCandidates: [String]
    ) -> Bool {
        for rawCandidate in homeCandidates {
            var target = rawCandidate
            while target.hasSuffix("/") {
                target.removeLast()
            }
            guard !target.isEmpty else { continue }

            var searchStart = value.startIndex
            while searchStart < value.endIndex,
                  let range = value.range(
                      of: target,
                      options: .caseInsensitive,
                      range: searchStart..<value.endIndex,
                      locale: posixLocale
                  ) {
                if range.upperBound == value.endIndex
                    || isHomePathBoundaryDelimiter(value[range.upperBound]) {
                    return true
                }
                searchStart = value.index(after: range.lowerBound)
            }
        }
        return false
    }

    private static func isHomePathBoundaryDelimiter(_ character: Character) -> Bool {
        switch character {
        case "/", "?", "#", "&", "=", ";", ":", "\\":
            return true
        default:
            return character.isWhitespace
        }
    }

    private static func hasRootUserHomePrefix(_ value: String) -> Bool {
        value.compare("/users", options: .caseInsensitive, locale: posixLocale) == .orderedSame
            || value.range(of: "/users/", options: [.anchored, .caseInsensitive], locale: posixLocale) != nil
            || value.compare("/private/users", options: .caseInsensitive, locale: posixLocale) == .orderedSame
            || value.range(of: "/private/users/", options: [.anchored, .caseInsensitive], locale: posixLocale) != nil
    }

    private static func containsUserHomeSegment(_ value: String) -> Bool {
        value.compare("/users", options: .caseInsensitive, locale: posixLocale) == .orderedSame
            || value.range(of: "/users/", options: .caseInsensitive, locale: posixLocale) != nil
            || value.compare("/private/users", options: .caseInsensitive, locale: posixLocale) == .orderedSame
            || value.range(of: "/private/users/", options: .caseInsensitive, locale: posixLocale) != nil
    }

    static func canonicalFirstKeys<Value>(in map: [String: Value]) -> [String] {
        map.keys.sorted { lhs, rhs in
            let lhsCanonical = lhs == lhs.trimmingCharacters(in: .whitespacesAndNewlines)
            let rhsCanonical = rhs == rhs.trimmingCharacters(in: .whitespacesAndNewlines)
            if lhsCanonical != rhsCanonical {
                return lhsCanonical
            }
            return lhs < rhs
        }
    }

    private static func orderedActionKeys(in actions: [String: [HaloAction]]) -> [String] {
        canonicalFirstKeys(in: actions)
    }

    /// Import-side safety net applied to every decoded `customActions` map,
    /// so a hand-edited file can never install AppleScript, invalid URLs or
    /// shortcuts, or collide IDs: drops `.appleScript`, blank labels, blank
    /// or invalid payloads (via `ActionExecutor.validate(kind:payload:)`),
    /// deduplicates UUIDs per app, trims bundle IDs, and caps each app at
    /// `HaloAction.maxCustomChipsPerApp`. Returns `nil` when empty.
    public static func importSafeActions(_ actions: [String: [HaloAction]]) -> [String: [HaloAction]]? {
        var out: [String: [HaloAction]] = [:]
        var seenKeys: Set<String> = []
        for rawID in orderedActionKeys(in: actions) {
            guard let list = actions[rawID] else { continue }
            let bundleID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = bundleID.lowercased()
            guard !bundleID.isEmpty, !seenKeys.contains(key) else { continue }
            var seenIDs: Set<UUID> = []
            var safe: [HaloAction] = []
            for item in list {
                guard safe.count < HaloAction.maxCustomChipsPerApp else { break }
                guard item.kind != .appleScript else { continue }
                let label = item.label.trimmingCharacters(in: .whitespacesAndNewlines)
                let payload = item.payload.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty, !payload.isEmpty else { continue }
                guard ActionExecutor.validate(kind: item.kind, payload: payload).isValid else { continue }
                var cleaned = item
                cleaned.label = label
                cleaned.payload = payload
                if let rawSymbol = item.sfSymbol {
                    let trimmedSymbol = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines)
                    cleaned.sfSymbol = trimmedSymbol.isEmpty ? nil : trimmedSymbol
                }
                if !seenIDs.insert(cleaned.id).inserted {
                    cleaned.id = UUID()
                    seenIDs.insert(cleaned.id)
                }
                safe.append(cleaned)
            }
            if !safe.isEmpty {
                out[bundleID] = safe
                seenKeys.insert(key)
            }
        }
        return out.isEmpty ? nil : out
    }

    /// Partition a single profile's sanitized custom action map into actions
    /// that will be added vs. skipped because those apps already have local
    /// actions in `existingActionBundleIDs`.
    public static func actionBreakdown(
        for customActions: [String: [HaloAction]]?,
        existingActionBundleIDs: Set<String>,
        skipMissingApps isAppInstalled: ((String) -> Bool)? = nil
    ) -> ActionImportBreakdown {
        computeProfileActionBreakdown(
            customActions: customActions,
            existingActionBundleIDs: existingActionBundleIDs,
            includeBundleID: { isAppInstalled?($0) ?? true }
        )
    }

    /// Partition all incoming sanitized custom actions in `document` into
    /// actions that will be added vs. skipped because those apps already have
    /// local actions in `existingActionBundleIDs`. When several profiles carry
    /// actions for the same app, the first profile wins — matching
    /// `restorableActions(in:existing:skipMissingApps:)`.
    public static func actionBreakdown(
        in document: ProfileTransferDocument,
        existingActionBundleIDs: Set<String>,
        skipMissingApps isAppInstalled: ((String) -> Bool)? = nil
    ) -> ActionImportBreakdown {
        computeDocumentActionBreakdown(
            profiles: document.profiles,
            existingActionBundleIDs: existingActionBundleIDs,
            includeBundleID: { isAppInstalled?($0) ?? true }
        )
    }

    static func bundleIDKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func normalizedBundleIDKeySet<S: Sequence>(_ bundleIDs: S) -> Set<String>
    where S.Element == String {
        Set(bundleIDs.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed.lowercased()
        })
    }

    static func computeProfileActionBreakdown(
        customActions: [String: [HaloAction]]?,
        existingActionBundleIDs: Set<String>,
        includeBundleID: (String) -> Bool
    ) -> ActionImportBreakdown {
        guard let map = customActions else { return ActionImportBreakdown() }
        let normalizedExistingKeys = normalizedBundleIDKeySet(existingActionBundleIDs)
        var seenKeys: Set<String> = []
        var willAdd = 0
        var skippedExisting = 0
        for bundleID in canonicalFirstKeys(in: map) {
            guard let list = map[bundleID], !list.isEmpty else { continue }
            let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = trimmed.lowercased()
            guard !trimmed.isEmpty,
                  seenKeys.insert(key).inserted,
                  includeBundleID(trimmed)
            else { continue }
            if normalizedExistingKeys.contains(key) {
                skippedExisting += list.count
            } else {
                willAdd += list.count
            }
        }
        return ActionImportBreakdown(
            willAddCount: willAdd,
            skippedExistingCount: skippedExisting
        )
    }

    static func computeDocumentActionBreakdown(
        profiles: [ExportedProfile],
        existingActionBundleIDs: Set<String>,
        includeBundleID: (String) -> Bool
    ) -> ActionImportBreakdown {
        let normalizedExistingKeys = normalizedBundleIDKeySet(existingActionBundleIDs)
        var seenBundleIDKeys: Set<String> = []
        var willAdd = 0
        var skippedExisting = 0
        for profile in profiles {
            guard let map = profile.customActions else { continue }
            for bundleID in canonicalFirstKeys(in: map) {
                guard let list = map[bundleID], !list.isEmpty else { continue }
                let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = trimmed.lowercased()
                guard !trimmed.isEmpty,
                      seenBundleIDKeys.insert(key).inserted,
                      includeBundleID(trimmed)
                else { continue }
                if normalizedExistingKeys.contains(key) {
                    skippedExisting += list.count
                } else {
                    willAdd += list.count
                }
            }
        }
        return ActionImportBreakdown(
            willAddCount: willAdd,
            skippedExistingCount: skippedExisting
        )
    }

    /// Actions an import would add: only apps with no local actions in
    /// `existing` (local setups are never overwritten), only installed apps
    /// when `isAppInstalled` is given, and the first profile wins when
    /// several carry the same app.
    public static func restorableActions(
        in document: ProfileTransferDocument,
        existing: [String: [HaloAction]],
        skipMissingApps isAppInstalled: ((String) -> Bool)? = nil
    ) -> [String: [HaloAction]] {
        let existingBundleIDKeys: Set<String> = Set(existing.compactMap { rawBundleID, actions in
            guard !actions.isEmpty else { return nil }
            let trimmed = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed.lowercased()
        })
        var out: [String: [HaloAction]] = [:]
        var seenKeys: Set<String> = []
        for profile in document.profiles {
            guard let map = profile.customActions else { continue }
            for bundleID in canonicalFirstKeys(in: map) {
                let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = trimmed.lowercased()
                guard !trimmed.isEmpty,
                      !seenKeys.contains(key),
                      !existingBundleIDKeys.contains(key),
                      isAppInstalled?(trimmed) ?? true,
                      let list = map[bundleID], !list.isEmpty
                else { continue }
                out[trimmed] = list
                seenKeys.insert(key)
            }
        }
        return out
    }

    public static func decode(_ data: Data) throws -> ProfileTransferDocument {
        guard !data.isEmpty else {
            throw ProfileTransferError.invalidJSON("File is empty.")
        }

        let headerDecoder = JSONDecoder()
        let header: SchemaHeader
        do {
            header = try headerDecoder.decode(SchemaHeader.self, from: data)
        } catch {
            throw ProfileTransferError.invalidJSON(error.localizedDescription)
        }

        guard header.schemaVersion == ProfileTransferDocument.currentSchemaVersion else {
            throw ProfileTransferError.unsupportedSchemaVersion(header.schemaVersion)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: string) {
                return date
            }
            let standard = ISO8601DateFormatter()
            standard.formatOptions = [.withInternetDateTime]
            if let date = standard.date(from: string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO-8601 date string: \(string)"
            )
        }

        let document: ProfileTransferDocument
        do {
            document = try decoder.decode(ProfileTransferDocument.self, from: data)
        } catch {
            throw ProfileTransferError.invalidJSON(error.localizedDescription)
        }

        guard !document.profiles.isEmpty else {
            throw ProfileTransferError.emptyProfiles
        }

        return document
    }

    public static func preview(
        _ document: ProfileTransferDocument,
        existingProfileNames: [String] = [],
        existingActionBundleIDs: Set<String> = [],
        existingDisplayTriggers: Set<ProfileDisplayTrigger> = [],
        existingTriggerBundleIDs: Set<String> = [],
        isAppInstalled: (String) -> Bool
    ) -> ProfileImportPreview {
        ProfileImportPreview(
            document: document,
            existingProfileNames: existingProfileNames,
            existingActionBundleIDs: existingActionBundleIDs,
            existingDisplayTriggers: existingDisplayTriggers,
            existingTriggerBundleIDs: existingTriggerBundleIDs,
            isAppInstalled: isAppInstalled
        )
    }

    static func referencedBundleIDs(in profile: ExportedProfile) -> [String] {
        var seenKeys: Set<String> = []
        var bundleIDs: [String] = []
        func append(_ raw: String) {
            let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty, seenKeys.insert(normalized.lowercased()).inserted else { return }
            bundleIDs.append(normalized)
        }
        for bundleID in profile.pinnedBundleIDs {
            if let bundleID { append(bundleID) }
        }
        for bundleID in profile.overflowPins {
            append(bundleID)
        }
        if let triggers = profile.triggerBundleIDs {
            for bundleID in triggers {
                append(bundleID)
            }
        }
        for bundleID in profile.identityOverrides.keys.sorted() {
            append(bundleID)
        }
        if let actions = profile.customActions {
            for bundleID in actions.keys.sorted() {
                append(bundleID)
            }
        }
        return bundleIDs
    }

    /// Collect every distinct app bundle ID referenced across `document.profiles`
    /// (visible pins, overflow pins, auto-switch triggers, identity overrides, and
    /// bundled custom actions). Trims whitespace/newlines, skips blank entries,
    /// deduplicates case-insensitively preserving first-seen order, and sorts
    /// dictionary keys (`identityOverrides`, `customActions`) for deterministic
    /// output across runs.
    public static func referencedBundleIDs(in document: ProfileTransferDocument) -> [String] {
        var seenKeys: Set<String> = []
        var bundleIDs: [String] = []
        for profile in document.profiles {
            for bundleID in referencedBundleIDs(in: profile)
            where seenKeys.insert(bundleID.lowercased()).inserted {
                bundleIDs.append(bundleID)
            }
        }
        return bundleIDs
    }

    /// Maximum UTF-8 byte length for sanitized export basenames, leaving ample
    /// headroom under macOS `NAME_MAX` (255 bytes) for `.haloprofile` or
    /// `-halo-card.png` suffixes.
    public static let maxExportBasenameUTF8Bytes = 200

    /// Sanitize a profile name into a safe export filename basename (without extension).
    /// Replaces illegal filename and control characters with `-`, collapses repeated
    /// whitespace and dashes, truncates to `maxExportBasenameUTF8Bytes` on extended
    /// grapheme cluster boundaries, strips leading/trailing dots, dashes, and whitespace
    /// (so names like `".dev"` or `"..."` never produce Finder-hidden dotfiles), and falls
    /// back cleanly to sanitized `fallback` or `"Halo-Profile"` when empty.
    public static func sanitizedExportBasename(
        _ raw: String,
        fallback: String = "Halo-Profile"
    ) -> String {
        let cleaned = cleanExportBasename(raw, maxUTF8Bytes: maxExportBasenameUTF8Bytes)
        if !cleaned.isEmpty { return cleaned }
        let cleanedFallback = cleanExportBasename(fallback, maxUTF8Bytes: maxExportBasenameUTF8Bytes)
        return cleanedFallback.isEmpty ? "Halo-Profile" : cleanedFallback
    }

    private static func cleanExportBasename(_ input: String, maxUTF8Bytes: Int) -> String {
        let illegal = CharacterSet(charactersIn: "/:\\?%*|\"<>")
            .union(.controlCharacters)
        let edgeTrim = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ".-"))

        var out = ""
        out.reserveCapacity(min(input.count, maxUTF8Bytes))
        var lastWasDash = false
        var lastWasSpace = false

        for character in input {
            let scalars = Array(character.unicodeScalars)
            var clusterReplacedScalar = false
            for (index, scalar) in scalars.enumerated() {
                let isInteriorEmojiZWJ = scalar == "\u{200D}"
                    && index > 0
                    && index < scalars.count - 1
                    && !clusterReplacedScalar
                    && !scalars[0].isASCII
                    && scalars[0].properties.isEmoji
                    && !scalars[0].properties.isEmojiModifier
                    && !illegal.contains(scalars[0])
                    && !scalars[index + 1].isASCII
                    && scalars[index + 1].properties.isEmoji
                    && !scalars[index + 1].properties.isEmojiModifier
                if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    clusterReplacedScalar = true
                    if !lastWasSpace {
                        out.append(" ")
                        lastWasSpace = true
                        lastWasDash = false
                    }
                } else if (!isInteriorEmojiZWJ && illegal.contains(scalar)) || scalar == "-" {
                    clusterReplacedScalar = true
                    if !lastWasDash {
                        out.append("-")
                        lastWasDash = true
                        lastWasSpace = false
                    }
                } else {
                    out.unicodeScalars.append(scalar)
                    lastWasDash = false
                    lastWasSpace = false
                }
            }
        }

        var trimmed = out.trimmingCharacters(in: edgeTrim)
        if trimmed.utf8.count > maxUTF8Bytes {
            var truncated = ""
            var usedBytes = 0
            for character in trimmed {
                let characterBytes = character.utf8.count
                if usedBytes + characterBytes > maxUTF8Bytes { break }
                truncated.append(character)
                usedBytes += characterBytes
            }
            trimmed = truncated.trimmingCharacters(in: edgeTrim)
        }
        return trimmed
    }

    /// Generate a collision-free profile name against `existingNames`
    /// (case-insensitive). Returns `base` (trimmed) if unused, otherwise
    /// appends `" (2)"`, `" (3)"`, etc.
    public static func uniqueProfileName<S: Sequence>(
        base: String,
        existingNames: S
    ) -> String where S.Element == String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateBase = trimmed.isEmpty ? "Imported Profile" : trimmed
        let taken = Set(
            existingNames.map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
        )
        if !taken.contains(candidateBase.lowercased()) {
            return candidateBase
        }
        var suffix = 2
        while true {
            let candidate = "\(candidateBase) (\(suffix))"
            if !taken.contains(candidate.lowercased()) {
                return candidate
            }
            suffix += 1
        }
    }

    /// Generate the next collision-free numbered default profile name (for
    /// example `"Profile 2"` or `"配置方案 2"`) against `existingNames`
    /// (trimmed, case-insensitive). Starts at `max(1, existingNames.count + 1)`
    /// to preserve standard numbering when there are no collisions, and
    /// increments until a free name is found. Bounded against constant or blank
    /// `format` closures by falling back to `uniqueProfileName`.
    public static func nextDefaultProfileName(
        existingNames: [String],
        format: (Int) -> String
    ) -> String {
        let taken = Set(
            existingNames.map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
        )
        let startIndex = max(1, existingNames.count + 1)
        var seenCandidates = Set<String>()
        var lastCandidate = ""

        for offset in 0...taken.count {
            let candidate = format(startIndex + offset)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            lastCandidate = candidate
            guard !candidate.isEmpty else { break }
            let normalized = candidate.lowercased()
            if !taken.contains(normalized) {
                return candidate
            }
            if !seenCandidates.insert(normalized).inserted {
                break
            }
        }

        let fallbackBase = lastCandidate.isEmpty ? "Profile" : lastCandidate
        return uniqueProfileName(base: fallbackBase, existingNames: existingNames)
    }
}

// MARK: - AppPreferences import helper

extension AppPreferences {
    /// Insert every profile from `document` with collision-free names and
    /// switch the active profile to the first imported one.
    ///
    /// Trigger-rule conflict policy: any `triggerBundleIDs` already claimed
    /// by an existing profile (or by an earlier profile in the same document)
    /// are skipped on import so existing rules are never silently stolen and
    /// the 1-app-to-1-profile invariant holds across all profiles.
    ///
    /// - Parameters:
    ///   - document: A decoded `ProfileTransferDocument`.
    ///   - isAppInstalled: Optional predicate; when provided, uninstalled
    ///     pinned, overflow, and trigger apps are omitted on import. When
    ///     `nil`, all exported bindings are preserved. The same predicate
    ///     limits which bundled custom actions are restored; see
    ///     `ProfileTransfer.restorableActions` (apps that already have local
    ///     actions are never overwritten).
    /// - Returns: The newly created `BindingProfile` instances in import order.
    @discardableResult
    public func importProfiles(
        from document: ProfileTransferDocument,
        skipMissingApps isAppInstalled: ((String) -> Bool)? = nil
    ) -> [BindingProfile] {
        guard !document.profiles.isEmpty else { return [] }

        var usedNames = profiles.map(\.name)
        var claimedTriggerKeys = ProfileTransfer.normalizedBundleIDKeySet(profiles.flatMap(\.triggerBundleIDs))
        var claimedDisplayTriggers = Set(profiles.map(\.displayTrigger).filter { $0 != .any })
        var created: [BindingProfile] = []
        created.reserveCapacity(document.profiles.count)

        for exported in document.profiles {
            let name = ProfileTransfer.uniqueProfileName(
                base: exported.name,
                existingNames: usedNames
            )
            usedNames.append(name)
            var materialized = exported.makeBindingProfile(
                name: name,
                skipMissingApps: isAppInstalled
            )
            if !materialized.triggerBundleIDs.isEmpty {
                materialized.triggerBundleIDs = materialized.triggerBundleIDs.filter { bid in
                    claimedTriggerKeys.insert(ProfileTransfer.bundleIDKey(bid)).inserted
                }
            }
            if materialized.displayTrigger != .any,
               !claimedDisplayTriggers.insert(materialized.displayTrigger).inserted {
                materialized.displayTrigger = .any
            }
            created.append(materialized)
        }

        appendProfiles(created, switchingToFirst: true)

        let restored = ProfileTransfer.restorableActions(
            in: document,
            existing: allActionBindings,
            skipMissingApps: isAppInstalled
        )
        if !restored.isEmpty {
            setActionsBatch(restored)
        }

        HaloLog.settings.info(
            "Imported \(created.count) profile(s): \(created.map(\.name).joined(separator: ", ")); restored custom actions for \(restored.count) app(s)"
        )
        return created
    }
}
