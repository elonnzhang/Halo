import Foundation

/// One resolved slot on Halo's live radial wheel. Pure value type shared
/// between `AppDelegate` (live wheel) and Practice Arena so both surfaces
/// always display identical slot counts, app placements, and conflict-resolved
/// OKLCH identity colours.
public struct WheelResolvedSlot: Equatable, Sendable {
    public let index: Int
    public let app: AppRef?
    public let isPinned: Bool
    /// Final conflict-resolved identity colour for this slot (`IdentityConflictResolver.neutral`
    /// when empty or when no chromatic colour could be extracted and no override was set).
    public let identityColor: IdentityColor
    /// Whether this slot carries an explicit override or extracted candidate colour
    /// (false for empty slots and apps whose icon yielded no colour).
    public let hasCandidateColor: Bool

    public init(
        index: Int,
        app: AppRef?,
        isPinned: Bool,
        identityColor: IdentityColor,
        hasCandidateColor: Bool
    ) {
        self.index = index
        self.app = app
        self.isPinned = isPinned
        self.identityColor = identityColor
        self.hasCandidateColor = hasCandidateColor
    }

    /// True when this slot holds an app with a non-neutral (chromatic) identity colour.
    public var hasChromaticColor: Bool {
        app != nil && identityColor.chroma > 0
    }
}

/// Immutable snapshot of a profile's rendered radial wheel: display slot count,
/// pinned + usage-filled app placement, and frequency-ranked final palette.
public struct WheelSlotSnapshot: Equatable, Sendable {
    public let configuredSlotCount: Int
    public let slots: [WheelResolvedSlot]

    public init(configuredSlotCount: Int, slots: [WheelResolvedSlot]) {
        self.configuredSlotCount = configuredSlotCount
        self.slots = slots
    }

    public var displaySlotCount: Int { slots.count }
    public var appCount: Int { slots.filter { $0.app != nil }.count }
    public var coloredAppCount: Int { slots.filter(\.hasChromaticColor).count }
}

/// Pure, UI-free builder for Halo's radial wheel slots and conflict-resolved
/// identity palette. Extracted from `AppDelegate.refreshSlotsBody()` so the
/// live wheel and Practice Arena share one exact algorithm.
public enum WheelSlotResolver {
    /// Upper bound on dynamic petal count when mirroring open Dock apps
    /// (`.runningDockApps`). Expands cleanly across up to 3 concentric rings
    /// (1–12: 1 ring, 13–20: 2 rings, 21–36: 3 rings); beyond 36 apps, Tab
    /// into the ALL honeycomb handles unlimited apps.
    public static let maxDynamicSlotCount = 36

    private static func normalizedBundleID(_ bundleID: String) -> String? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func bundleIDKey(_ bundleID: String) -> String {
        bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Computes the maximum displayed slot count across `profiles` so the
    /// launcher panel and its `ProfileTabBar` can hold one fixed geometric
    /// envelope across single-ring and multi-ring profiles during a summon.
    public static func maxEnvelopeSlotCount(
        across profiles: [BindingProfile],
        runningBundleIDs: [String],
        blocklist: Set<String> = UsageInsights.systemBundleBlocklist
    ) -> Int {
        let blocklistKeys = Set(blocklist.compactMap { normalizedBundleID($0)?.lowercased() })
        var maxCount = 1
        for profile in profiles {
            let userMaxN = max(4, min(12, profile.slotCount))
            switch profile.slotSource {
            case .usageAndPins:
                maxCount = max(maxCount, userMaxN)
            case .runningDockApps:
                var pinnedKeys: Set<String> = []
                for index in 0..<min(userMaxN, profile.pinnedBundleIDs.count) {
                    if let rawID = profile.pinnedBundleIDs[index],
                       let id = normalizedBundleID(rawID) {
                        pinnedKeys.insert(id.lowercased())
                    }
                }
                var seenRunningKeys: Set<String> = []
                let extraRunningCount = runningBundleIDs.reduce(into: 0) { count, rawID in
                    if let id = normalizedBundleID(rawID) {
                        let key = id.lowercased()
                        if !blocklistKeys.contains(key),
                           !pinnedKeys.contains(key),
                           seenRunningKeys.insert(key).inserted {
                            count += 1
                        }
                    }
                }
                let displayN: Int
                if !pinnedKeys.isEmpty {
                    displayN = min(maxDynamicSlotCount, max(userMaxN, pinnedKeys.count + extraRunningCount))
                } else if extraRunningCount > 0 {
                    displayN = min(extraRunningCount, maxDynamicSlotCount)
                } else {
                    displayN = 1
                }
                maxCount = max(maxCount, displayN)
            }
        }
        return min(maxDynamicSlotCount, max(1, maxCount))
    }

    /// - Parameter spatialMemoryMode: When `true` with `.usageAndPins`, the
    ///   wheel keeps all `slotCount` slots and shows only explicit pins at
    ///   their configured indices; usage never fills or reorders the rest.
    ///   Ignored for `.runningDockApps`.
    public static func resolve(
        slotCount: Int,
        frequencyProfile: FrequencyProfile,
        pinnedBundleIDs: [String?],
        usageRecords: [UsageRecord],
        identityOverride: (String) -> IdentityColor?,
        appRef: (String) -> AppRef,
        extractColor: (String) -> IdentityColor?,
        resolver: IdentityConflictResolver = IdentityConflictResolver(),
        blocklist: Set<String> = UsageInsights.systemBundleBlocklist,
        slotSource: ProfileSlotSource = .usageAndPins,
        runningBundleIDs: [String] = [],
        spatialMemoryMode: Bool = false
    ) -> WheelSlotSnapshot {
        let userMaxN = max(4, min(12, slotCount))
        let blocklistKeys = Set(blocklist.compactMap { normalizedBundleID($0)?.lowercased() })
        let filteredRecords: [UsageRecord] = usageRecords.compactMap { record in
            guard record.activations > 0,
                  let normalizedID = normalizedBundleID(record.app.bundleID),
                  !blocklistKeys.contains(normalizedID.lowercased())
            else { return nil }
            if normalizedID == record.app.bundleID {
                return record
            }
            return UsageRecord(
                app: AppRef(bundleID: normalizedID, name: record.app.name),
                activations: record.activations,
                lastUsed: record.lastUsed
            )
        }
        var pinnedAtSlot: [Int: String] = [:]
        var pinnedKeys: Set<String> = []
        for index in 0..<min(userMaxN, pinnedBundleIDs.count) {
            if let rawID = pinnedBundleIDs[index],
               let id = normalizedBundleID(rawID),
               pinnedKeys.insert(id.lowercased()).inserted {
                pinnedAtSlot[index] = id
            }
        }
        let hasPins = !pinnedKeys.isEmpty

        // Compute the top-N once for `.usageAndPins` autofill (respecting
        // exact MFU/MRU quotas within `userMaxN`) and extend across ALL active
        // usage records below when ranking slots for OKLCH hue-conflict
        // resolution.
        let freqEngine = HaloEngine(profile: frequencyProfile, pinned: [])
        let freqTopN = freqEngine.top(n: userMaxN, from: filteredRecords)

        let placed: [(app: AppRef?, isPinned: Bool)]
        let displayN: Int

        switch slotSource {
        case .usageAndPins where spatialMemoryMode:
            // Spatial Memory Mode: fixed `userMaxN` directions, pins only.
            // Unpinned indices stay empty "+" slots so no direction ever
            // changes meaning as usage shifts.
            displayN = userMaxN
            placed = (0..<userMaxN).map { i in
                if let id = pinnedAtSlot[i] {
                    return (appRef(id), true)
                }
                return (nil, false)
            }

        case .usageAndPins:
            var seenFreqKeys: Set<String> = pinnedKeys
            let freqApps = freqTopN.filter { seenFreqKeys.insert(bundleIDKey($0.bundleID)).inserted }
            if hasPins {
                // Explicit pins keep their configured indices on the full userMaxN wheel.
                // Unpinned indices fill with freqApps in order; leftover indices stay empty.
                displayN = userMaxN
                var freqIter = freqApps.makeIterator()
                placed = (0..<userMaxN).map { i in
                    if let id = pinnedAtSlot[i] {
                        return (appRef(id), true)
                    }
                    return (freqIter.next(), false)
                }
            } else {
                // No pins → dynamic `apps + 1` (clamped to 1...userMaxN) so the
                // user sees a single "+" placeholder until the wheel fills up.
                displayN = max(1, min(freqApps.count + 1, userMaxN))
                placed = (0..<displayN).map { i in
                    i < freqApps.count ? (freqApps[i], false) : (nil, false)
                }
            }

        case .runningDockApps:
            var seenRunningKeys: Set<String> = []
            let filteredRunning: [AppRef] = runningBundleIDs.compactMap { rawID in
                guard let id = normalizedBundleID(rawID) else { return nil }
                let key = id.lowercased()
                guard !blocklistKeys.contains(key),
                      !pinnedKeys.contains(key),
                      seenRunningKeys.insert(key).inserted
                else { return nil }
                return appRef(id)
            }

            if hasPins {
                // Explicit pins keep their configured indices on `0..<userMaxN`.
                // Unpinned indices fill from currently open Dock apps in order,
                // and any remaining open Dock apps append beyond `userMaxN` up
                // to `maxDynamicSlotCount` so no open app is dropped.
                var runningIter = filteredRunning.makeIterator()
                var dynamicPlaced: [(app: AppRef?, isPinned: Bool)] = (0..<userMaxN).map { i in
                    if let id = pinnedAtSlot[i] {
                        return (appRef(id), true)
                    }
                    return (runningIter.next(), false)
                }
                while dynamicPlaced.count < Self.maxDynamicSlotCount, let extra = runningIter.next() {
                    dynamicPlaced.append((extra, false))
                }
                displayN = dynamicPlaced.count
                placed = dynamicPlaced
            } else if !filteredRunning.isEmpty {
                // Show all open Dock apps dynamically (up to `maxDynamicSlotCount`),
                // with no stray empty "+" slot.
                displayN = min(filteredRunning.count, Self.maxDynamicSlotCount)
                placed = (0..<displayN).map { (filteredRunning[$0], false) }
            } else {
                // Never produce a 0-slot wheel; fall back to 1 empty "+" slot.
                displayN = 1
                placed = [(nil, false)]
            }
        }

        let candidates: [IdentityColor?] = (0..<displayN).map { i in
            guard let app = placed[i].app else { return nil }
            if let override = identityOverride(app.bundleID) {
                return override
            }
            return extractColor(app.bundleID)
        }

        // Higher-frequency apps lock their hue first across ALL tracked usage
        // records (not just the top `userMaxN`), so multi-ring `.runningDockApps`
        // (13–36 apps) and pinned apps ranked beyond `userMaxN` preserve true
        // usage priority; untracked apps and empty slots fall back to Int.max,
        // tie-broken by slot index.
        // In Spatial Memory Mode, hue resolution is pinned to slot index order
        // so both slot positions and petal hues stay invariant to usage.
        let usageOrder: [Int]
        if slotSource == .usageAndPins && spatialMemoryMode {
            usageOrder = Array(0..<displayN)
        } else {
            let frequencyRanking = Self.buildFrequencyRanking(
                topN: freqTopN,
                filteredRecords: filteredRecords,
                frequencyProfile: frequencyProfile
            )
            usageOrder = (0..<displayN).sorted { lhs, rhs in
                let lr = placed[lhs].app.flatMap { frequencyRanking[bundleIDKey($0.bundleID)] } ?? Int.max
                let rr = placed[rhs].app.flatMap { frequencyRanking[bundleIDKey($0.bundleID)] } ?? Int.max
                return lr == rr ? lhs < rhs : lr < rr
            }
        }

        let palette = resolver.resolve(
            candidates: candidates,
            usageOrder: usageOrder,
            n: displayN
        )

        let resolvedSlots: [WheelResolvedSlot] = (0..<displayN).map { i in
            WheelResolvedSlot(
                index: i,
                app: placed[i].app,
                isPinned: placed[i].isPinned,
                identityColor: palette[i],
                hasCandidateColor: candidates[i] != nil
            )
        }

        return WheelSlotSnapshot(
            configuredSlotCount: userMaxN,
            slots: resolvedSlots
        )
    }

    /// Builds a complete bundleID → usage-rank table starting with `topN`
    /// (preserving `HaloEngine`'s exact `userMaxN` MFU/MRU quota ordering) and
    /// appending all remaining canonicalized active records in profile order so
    /// apps ranked beyond `userMaxN` retain relative priority during hue-conflict
    /// resolution.
    private static func buildFrequencyRanking(
        topN: [AppRef],
        filteredRecords: [UsageRecord],
        frequencyProfile: FrequencyProfile
    ) -> [String: Int] {
        var ranking: [String: Int] = [:]
        ranking.reserveCapacity(max(topN.count, filteredRecords.count))
        var nextRank = 0
        for app in topN {
            let key = bundleIDKey(app.bundleID)
            if ranking[key] == nil {
                ranking[key] = nextRank
                nextRank += 1
            }
        }
        guard !filteredRecords.isEmpty else { return ranking }

        let activeRecords = HaloEngine.canonicalise(filteredRecords).filter { $0.activations > 0 }
        let remaining = activeRecords.filter { ranking[bundleIDKey($0.app.bundleID)] == nil }
        guard !remaining.isEmpty else { return ranking }

        let orderedRemaining: [UsageRecord]
        switch frequencyProfile {
        case .mruOnly:
            orderedRemaining = remaining.sorted { lhs, rhs in
                switch HaloEngine.compareDatesDescending(lhs.lastUsed, rhs.lastUsed) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame:
                    if lhs.activations != rhs.activations { return lhs.activations > rhs.activations }
                    return lhs.app.bundleID < rhs.app.bundleID
                }
            }
        case .mfuOnly, .balanced:
            orderedRemaining = remaining.sorted { lhs, rhs in
                if lhs.activations != rhs.activations { return lhs.activations > rhs.activations }
                switch HaloEngine.compareDatesDescending(lhs.lastUsed, rhs.lastUsed) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return lhs.app.bundleID < rhs.app.bundleID
                }
            }
        }

        for record in orderedRemaining {
            let key = bundleIDKey(record.app.bundleID)
            if ranking[key] == nil {
                ranking[key] = nextRank
                nextRank += 1
            }
        }
        return ranking
    }
}

/// Pure-Foundation concentric ring partitioning shared between `HaloCore`
/// (`PracticeSession.guidedSlotIndices`) and `HaloUI` (`RadialGeometry.ringCounts`)
/// so inner-ring guided targeting and live wheel geometry can never drift apart.
public enum WheelRingPartition {
    /// Partitions `totalSlots` slots into balanced concentric ring capacities:
    /// - `<= 12` -> `[max(1, totalSlots)]` (1 ring, exact legacy layout)
    /// - `13...20` -> 2 balanced rings with `inner <= outer` (e.g. `13->[6,7]`, `18->[8,10]`, `20->[8,12]`)
    /// - `21...36` (and `> 36`) -> 3 balanced rings with `inner <= mid <= outer`
    ///   (e.g. `21->[6,7,8]`, `24->[6,8,10]`, `30->[7,10,13]`, `36->[8,12,16]`)
    public static func ringCounts(for totalSlots: Int) -> [Int] {
        let n = max(1, totalSlots)
        if n <= 12 {
            return [n]
        } else if n <= 20 {
            let inner = max(6, min(8, (n * 4) / 9))
            return [inner, n - inner]
        } else {
            let inner = max(6, min(8, Int((Double(n) * 0.24).rounded())))
            var mid = max(inner, min(12, Int((Double(n) * 0.34).rounded())))
            var outer = n - inner - mid
            while outer < mid && mid > inner {
                mid -= 1
                outer += 1
            }
            return [inner, mid, outer]
        }
    }
}

/// Pure, UI-free policy for warming uncached wheel-slot OKLCH identity colours
/// off `@MainActor` and patching only changed, still-matching slots in place.
public enum WheelSlotColorWarmupPolicy {
    public struct SlotColorState: Equatable, Sendable {
        public let slotID: Int
        public let bundleID: String?
        public let identityColor: IdentityColor

        public init(slotID: Int, bundleID: String?, identityColor: IdentityColor) {
            self.slotID = slotID
            self.bundleID = bundleID
            self.identityColor = identityColor
        }
    }

    /// Returns deduplicated, non-empty bundle IDs in slot order whose icon
    /// identity colour is neither overridden by `identityOverrides` nor
    /// already cached (`isCached`).
    public static func missingColorBundleIDs(
        in snapshot: WheelSlotSnapshot,
        identityOverrides: [String: IdentityColor],
        isCached: (String) -> Bool
    ) -> [String] {
        let overrideKeys = Set(identityOverrides.keys.compactMap { raw -> String? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed.lowercased()
        })
        var seenKeys: Set<String> = []
        var missing: [String] = []
        for slot in snapshot.slots {
            guard let rawBundleID = slot.app?.bundleID else { continue }
            let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = bundleID.lowercased()
            guard !bundleID.isEmpty,
                  !overrideKeys.contains(key),
                  !isCached(bundleID),
                  seenKeys.insert(key).inserted
            else { continue }
            missing.append(bundleID)
        }
        return missing
    }

    /// Compares `currentSlots` against `refreshedSnapshot` and returns only
    /// `[slotID: IdentityColor]` entries where the slot still holds the same
    /// non-empty bundle ID (trimmed, case-insensitively) and its resolved
    /// `identityColor` actually changed.
    public static func resolvedColorUpdates(
        currentSlots: [SlotColorState],
        refreshedSnapshot: WheelSlotSnapshot
    ) -> [Int: IdentityColor] {
        var refreshedBySlotID: [Int: WheelResolvedSlot] = [:]
        refreshedBySlotID.reserveCapacity(refreshedSnapshot.slots.count)
        for slot in refreshedSnapshot.slots {
            refreshedBySlotID[slot.index] = slot
        }

        var updates: [Int: IdentityColor] = [:]
        for current in currentSlots {
            guard let refreshed = refreshedBySlotID[current.slotID],
                  let currentBundleID = current.bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !currentBundleID.isEmpty,
                  let refreshedBundleID = refreshed.app?.bundleID.trimmingCharacters(in: .whitespacesAndNewlines),
                  !refreshedBundleID.isEmpty,
                  refreshedBundleID.caseInsensitiveCompare(currentBundleID) == .orderedSame,
                  refreshed.identityColor != current.identityColor
            else { continue }
            updates[current.slotID] = refreshed.identityColor
        }
        return updates
    }
}

/// Pure, UI-free policy for resolving wheel-slot display names from in-memory
/// caches on `@MainActor`, discovering uncached bundle IDs to warm off-main,
/// and patching only changed, still-matching slots in place.
public enum WheelSlotNameWarmupPolicy {
    public struct SlotNameState: Equatable, Sendable {
        public let slotID: Int
        public let bundleID: String?
        public let appName: String?

        public init(slotID: Int, bundleID: String?, appName: String?) {
            self.slotID = slotID
            self.bundleID = bundleID
            self.appName = appName
        }
    }

    /// Returns a trimmed localized display name for `bundleID`, or `nil` when
    /// either `bundleID` or `rawName` is blank or `rawName` merely echoes the
    /// raw `bundleID` placeholder (case-insensitively).
    public static func normalizedDisplayName(_ rawName: String?, for bundleID: String) -> String? {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty,
              let trimmed = rawName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.caseInsensitiveCompare(key) != .orderedSame else {
            return nil
        }
        return trimmed
    }

    /// Looks up a valid normalized display name for `trimmedKey` in `table`:
    /// exact key first, then deterministic trimmed-exact and case-insensitive
    /// fallback (sorted by trimmed key, then raw key), skipping blank or
    /// raw-bundleID placeholder entries.
    private static func lookupNormalizedName(
        for trimmedKey: String,
        in table: [String: String]
    ) -> String? {
        if let exact = normalizedDisplayName(table[trimmedKey], for: trimmedKey) {
            return exact
        }
        guard !table.isEmpty else { return nil }
        var bestTrimmedExact: (rawKey: String, value: String)?
        var bestCaseInsensitive: (trimmedKey: String, rawKey: String, value: String)?
        for (rawKey, rawValue) in table {
            let candidateKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !candidateKey.isEmpty,
                  candidateKey.caseInsensitiveCompare(trimmedKey) == .orderedSame,
                  let valid = normalizedDisplayName(rawValue, for: trimmedKey)
            else { continue }
            if candidateKey == trimmedKey {
                if let current = bestTrimmedExact {
                    if rawKey < current.rawKey {
                        bestTrimmedExact = (rawKey, valid)
                    }
                } else {
                    bestTrimmedExact = (rawKey, valid)
                }
            } else {
                if let current = bestCaseInsensitive {
                    let isBetter: Bool
                    if candidateKey != current.trimmedKey {
                        isBetter = candidateKey < current.trimmedKey
                    } else {
                        let candidateExact = rawKey == candidateKey
                        let currentExact = current.rawKey == current.trimmedKey
                        if candidateExact != currentExact {
                            isBetter = candidateExact
                        } else {
                            isBetter = rawKey < current.rawKey
                        }
                    }
                    if isBetter {
                        bestCaseInsensitive = (candidateKey, rawKey, valid)
                    }
                } else {
                    bestCaseInsensitive = (candidateKey, rawKey, valid)
                }
            }
        }
        return bestTrimmedExact?.value ?? bestCaseInsensitive?.value
    }

    /// Returns `true` when `cache` holds a valid, non-placeholder display name
    /// for `bundleID` (checking exact trimmed key first, then deterministic
    /// case-insensitive fallback).
    public static func hasCachedName(
        for bundleID: String,
        in cache: [String: String]
    ) -> Bool {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return false }
        return lookupNormalizedName(for: key, in: cache) != nil
    }

    /// Resolves a cached display name for `bundleID` in priority order:
    /// `nameCache`, then `runningNames`, then `usageNames`.
    /// Checks exact trimmed key first and falls back deterministically to a
    /// case-insensitive match when the exact key misses or holds only a
    /// blank / raw-bundleID placeholder.
    public static func resolvedCachedName(
        for bundleID: String,
        nameCache: [String: String],
        runningNames: [String: String],
        usageNames: [String: String]
    ) -> String? {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        if let resolved = lookupNormalizedName(for: key, in: nameCache) {
            return resolved
        }
        if let resolved = lookupNormalizedName(for: key, in: runningNames) {
            return resolved
        }
        if let resolved = lookupNormalizedName(for: key, in: usageNames) {
            return resolved
        }
        return nil
    }

    /// Returns deduplicated, non-empty trimmed bundle IDs in slot order for
    /// occupied slots whose display name is not yet cached (`hasCachedName`).
    public static func missingNameBundleIDs(
        in snapshot: WheelSlotSnapshot,
        hasCachedName: (String) -> Bool
    ) -> [String] {
        var seenKeys: Set<String> = []
        var missing: [String] = []
        for slot in snapshot.slots {
            guard let rawBundleID = slot.app?.bundleID else { continue }
            let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty,
                  !hasCachedName(bundleID),
                  seenKeys.insert(bundleID.lowercased()).inserted
            else { continue }
            missing.append(bundleID)
        }
        return missing
    }

    /// Returns `[slotID: String]` only for slots whose `bundleID` matches a
    /// key in `resolvedNames` (exact trimmed key first, then deterministic
    /// case-insensitive fallback) with a non-empty, non-placeholder trimmed
    /// name that differs from `slot.appName`.
    public static func resolvedNameUpdates(
        currentSlots: [SlotNameState],
        resolvedNames: [String: String]
    ) -> [Int: String] {
        var updates: [Int: String] = [:]
        for current in currentSlots {
            guard let rawBundleID = current.bundleID else { continue }
            let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty,
                  let trimmedName = lookupNormalizedName(for: bundleID, in: resolvedNames),
                  trimmedName != current.appName
            else { continue }
            updates[current.slotID] = trimmedName
        }
        return updates
    }

    /// Returns `true` when `resolvedNames` contains at least one non-empty,
    /// non-placeholder display name whose trimmed bundle ID is not yet cached
    /// (`hasCachedName`, checked exact-first then case-insensitively against
    /// lowercased and sibling casings).
    public static func hasNewNormalizedName(
        in resolvedNames: [String: String],
        hasCachedName: (String) -> Bool
    ) -> Bool {
        var trimmedKeysByLower: [String: Set<String>] = [:]
        for rawKey in resolvedNames.keys {
            let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            trimmedKeysByLower[trimmed.lowercased(), default: []].insert(trimmed)
        }
        for (rawBundleID, rawName) in resolvedNames.sorted(by: { $0.key < $1.key }) {
            let key = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard normalizedDisplayName(rawName, for: key) != nil else { continue }
            let lower = key.lowercased()
            var alreadyCached = hasCachedName(key)
            if !alreadyCached, lower != key {
                alreadyCached = hasCachedName(lower)
            }
            if !alreadyCached, let siblings = trimmedKeysByLower[lower] {
                for sibling in siblings.sorted() where sibling != key && sibling != lower {
                    if hasCachedName(sibling) {
                        alreadyCached = true
                        break
                    }
                }
            }
            if !alreadyCached {
                return true
            }
        }
        return false
    }

    /// Returns `true` iff `mergeNormalizedNames(resolvedNames, into: &cache)`
    /// would mutate `cache` (case-insensitively checking exact trimmed key
    /// first, then deterministic case-insensitive fallback).
    public static func hasNewNormalizedName(
        in resolvedNames: [String: String],
        cachedNames: [String: String]
    ) -> Bool {
        for (rawBundleID, rawName) in resolvedNames {
            let key = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard normalizedDisplayName(rawName, for: key) != nil else { continue }
            if !hasCachedName(for: key, in: cachedNames) {
                return true
            }
        }
        return false
    }

    /// Merges valid, non-placeholder display names from `incoming` into `cache`,
    /// populating missing keys and upgrading any existing blank or raw-bundleID
    /// placeholder entries (removing stale case-variant placeholders) while
    /// preserving existing valid cached names without inserting duplicate
    /// case-variant keys.
    /// Returns `true` if `cache` was modified.
    @discardableResult
    public static func mergeNormalizedNames(
        _ incoming: [String: String],
        into cache: inout [String: String]
    ) -> Bool {
        var changed = false
        let orderedIncoming = incoming.sorted { lhs, rhs in
            let lhsTrimmed = lhs.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let rhsTrimmed = rhs.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if lhsTrimmed != rhsTrimmed {
                return lhsTrimmed < rhsTrimmed
            }
            let lhsExact = lhs.key == lhsTrimmed
            let rhsExact = rhs.key == rhsTrimmed
            if lhsExact != rhsExact {
                return lhsExact
            }
            return lhs.key < rhs.key
        }
        for (rawBundleID, rawName) in orderedIncoming {
            let key = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let validName = normalizedDisplayName(rawName, for: key) else { continue }
            guard lookupNormalizedName(for: key, in: cache) == nil else { continue }
            let staleKeys = cache.keys.filter { existingKey in
                let trimmedExisting = existingKey.trimmingCharacters(in: .whitespacesAndNewlines)
                return !trimmedExisting.isEmpty
                    && trimmedExisting.caseInsensitiveCompare(key) == .orderedSame
            }
            for staleKey in staleKeys {
                cache.removeValue(forKey: staleKey)
            }
            cache[key] = validName
            changed = true
        }
        return changed
    }
}
