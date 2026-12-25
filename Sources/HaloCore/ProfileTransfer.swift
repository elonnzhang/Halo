import Foundation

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
/// identity color overrides) — never usage history, machine identifiers,
/// or local file paths.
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
        displayTrigger: ProfileDisplayTrigger? = nil
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmedName.isEmpty ? "Imported Profile" : trimmedName

        let clampedSlotCount = max(Self.minSlotCount, min(Self.maxSlotCount, slotCount))
        self.slotCount = clampedSlotCount
        self.ambientTint = ambientTint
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
        self.pinnedBundleIDs = alignedPins

        var seenOverflow: Set<String> = []
        let combinedOverflow = overflowPins + spilledPins
        self.overflowPins = combinedOverflow.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenOverflow.insert(trimmed).inserted else { return nil }
            return trimmed
        }

        var cleanedOverrides: [String: IdentityColor] = [:]
        for (bundleID, color) in identityOverrides {
            let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            cleanedOverrides[trimmed] = color
        }
        self.identityOverrides = cleanedOverrides

        if let triggerBundleIDs {
            var seenTriggers: Set<String> = []
            let cleanedTriggers = triggerBundleIDs.compactMap { raw -> String? in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, seenTriggers.insert(trimmed).inserted else { return nil }
                return trimmed
            }
            self.triggerBundleIDs = cleanedTriggers.isEmpty ? nil : cleanedTriggers
        } else {
            self.triggerBundleIDs = nil
        }
        self.slotSource = slotSource
        self.displayTrigger = displayTrigger
    }

    public init(from profile: BindingProfile) {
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
            displayTrigger: profile.displayTrigger == .any ? nil : profile.displayTrigger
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
            displayTrigger: displayTrigger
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

        if let isAppInstalled {
            finalPins = pinnedBundleIDs.map { id in
                guard let id, isAppInstalled(id) else { return nil }
                return id
            }
            finalOverflow = overflowPins.filter { isAppInstalled($0) }
            finalTriggers = rawTriggers.filter { isAppInstalled($0) }
        } else {
            finalPins = pinnedBundleIDs
            finalOverflow = overflowPins
            finalTriggers = rawTriggers
        }

        return BindingProfile(
            id: UUID(),
            name: resolvedName,
            pinnedBundleIDs: finalPins,
            overflowPinnedBundleIDs: finalOverflow,
            identityOverrides: identityOverrides,
            slotCount: slotCount,
            tint: ambientTint,
            frequencyProfile: frequencyProfile,
            triggerBundleIDs: finalTriggers,
            slotSource: slotSource ?? .usageAndPins,
            displayTrigger: displayTrigger ?? .any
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

    public init(profiles: [BindingProfile], exportedAt: Date? = Date()) {
        self.init(
            schemaVersion: Self.currentSchemaVersion,
            exportedAt: exportedAt,
            profiles: profiles.map(ExportedProfile.init(from:))
        )
    }
}

/// Pre-import inspection summary showing each profile's resolved name,
/// slot count, and which referenced bundle IDs are installed vs missing
/// on this Mac.
public struct ProfileImportPreview: Equatable, Sendable {
    public struct ProfileEntry: Identifiable, Equatable, Sendable {
        public let id: Int
        public let originalName: String
        public let resolvedName: String
        public let slotCount: Int
        public let ambientTint: IdentityColor?
        public let frequencyProfile: FrequencyProfile
        public let installedBundleIDs: [String]
        public let missingBundleIDs: [String]

        public var totalAppCount: Int {
            installedBundleIDs.count + missingBundleIDs.count
        }
    }

    public let document: ProfileTransferDocument
    public let profiles: [ProfileEntry]

    public init(
        document: ProfileTransferDocument,
        existingProfileNames: [String] = [],
        isAppInstalled: (String) -> Bool
    ) {
        self.document = document
        var usedNames = existingProfileNames
        var entries: [ProfileEntry] = []
        entries.reserveCapacity(document.profiles.count)

        for (index, profile) in document.profiles.enumerated() {
            let resolved = ProfileTransfer.uniqueProfileName(
                base: profile.name,
                existingNames: usedNames
            )
            usedNames.append(resolved)

            var seenApps: Set<String> = []
            var installed: [String] = []
            var missing: [String] = []

            for bundleID in profile.pinnedBundleIDs.compactMap({ $0 })
                + profile.overflowPins
                + (profile.triggerBundleIDs ?? []) {
                guard seenApps.insert(bundleID).inserted else { continue }
                if isAppInstalled(bundleID) {
                    installed.append(bundleID)
                } else {
                    missing.append(bundleID)
                }
            }

            entries.append(ProfileEntry(
                id: index,
                originalName: profile.name,
                resolvedName: resolved,
                slotCount: profile.slotCount,
                ambientTint: profile.ambientTint,
                frequencyProfile: profile.frequencyProfile,
                installedBundleIDs: installed,
                missingBundleIDs: missing
            ))
        }

        self.profiles = entries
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

    /// Unique missing bundle IDs across all profiles, in first-seen order.
    public var allMissingBundleIDs: [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for entry in profiles {
            for id in entry.missingBundleIDs where seen.insert(id).inserted {
                out.append(id)
            }
        }
        return out
    }
}

/// Pure, UI-free codec and helper namespace for `.haloprofile` export/import.
public enum ProfileTransfer {
    public static let fileExtension = "haloprofile"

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

    public static func encode(profiles: [BindingProfile], exportedAt: Date? = Date()) throws -> Data {
        try encode(ProfileTransferDocument(profiles: profiles, exportedAt: exportedAt))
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
            if let date = ISO8601DateFormatter.haloFractional.date(from: string)
                ?? ISO8601DateFormatter.haloStandard.date(from: string)
            {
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
        isAppInstalled: (String) -> Bool
    ) -> ProfileImportPreview {
        ProfileImportPreview(
            document: document,
            existingProfileNames: existingProfileNames,
            isAppInstalled: isAppInstalled
        )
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
}

private extension ISO8601DateFormatter {
    nonisolated(unsafe) static let haloStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    nonisolated(unsafe) static let haloFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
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
    ///     `nil`, all exported bindings are preserved.
    /// - Returns: The newly created `BindingProfile` instances in import order.
    @discardableResult
    public func importProfiles(
        from document: ProfileTransferDocument,
        skipMissingApps isAppInstalled: ((String) -> Bool)? = nil
    ) -> [BindingProfile] {
        guard !document.profiles.isEmpty else { return [] }

        var usedNames = profiles.map(\.name)
        var claimedTriggers = Set(profiles.flatMap(\.triggerBundleIDs))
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
                    claimedTriggers.insert(bid).inserted
                }
            }
            created.append(materialized)
        }

        appendProfiles(created, switchingToFirst: true)
        HaloLog.settings.info(
            "Imported \(created.count) profile(s): \(created.map(\.name).joined(separator: ", "))"
        )
        return created
    }
}
