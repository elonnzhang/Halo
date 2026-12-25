import Foundation

extension AppPreferences {
    // MARK: - Whitelist

    /// Bundle IDs of frontmost apps where Halo's triggers (chord +
    /// double-tap) are suppressed entirely. Edits dedupe in stable order
    /// so the UI's row order matches storage order.
    public var whitelistedBundleIDs: [String] {
        get {
            guard let data = defaults.data(forKey: Keys.whitelist),
                  let arr = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return arr
        }
        set {
            objectWillChange.send()
            var seen: Set<String> = []
            let deduped = newValue.filter { seen.insert($0).inserted }
            if let data = try? JSONEncoder().encode(deduped) {
                defaults.set(data, forKey: Keys.whitelist)
            }
        }
    }

    /// O(1) suppression check for the event-tap hot path. Frontmost may
    /// be `nil` during transitions (lockscreen, app launch); treat that
    /// as "not whitelisted" so we don't drop the trigger when the user
    /// is trying to recover focus.
    public func isHaloSuppressed(forFrontmost bundleID: String?) -> Bool {
        guard let bundleID = bundleID else { return false }
        return whitelistedBundleIDs.contains(bundleID)
    }

    // MARK: - Action bindings (Action Ring layer 2)

    /// JSON-encoded map of bundleID → ordered list of HaloAction. Stored as
    /// a single Data blob so the existing `objectWillChange` plumbing fires
    /// on any edit and so we don't pollute UserDefaults with one key per
    /// bundle. Cap-free at storage; the Action Arc shows the first
    /// `HaloAction.maxCustomChipsPerApp` entries.
    public func actions(forBundleID bundleID: String) -> [HaloAction] {
        loadActionMap()[bundleID] ?? []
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
        objectWillChange.send()
        var map = loadActionMap()
        if actions.isEmpty {
            map.removeValue(forKey: bundleID)
        } else {
            map[bundleID] = actions
        }
        saveActionMap(map)
    }

    /// Convenience: replace the action at `index`. No-op when out of bounds.
    public func updateAction(_ action: HaloAction, at index: Int, forBundleID bundleID: String) {
        var current = actions(forBundleID: bundleID)
        guard current.indices.contains(index) else { return }
        current[index] = action
        setActions(current, forBundleID: bundleID)
    }

    public func removeAction(at index: Int, forBundleID bundleID: String) {
        var current = actions(forBundleID: bundleID)
        guard current.indices.contains(index) else { return }
        current.remove(at: index)
        setActions(current, forBundleID: bundleID)
    }

    /// Moves the action at `sourceIndex` so it ends up at `destinationIndex`
    /// (the final position, unlike SwiftUI `onMove`'s insertion offset).
    /// The first three entries map to Action Arc keys `4`/`5`/`6`. No-op
    /// when either index is out of bounds or both are equal.
    public func moveAction(from sourceIndex: Int, to destinationIndex: Int, forBundleID bundleID: String) {
        var current = actions(forBundleID: bundleID)
        guard sourceIndex != destinationIndex,
              current.indices.contains(sourceIndex),
              current.indices.contains(destinationIndex)
        else { return }
        let moved = current.remove(at: sourceIndex)
        current.insert(moved, at: destinationIndex)
        setActions(current, forBundleID: bundleID)
    }

    /// Appends `action` to the bundle's list. Returns false without writing
    /// when the bundle already has `HaloAction.maxCustomChipsPerApp`
    /// actions, so Settings cannot add chips the arc would never show.
    @discardableResult
    public func appendAction(_ action: HaloAction, forBundleID bundleID: String) -> Bool {
        var current = actions(forBundleID: bundleID)
        guard current.count < HaloAction.maxCustomChipsPerApp else { return false }
        current.append(action)
        setActions(current, forBundleID: bundleID)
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
        var current = actions(forBundleID: bundleID)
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
        setActions(current, forBundleID: bundleID)
        return clone
    }

    private func loadActionMap() -> [String: [HaloAction]] {
        if let cached = _actionMapCache {
            return cached
        }
        guard let data = defaults.data(forKey: Keys.actionBindings),
              let decoded = try? JSONDecoder().decode([String: [HaloAction]].self, from: data)
        else {
            _actionMapCache = [:]
            return [:]
        }
        _actionMapCache = decoded
        return decoded
    }

    private func saveActionMap(_ map: [String: [HaloAction]]) {
        if map.isEmpty {
            defaults.removeObject(forKey: Keys.actionBindings)
            _actionMapCache = [:]
            return
        }
        if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: Keys.actionBindings)
            _actionMapCache = map
        }
    }
}
