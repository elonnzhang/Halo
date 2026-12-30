import Foundation

extension AppPreferences {
    // MARK: - Whitelist

    /// Bundle IDs of frontmost apps where Halo's triggers (chord +
    /// double-tap) are suppressed entirely. Edits dedupe in stable order
    /// so the UI's row order matches storage order.
    public var whitelistedBundleIDs: [String] {
        get {
            loadWhitelistCache().ordered
        }
        set {
            var seen: Set<String> = []
            let deduped = newValue.compactMap { raw -> String? in
                guard let trimmed = normalizedBundleID(raw), seen.insert(trimmed).inserted else {
                    return nil
                }
                return trimmed
            }
            let current = loadWhitelistCache()
            guard deduped != current.ordered else { return }
            objectWillChange.send()
            if let data = try? JSONEncoder().encode(deduped) {
                withInternalDefaultsWrite {
                    defaults.set(data, forKey: Keys.whitelist)
                }
                _whitelistDefaultsSnapshot = data
            } else {
                _whitelistDefaultsSnapshot = defaults.data(forKey: Keys.whitelist)
            }
            _whitelistCache = (ordered: deduped, set: Set(deduped.map { $0.lowercased() }))
        }
    }

    /// O(1) suppression check for the event-tap hot path. Frontmost may
    /// be `nil` during transitions (lockscreen, app launch); treat that
    /// as "not whitelisted" so we don't drop the trigger when the user
    /// is trying to recover focus.
    public func isHaloSuppressed(forFrontmost bundleID: String?) -> Bool {
        guard let bundleID, let trimmed = normalizedBundleID(bundleID) else { return false }
        return loadWhitelistCache().set.contains(trimmed.lowercased())
    }

    private func normalizedBundleID(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func loadWhitelistCache() -> (ordered: [String], set: Set<String>) {
        if let cached = _whitelistCache {
            return cached
        }
        var seen: Set<String> = []
        let rawData = defaults.data(forKey: Keys.whitelist)
        let ordered: [String]
        if let data = rawData,
           let arr = try? JSONDecoder().decode([String].self, from: data) {
            ordered = arr.compactMap { raw -> String? in
                guard let trimmed = normalizedBundleID(raw), seen.insert(trimmed).inserted else {
                    return nil
                }
                return trimmed
            }
        } else {
            ordered = []
        }
        let cache = (ordered: ordered, set: Set(ordered.map { $0.lowercased() }))
        _whitelistCache = cache
        _whitelistDefaultsSnapshot = rawData
        return cache
    }

    // MARK: - Action bindings (Action Ring layer 2)

    private func resolvedActionKey(for key: String, in map: [String: [HaloAction]]) -> String? {
        if map[key] != nil {
            return key
        }
        return map.keys.sorted().first { candidate in
            candidate.caseInsensitiveCompare(key) == .orderedSame
        }
    }

    /// JSON-encoded map of bundleID → ordered list of HaloAction. Stored as
    /// a single Data blob so the existing `objectWillChange` plumbing fires
    /// on any edit and so we don't pollute UserDefaults with one key per
    /// bundle. Cap-free at storage; the Action Arc shows the first
    /// `HaloAction.maxCustomChipsPerApp` entries.
    public func actions(forBundleID bundleID: String) -> [HaloAction] {
        guard let key = normalizedBundleID(bundleID) else { return [] }
        let map = loadActionMap()
        guard let resolvedKey = resolvedActionKey(for: key, in: map) else { return [] }
        return map[resolvedKey] ?? []
    }

    /// All bundleIDs that currently have at least one bound action.
    /// Used by Settings to list configured apps. Order is the JSON dictionary's
    /// iteration order (undefined), so callers sort however they need.
    public var actionBoundBundleIDs: [String] {
        Array(loadActionMap().keys)
    }

    /// Snapshot of every per-app custom action binding map (`bundleID` → actions).
    public var allActionBindings: [String: [HaloAction]] {
        loadActionMap()
    }

    public func setActions(_ actions: [HaloAction], forBundleID bundleID: String) {
        guard let key = normalizedBundleID(bundleID) else { return }
        let previous = loadActionMap()
        var next = previous
        if actions.isEmpty {
            next.removeValue(forKey: key)
        } else {
            next[key] = deduplicatedActionIDs(in: actions).actions
        }
        guard next != previous else { return }
        objectWillChange.send()
        saveActionMap(next)
    }

    /// Applies multiple per-bundle custom action updates in a single atomic write
    /// and a single `objectWillChange` notification. Blank bundle IDs are ignored;
    /// empty action arrays remove the bundle entry; exact canonical keys take
    /// precedence over padded duplicates. When no effective change results
    /// (including an empty dictionary or identical bindings), this is a no-op.
    public func setActionsBatch(_ bindings: [String: [HaloAction]]) {
        guard !bindings.isEmpty else { return }
        var canonicalByKey: [String: (actions: [HaloAction], isExactKey: Bool)] = [:]
        canonicalByKey.reserveCapacity(bindings.count)
        for rawBundleID in bindings.keys.sorted() {
            guard let key = normalizedBundleID(rawBundleID),
                  let list = bindings[rawBundleID]
            else { continue }
            let isExact = (rawBundleID == key)
            if let existing = canonicalByKey[key], existing.isExactKey && !isExact {
                continue
            }
            canonicalByKey[key] = (actions: list, isExactKey: isExact)
        }
        guard !canonicalByKey.isEmpty else { return }

        let previous = loadActionMap()
        var next = previous
        for key in canonicalByKey.keys.sorted() {
            guard let list = canonicalByKey[key]?.actions else { continue }
            if list.isEmpty {
                next.removeValue(forKey: key)
            } else {
                next[key] = deduplicatedActionIDs(in: list).actions
            }
        }
        guard next != previous else { return }

        objectWillChange.send()
        saveActionMap(next)
    }

    /// Convenience: replace the action matching `action.id`. Returns `true`
    /// when found and updated, or `false` without mutating when the action
    /// no longer exists.
    @discardableResult
    public func updateAction(_ action: HaloAction, forBundleID bundleID: String) -> Bool {
        guard let key = normalizedBundleID(bundleID) else { return false }
        let map = loadActionMap()
        let targetKey = resolvedActionKey(for: key, in: map) ?? key
        var current = map[targetKey] ?? []
        guard let index = current.firstIndex(where: { $0.id == action.id }) else { return false }
        current[index] = action
        setActions(current, forBundleID: targetKey)
        return true
    }

    /// Convenience: replace the action at `index`. No-op when out of bounds.
    public func updateAction(_ action: HaloAction, at index: Int, forBundleID bundleID: String) {
        guard let key = normalizedBundleID(bundleID) else { return }
        let map = loadActionMap()
        let targetKey = resolvedActionKey(for: key, in: map) ?? key
        var current = map[targetKey] ?? []
        guard current.indices.contains(index) else { return }
        current[index] = action
        setActions(current, forBundleID: targetKey)
    }

    public func removeAction(at index: Int, forBundleID bundleID: String) {
        guard let key = normalizedBundleID(bundleID) else { return }
        let map = loadActionMap()
        let targetKey = resolvedActionKey(for: key, in: map) ?? key
        var current = map[targetKey] ?? []
        guard current.indices.contains(index) else { return }
        current.remove(at: index)
        setActions(current, forBundleID: targetKey)
    }

    /// Moves the action at `sourceIndex` so it ends up at `destinationIndex`
    /// (the final position, unlike SwiftUI `onMove`'s insertion offset).
    /// The first three entries map to Action Arc keys `4`/`5`/`6`. No-op
    /// when either index is out of bounds or both are equal.
    public func moveAction(from sourceIndex: Int, to destinationIndex: Int, forBundleID bundleID: String) {
        guard let key = normalizedBundleID(bundleID) else { return }
        let map = loadActionMap()
        let targetKey = resolvedActionKey(for: key, in: map) ?? key
        var current = map[targetKey] ?? []
        guard sourceIndex != destinationIndex,
              current.indices.contains(sourceIndex),
              current.indices.contains(destinationIndex)
        else { return }
        let moved = current.remove(at: sourceIndex)
        current.insert(moved, at: destinationIndex)
        setActions(current, forBundleID: targetKey)
    }

    /// Appends `action` to the bundle's list. Returns false without writing
    /// when the bundle already has `HaloAction.maxCustomChipsPerApp`
    /// actions, so Settings cannot add chips the arc would never show.
    @discardableResult
    public func appendAction(_ action: HaloAction, forBundleID bundleID: String) -> Bool {
        guard let key = normalizedBundleID(bundleID) else { return false }
        let map = loadActionMap()
        let targetKey = resolvedActionKey(for: key, in: map) ?? key
        var current = map[targetKey] ?? []
        guard current.count < HaloAction.maxCustomChipsPerApp else { return false }
        current.append(action)
        setActions(current, forBundleID: targetKey)
        return true
    }

    /// Duplicate the action at `index` for `bundleID`, inserting the clone
    /// immediately after the original with a fresh `UUID`. Returns the newly
    /// created action, or `nil` when `index` is out of bounds or the app
    /// already has at least `maxCount` actions.
    @discardableResult
    public func duplicateAction(
        at index: Int,
        forBundleID bundleID: String,
        maxCount: Int = HaloAction.maxCustomChipsPerApp,
        copyLabel: (String) -> String = { "\($0) Copy" }
    ) -> HaloAction? {
        guard let key = normalizedBundleID(bundleID) else { return nil }
        let map = loadActionMap()
        let targetKey = resolvedActionKey(for: key, in: map) ?? key
        var current = map[targetKey] ?? []
        guard current.indices.contains(index), current.count < maxCount else { return nil }
        let original = current[index]
        let clone = HaloAction(
            id: UUID(),
            label: copyLabel(original.label),
            kind: original.kind,
            payload: original.payload,
            sfSymbol: original.sfSymbol
        )
        current.insert(clone, at: index + 1)
        setActions(current, forBundleID: targetKey)
        return clone
    }

    /// Re-inserts a previously removed `action` at `index` (clamped into
    /// `0...current.count`) when `bundleID` is non-empty, `action.id` is not
    /// already present, and the bundle currently has fewer than `capacity`
    /// actions. Returns `true` only when the action was inserted; emits zero
    /// `objectWillChange` notifications or writes on a no-op.
    @discardableResult
    public func restoreAction(
        _ action: HaloAction,
        at index: Int,
        forBundleID bundleID: String,
        capacity: Int = HaloAction.maxCustomChipsPerApp
    ) -> Bool {
        guard let key = normalizedBundleID(bundleID), capacity > 0 else { return false }
        let map = loadActionMap()
        let targetKey = resolvedActionKey(for: key, in: map) ?? key
        var current = map[targetKey] ?? []
        guard current.count < capacity,
              !current.contains(where: { $0.id == action.id })
        else { return false }
        let clampedIndex = max(0, min(index, current.count))
        current.insert(action, at: clampedIndex)
        setActions(current, forBundleID: targetKey)
        return true
    }

    /// Restores one or more previously removed `actions` for `bundleID` up to
    /// `capacity`, skipping any action whose `id` is already present (or
    /// repeated in `actions`). Returns `true` only when at least one action was
    /// inserted; emits zero `objectWillChange` notifications or writes on a
    /// no-op.
    @discardableResult
    public func restoreActions(
        _ actions: [HaloAction],
        forBundleID bundleID: String,
        capacity: Int = HaloAction.maxCustomChipsPerApp
    ) -> Bool {
        guard let key = normalizedBundleID(bundleID), !actions.isEmpty, capacity > 0 else { return false }
        let map = loadActionMap()
        let targetKey = resolvedActionKey(for: key, in: map) ?? key
        var current = map[targetKey] ?? []
        guard current.count < capacity else { return false }
        var existingIDs = Set(current.map(\.id))
        let initialCount = current.count
        for action in actions where current.count < capacity {
            if existingIDs.insert(action.id).inserted {
                current.append(action)
            }
        }
        guard current.count > initialCount else { return false }
        setActions(current, forBundleID: targetKey)
        return true
    }

    private func deduplicatedActionIDs(in actions: [HaloAction]) -> (actions: [HaloAction], didDeduplicate: Bool) {
        var seen: Set<UUID> = []
        seen.reserveCapacity(actions.count)
        var didDeduplicate = false
        let result = actions.map { action -> HaloAction in
            if seen.insert(action.id).inserted {
                return action
            }
            didDeduplicate = true
            var copy = action
            var freshID = UUID()
            while !seen.insert(freshID).inserted {
                freshID = UUID()
            }
            copy.id = freshID
            return copy
        }
        return (result, didDeduplicate)
    }

    private func loadActionMap() -> [String: [HaloAction]] {
        if let cached = _actionMapCache {
            return cached
        }
        let rawData = defaults.data(forKey: Keys.actionBindings)
        guard let data = rawData,
              let decoded = try? JSONDecoder().decode([String: [HaloAction]].self, from: data)
        else {
            _actionMapCache = [:]
            _actionMapDefaultsSnapshot = rawData
            return [:]
        }
        var normalized: [String: [HaloAction]] = [:]
        normalized.reserveCapacity(decoded.count)
        var didRepair = false
        for bundleID in ProfileTransfer.canonicalFirstKeys(in: decoded) {
            guard let list = decoded[bundleID] else { continue }
            guard let key = normalizedBundleID(bundleID) else {
                didRepair = true
                continue
            }
            if key != bundleID {
                didRepair = true
            }
            if list.isEmpty {
                didRepair = true
                continue
            }
            let merged = (normalized[key] ?? []) + list
            let deduped = deduplicatedActionIDs(in: merged)
            normalized[key] = deduped.actions
            if deduped.didDeduplicate {
                didRepair = true
            }
        }
        if didRepair {
            saveActionMap(normalized)
        } else {
            _actionMapCache = normalized
            _actionMapDefaultsSnapshot = rawData
        }
        return normalized
    }

    private func saveActionMap(_ map: [String: [HaloAction]]) {
        if map.isEmpty {
            withInternalDefaultsWrite {
                defaults.removeObject(forKey: Keys.actionBindings)
            }
            _actionMapCache = [:]
            _actionMapDefaultsSnapshot = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(map) {
            withInternalDefaultsWrite {
                defaults.set(data, forKey: Keys.actionBindings)
            }
            _actionMapCache = map
            _actionMapDefaultsSnapshot = data
        }
    }
}
