import AppKit
import CoreGraphics
import os

/// Process-lifetime icon cache.
///
/// Maintains two tiers:
/// 1. `cache`: `NSImage` references from `NSWorkspace.icon(forFile:)` for
///    SwiftUI `Image(nsImage:)` consumers (wheel, settings, selection pill).
/// 2. `cgCache`: pre-rasterized 160×160 px premultiplied BGRA `CGImage`
///    bitmaps in native Metal pixel layout so the ALL honeycomb `Canvas`
///    blits 140+ icons at 120 Hz with zero main-thread ICNS decode or
///    resampling stalls.
///
/// Both caches use a lock-protected bounded LRU store instead of `NSCache`:
/// under macOS VM memory pressure (`WARN` / `CRITICAL`), `NSCache` (`libcache`)
/// can evict cost-bearing `CGImage` entries immediately on insertion, which
/// causes the 120 Hz ALL `Canvas` to thrash in a repeated decode loop and
/// flakes background-decode tests on loaded hosts.
public enum AppIconResolver {
    /// Pixel side length for pre-decoded honeycomb bitmaps (Retina 2× for 80pt icons).
    public static let bitmapPixelSide: Int = 160

    /// Lock-protected, deterministic LRU cache bounded by entry count and
    /// optional total cost. Uses `OSAllocatedUnfairLock` so priority
    /// inheritance protects `@MainActor` `.userInteractive` readers from
    /// `.utility` background decode writers.
    final class BoundedCache<Value>: @unchecked Sendable {
        private struct Entry {
            var value: Value
            var cost: Int
            var lastAccess: UInt64
        }

        private struct State {
            var entries: [String: Entry] = [:]
            var totalCost: Int = 0
            var clock: UInt64 = 0
            var epochCounter: UInt64 = 0
            var globalEpoch: UInt64 = 0
            var keyEpochs: [String: UInt64] = [:]
            var activeLoads: [String: Int] = [:]
        }

        let countLimit: Int
        let totalCostLimit: Int
        let maxKeyEpochs: Int
        private let lock = OSAllocatedUnfairLock(uncheckedState: State())

        init(countLimit: Int, totalCostLimit: Int = 0, maxKeyEpochs: Int? = nil) {
            let clampedCount = max(0, countLimit)
            self.countLimit = clampedCount
            self.totalCostLimit = max(0, totalCostLimit)
            if let maxKeyEpochs {
                self.maxKeyEpochs = max(1, maxKeyEpochs)
            } else {
                let (scaled, overflow) = clampedCount.multipliedReportingOverflow(by: 4)
                self.maxKeyEpochs = overflow ? Int.max : max(scaled, 256)
            }
        }

        private static func currentEpochLocked(forKey key: String, in state: State) -> UInt64 {
            max(state.globalEpoch, state.keyEpochs[key] ?? 0)
        }

        func epoch(forKey key: String) -> UInt64 {
            lock.withLockUnchecked { state in
                Self.currentEpochLocked(forKey: key, in: state)
            }
        }

        /// Register an in-flight load for `key` and return its current
        /// invalidation epoch. Pair every call with `endLoad(forKey:)`.
        func beginLoad(forKey key: String) -> UInt64 {
            lock.withLockUnchecked { state in
                state.activeLoads[key, default: 0] += 1
                return Self.currentEpochLocked(forKey: key, in: state)
            }
        }

        /// Release an in-flight load previously registered with
        /// `beginLoad(forKey:)`, removing the counter entry once it reaches 0.
        func endLoad(forKey key: String) {
            lock.withLockUnchecked { state in
                guard let count = state.activeLoads[key] else { return }
                if count <= 1 {
                    state.activeLoads.removeValue(forKey: key)
                } else {
                    state.activeLoads[key] = count - 1
                }
            }
        }

        private func advanceEpochLocked(forKey key: String, in state: inout State) {
            state.epochCounter &+= 1
            if state.keyEpochs[key] == nil && state.keyEpochs.count >= maxKeyEpochs {
                state.globalEpoch = state.epochCounter
                state.keyEpochs.removeAll(keepingCapacity: true)
            } else {
                state.keyEpochs[key] = state.epochCounter
            }
        }

        private static func saturatingAdd(_ lhs: Int, _ rhs: Int) -> Int {
            let (sum, overflow) = lhs.addingReportingOverflow(rhs)
            return overflow ? Int.max : sum
        }

        private static func subtractCost(_ cost: Int, from state: inout State) {
            if state.entries.isEmpty {
                state.totalCost = 0
            } else if state.totalCost == Int.max {
                state.totalCost = state.entries.values.reduce(0) { saturatingAdd($0, $1.cost) }
            } else {
                state.totalCost = max(0, state.totalCost - cost)
            }
        }

        func value(forKey key: String) -> Value? {
            lock.withLockUnchecked { state in
                guard let index = state.entries.index(forKey: key) else { return nil }
                state.clock &+= 1
                state.entries.values[index].lastAccess = state.clock
                return state.entries.values[index].value
            }
        }

        @discardableResult
        private func setValueLocked(
            _ value: Value,
            forKey key: String,
            clampedCost: Int,
            in state: inout State,
            displaced: inout [Value]
        ) -> Bool {
            state.clock &+= 1
            if let existing = state.entries.removeValue(forKey: key) {
                Self.subtractCost(existing.cost, from: &state)
                displaced.append(existing.value)
            }
            if totalCostLimit > 0, clampedCost > totalCostLimit {
                return false
            }
            evictForCostHeadroom(&state, incomingCost: clampedCost, evicted: &displaced)
            state.entries[key] = Entry(
                value: value,
                cost: clampedCost,
                lastAccess: state.clock
            )
            state.totalCost = Self.saturatingAdd(state.totalCost, clampedCost)
            evictIfNeeded(&state, keeping: key, evicted: &displaced)
            return true
        }

        func setValue(_ value: Value, forKey key: String, cost: Int = 0) {
            let clampedCost = max(0, cost)
            var displaced: [Value] = []
            lock.withLockUnchecked { state in
                _ = setValueLocked(
                    value,
                    forKey: key,
                    clampedCost: clampedCost,
                    in: &state,
                    displaced: &displaced
                )
            }
            withExtendedLifetime(displaced) {}
        }

        /// Write `value` for `key` only when `key`'s invalidation epoch still
        /// matches `expectedEpoch`. Returns `true` if `value` was stored.
        @discardableResult
        func setValue(
            _ value: Value,
            forKey key: String,
            cost: Int = 0,
            ifEpoch expectedEpoch: UInt64
        ) -> Bool {
            let clampedCost = max(0, cost)
            var displaced: [Value] = []
            let stored: Bool = lock.withLockUnchecked { state in
                guard Self.currentEpochLocked(forKey: key, in: state) == expectedEpoch else {
                    return false
                }
                return setValueLocked(
                    value,
                    forKey: key,
                    clampedCost: clampedCost,
                    in: &state,
                    displaced: &displaced
                )
            }
            withExtendedLifetime(displaced) {}
            return stored
        }

        private func setValueIfAbsentLocked(
            _ value: Value,
            forKey key: String,
            clampedCost: Int,
            in state: inout State,
            displaced: inout [Value]
        ) -> Bool {
            guard state.entries[key] == nil else { return false }
            if totalCostLimit > 0, clampedCost > totalCostLimit {
                return false
            }
            evictForCostHeadroom(&state, incomingCost: clampedCost, evicted: &displaced)
            state.clock &+= 1
            state.entries[key] = Entry(
                value: value,
                cost: clampedCost,
                lastAccess: state.clock
            )
            state.totalCost = Self.saturatingAdd(state.totalCost, clampedCost)
            evictIfNeeded(&state, keeping: key, evicted: &displaced)
            return true
        }

        /// Insert `value` only when `key` is not already cached. Keeps an
        /// existing `@MainActor` `NSImage` identity intact while still letting
        /// background pre-warm paths populate cold entries safely.
        func setValueIfAbsent(_ value: Value, forKey key: String, cost: Int = 0) {
            let clampedCost = max(0, cost)
            var displaced: [Value] = []
            lock.withLockUnchecked { state in
                _ = setValueIfAbsentLocked(
                    value,
                    forKey: key,
                    clampedCost: clampedCost,
                    in: &state,
                    displaced: &displaced
                )
            }
            withExtendedLifetime(displaced) {}
        }

        /// Insert `value` only when `key` is not already cached and its
        /// invalidation epoch still matches `expectedEpoch`. Returns `true`
        /// if `value` was inserted.
        @discardableResult
        func setValueIfAbsent(
            _ value: Value,
            forKey key: String,
            cost: Int = 0,
            ifEpoch expectedEpoch: UInt64
        ) -> Bool {
            let clampedCost = max(0, cost)
            var displaced: [Value] = []
            let inserted: Bool = lock.withLockUnchecked { state in
                guard Self.currentEpochLocked(forKey: key, in: state) == expectedEpoch else {
                    return false
                }
                return setValueIfAbsentLocked(
                    value,
                    forKey: key,
                    clampedCost: clampedCost,
                    in: &state,
                    displaced: &displaced
                )
            }
            withExtendedLifetime(displaced) {}
            return inserted
        }

        /// Atomically return the existing cached value for `key` (promoting it
        /// to MRU) or insert `candidate` and return it. Preserves reference
        /// identity across concurrent cold loads under a single lock acquisition.
        func getOrInsert(_ candidate: Value, forKey key: String, cost: Int = 0) -> Value {
            let clampedCost = max(0, cost)
            var displaced: [Value] = []
            let result: Value = lock.withLockUnchecked { state in
                if let index = state.entries.index(forKey: key) {
                    state.clock &+= 1
                    state.entries.values[index].lastAccess = state.clock
                    return state.entries.values[index].value
                }
                _ = setValueIfAbsentLocked(
                    candidate,
                    forKey: key,
                    clampedCost: clampedCost,
                    in: &state,
                    displaced: &displaced
                )
                return candidate
            }
            withExtendedLifetime(displaced) {}
            return result
        }

        /// Atomically return the existing cached value for `key` (promoting it
        /// to MRU), or — only when `key`'s invalidation epoch still matches
        /// `expectedEpoch` — insert `candidate` and return it. On an epoch
        /// mismatch with no cached entry, returns `candidate` without caching it.
        func getOrInsert(
            _ candidate: Value,
            forKey key: String,
            cost: Int = 0,
            ifEpoch expectedEpoch: UInt64
        ) -> Value {
            let clampedCost = max(0, cost)
            var displaced: [Value] = []
            let result: Value = lock.withLockUnchecked { state in
                if let index = state.entries.index(forKey: key) {
                    state.clock &+= 1
                    state.entries.values[index].lastAccess = state.clock
                    return state.entries.values[index].value
                }
                guard Self.currentEpochLocked(forKey: key, in: state) == expectedEpoch else {
                    return candidate
                }
                _ = setValueIfAbsentLocked(
                    candidate,
                    forKey: key,
                    clampedCost: clampedCost,
                    in: &state,
                    displaced: &displaced
                )
                return candidate
            }
            withExtendedLifetime(displaced) {}
            return result
        }

        /// Clear any cached negative/stale entry for `key` after a positive
        /// resolution without polluting `keyEpochs` on the healthy fast path.
        ///
        /// Advances `key`'s invalidation epoch only when an existing entry was
        /// evicted or more than `activeLoadThreshold` concurrent loads for `key`
        /// are still in flight (threshold `1` when the caller holds a `beginLoad`
        /// token, or `0` for callers without one).
        func clearPositive(forKey key: String, activeLoadThreshold: Int) {
            var removed: Value?
            lock.withLockUnchecked { state in
                let evicted: Bool
                if let existing = state.entries.removeValue(forKey: key) {
                    Self.subtractCost(existing.cost, from: &state)
                    removed = existing.value
                    evicted = true
                } else {
                    evicted = false
                }
                let hasOtherActiveLoad = (state.activeLoads[key] ?? 0) > activeLoadThreshold
                if evicted || hasOtherActiveLoad {
                    advanceEpochLocked(forKey: key, in: &state)
                }
            }
            withExtendedLifetime(removed) {}
        }

        func removeValue(forKey key: String) {
            var removed: Value?
            lock.withLockUnchecked { state in
                if let existing = state.entries.removeValue(forKey: key) {
                    Self.subtractCost(existing.cost, from: &state)
                    removed = existing.value
                }
                advanceEpochLocked(forKey: key, in: &state)
            }
            withExtendedLifetime(removed) {}
        }

        func removeAll() {
            var removed: [Value] = []
            lock.withLockUnchecked { state in
                removed = state.entries.values.map(\.value)
                state.entries.removeAll(keepingCapacity: false)
                state.totalCost = 0
                state.epochCounter &+= 1
                state.globalEpoch = state.epochCounter
                state.keyEpochs.removeAll(keepingCapacity: false)
            }
            withExtendedLifetime(removed) {}
        }

        var count: Int {
            lock.withLockUnchecked { $0.entries.count }
        }

        var totalCost: Int {
            lock.withLockUnchecked { $0.totalCost }
        }

        var trackedKeyEpochCount: Int {
            lock.withLockUnchecked { $0.keyEpochs.count }
        }

        var activeLoadCount: Int {
            lock.withLockUnchecked { $0.activeLoads.count }
        }

        /// Make room for `incomingCost` before adding it to `state.totalCost`
        /// so `state.totalCost + incomingCost` stays within `totalCostLimit`
        /// without overflowing even when `totalCostLimit == Int.max`.
        private func evictForCostHeadroom(
            _ state: inout State,
            incomingCost: Int,
            evicted: inout [Value]
        ) {
            guard totalCostLimit > 0 else { return }
            let headroomLimit = totalCostLimit - incomingCost
            while state.totalCost > headroomLimit {
                guard let victim = state.entries
                    .min(by: { $0.value.lastAccess < $1.value.lastAccess })
                else { break }
                if let removed = state.entries.removeValue(forKey: victim.key) {
                    Self.subtractCost(removed.cost, from: &state)
                    evicted.append(removed.value)
                }
            }
        }

        private func evictIfNeeded(
            _ state: inout State,
            keeping protectedKey: String,
            evicted: inout [Value]
        ) {
            while needsEviction(state) {
                guard let victim = state.entries
                    .lazy
                    .filter({ $0.key != protectedKey })
                    .min(by: { $0.value.lastAccess < $1.value.lastAccess })
                else { break }
                if let removed = state.entries.removeValue(forKey: victim.key) {
                    Self.subtractCost(removed.cost, from: &state)
                    evicted.append(removed.value)
                }
            }
        }

        private func needsEviction(_ state: State) -> Bool {
            if countLimit > 0, state.entries.count > countLimit {
                return true
            }
            if totalCostLimit > 0, state.totalCost > totalCostLimit {
                return true
            }
            return false
        }
    }

    private static let cache = BoundedCache<NSImage>(countLimit: 256)

    private static let cgCache = BoundedCache<CGImage>(
        countLimit: 256,
        totalCostLimit: 36 * 1024 * 1024 // ~36 MB ceiling
    )

    /// Bounded monotonic negative cache for unresolved bundle IDs so missing
    /// pinned/historical apps do not trigger repeated LaunchServices lookups
    /// on every render/refresh cycle. Stores monotonic expiration uptime.
    private static let missingCache = BoundedCache<TimeInterval>(countLimit: 256)

    /// Bounded LRU cache of localized app display names keyed by standardized
    /// file URL path so SwiftUI views and metadata loaders do not repeatedly
    /// parse `InfoPlist.loctable` / `Info.plist` from disk on every render.
    private static let nameCache = BoundedCache<String>(countLimit: 256)

    static let defaultMissingTTL: TimeInterval = 30.0

    private struct NegativeCacheConfig: Sendable {
        var ttl: TimeInterval = AppIconResolver.defaultMissingTTL
        var clock: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        var urlResolver: @Sendable (String) -> URL? = {
            AppIconResolver.liveApplicationURL(for: $0)
        }
    }

    private static let negativeConfigLock = OSAllocatedUnfairLock(initialState: NegativeCacheConfig())

    private static func trimmedBundleID(_ bundleID: String) -> String? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func cacheKey(forTrimmedBundleID trimmed: String) -> String {
        trimmed.lowercased()
    }

    private static func validatedExplicitURL(_ url: URL?) -> URL? {
        guard let url, url.isFileURL, FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        return url
    }

    private static func isMissingCached(_ key: String, now: TimeInterval) -> Bool {
        guard let expiresAt = missingCache.value(forKey: key) else { return false }
        guard expiresAt.isFinite else {
            missingCache.removeValue(forKey: key)
            return false
        }
        guard now.isFinite else { return false }
        if now < expiresAt {
            return true
        }
        missingCache.removeValue(forKey: key)
        return false
    }

    private static func resolveApplicationURL(
        forTrimmedBundleID trimmed: String,
        cacheKey key: String
    ) -> URL? {
        let (ttl, clock, resolver) = negativeConfigLock.withLock { config in
            (config.ttl, config.clock, config.urlResolver)
        }
        let now = clock()
        if isMissingCached(key, now: now) {
            return nil
        }
        let missingEpoch = missingCache.beginLoad(forKey: key)
        defer { missingCache.endLoad(forKey: key) }
        guard let url = resolver(trimmed) else {
            let expiresAt = now + ttl
            if ttl.isFinite, ttl > 0, now.isFinite, expiresAt.isFinite {
                missingCache.setValue(expiresAt, forKey: key, ifEpoch: missingEpoch)
            }
            return nil
        }
        missingCache.clearPositive(forKey: key, activeLoadThreshold: 1)
        return url
    }

    /// Pure helper that prefers an on-disk running instance's bundle URL
    /// over a LaunchServices lookup so relocated or unregistered running apps
    /// resolve cleanly without querying LaunchServices unnecessarily.
    internal static func resolvedApplicationURL(
        runningURL: URL?,
        workspaceURL: () -> URL?,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL? {
        if let runningURL, runningURL.isFileURL, fileExists(runningURL.path) {
            return runningURL
        }
        return workspaceURL()
    }

    /// Live, uncached application bundle URL lookup. Prefers a currently
    /// running instance's on-disk `bundleURL` before falling back to
    /// LaunchServices so relocated or unregistered running apps are still
    /// recognized. Does not consult or write `missingCache`.
    public static func liveApplicationURL(for bundleID: String) -> URL? {
        guard let trimmed = trimmedBundleID(bundleID) else { return nil }
        return resolvedApplicationURL(
            runningURL: NSRunningApplication.haloLiveInstance(forBundleID: trimmed)?.bundleURL,
            workspaceURL: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmed) }
        )
    }

    /// Resolve an application bundle URL through the shared bounded monotonic
    /// negative cache so name and icon lookups never redundantly storm
    /// LaunchServices XPC for uninstalled apps.
    public static func applicationURL(for bundleID: String) -> URL? {
        guard let trimmed = trimmedBundleID(bundleID) else { return nil }
        return resolveApplicationURL(
            forTrimmedBundleID: trimmed,
            cacheKey: cacheKey(forTrimmedBundleID: trimmed)
        )
    }

    /// Resolve an application bundle's human-facing display name from its
    /// localized and base Info.plist dictionaries, falling back to the bundle
    /// filename stem.
    ///
    /// Priority order (trimming `.whitespacesAndNewlines`, skipping blank or
    /// non-`String` values):
    /// 1. `localizedInfo["CFBundleDisplayName"]`
    /// 2. `localizedInfo["CFBundleName"]`
    /// 3. `info["CFBundleDisplayName"]`
    /// 4. `info["CFBundleName"]`
    /// 5. Trimmed `(bundleURL.lastPathComponent as NSString).deletingPathExtension`,
    ///    falling back to `bundleURL.lastPathComponent` if empty.
    nonisolated internal static func resolvedAppName(
        localizedInfo: [String: Any]?,
        info: [String: Any]?,
        bundleURL: URL
    ) -> String {
        let candidates: [Any?] = [
            localizedInfo?["CFBundleDisplayName"],
            localizedInfo?["CFBundleName"],
            info?["CFBundleDisplayName"],
            info?["CFBundleName"],
        ]
        for candidate in candidates {
            if let raw = candidate as? String {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        let stem = (bundleURL.lastPathComponent as NSString)
            .deletingPathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !stem.isEmpty {
            return stem
        }
        return bundleURL.lastPathComponent
    }

    /// Resolve the localized human-facing display name for an application
    /// bundle at `url`.
    ///
    /// Thread-safe (`nonisolated`) and backed by a bounded LRU cache keyed by
    /// standardized file URL path so SwiftUI view bodies and background
    /// metadata loaders avoid re-parsing `InfoPlist.loctable` / `Info.plist`
    /// on every render. Non-`.app`, non-file, or nonexistent URLs fall back
    /// cleanly to the filename stem without caching missing paths.
    nonisolated public static func localizedAppName(for url: URL) -> String {
        guard url.isFileURL, url.pathExtension.lowercased() == "app" else {
            return resolvedAppName(localizedInfo: nil, info: nil, bundleURL: url)
        }
        let standardizedURL = url.standardizedFileURL
        let cacheKey = standardizedURL.path
        if let cached = nameCache.value(forKey: cacheKey) {
            return cached
        }
        let nameEpoch = nameCache.epoch(forKey: cacheKey)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cacheKey, isDirectory: &isDirectory),
              isDirectory.boolValue,
              let bundle = Bundle(url: standardizedURL)
        else {
            return resolvedAppName(localizedInfo: nil, info: nil, bundleURL: standardizedURL)
        }
        let resolved = resolvedAppName(
            localizedInfo: bundle.localizedInfoDictionary,
            info: bundle.infoDictionary,
            bundleURL: standardizedURL
        )
        return nameCache.getOrInsert(resolved, forKey: cacheKey, ifEpoch: nameEpoch)
    }

    /// Clear cached localized app display names (for example on manual
    /// Diagnostics refresh after an app is updated in place).
    nonisolated public static func clearNameCache() {
        nameCache.removeAll()
    }

    /// Clear any cached negative lookup for `bundleID` (for example when an
    /// application launches or is newly installed).
    public static func invalidateMissing(for bundleID: String) {
        guard let trimmed = trimmedBundleID(bundleID) else { return }
        missingCache.removeValue(forKey: cacheKey(forTrimmedBundleID: trimmed))
    }

    /// Evict cached `NSImage`, pre-decoded `CGImage`, and negative lookup
    /// entries for `bundleID` so a reinstalled or updated application decodes
    /// its fresh icon instead of reusing stale bitmaps.
    public static func invalidateIcon(for bundleID: String) {
        guard let trimmed = trimmedBundleID(bundleID) else { return }
        let key = cacheKey(forTrimmedBundleID: trimmed)
        cache.removeValue(forKey: key)
        cgCache.removeValue(forKey: key)
        missingCache.removeValue(forKey: key)
    }

    /// Non-blocking `NSImage` cache lookup with zero LaunchServices or disk I/O.
    public static func cachedIcon(for bundleID: String) -> NSImage? {
        guard let trimmed = trimmedBundleID(bundleID) else { return nil }
        return cache.value(forKey: cacheKey(forTrimmedBundleID: trimmed))
    }

    public static func icon(for bundleID: String) -> NSImage? {
        guard let trimmed = trimmedBundleID(bundleID) else { return nil }
        let key = cacheKey(forTrimmedBundleID: trimmed)
        if let cached = cache.value(forKey: key) {
            return cached
        }
        let iconEpoch = cache.epoch(forKey: key)
        guard let url = resolveApplicationURL(forTrimmedBundleID: trimmed, cacheKey: key)
        else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        return cache.getOrInsert(image, forKey: key, ifEpoch: iconEpoch)
    }

    /// Return a pre-decoded fixed-resolution `CGImage` ready for zero-stall
    /// GPU drawing in `Canvas`. Falls back to synchronous rasterization on
    /// first access and caches the result.
    ///
    /// Safe off the main thread, and the ALL grid only calls it there
    /// (`GridState` decode batches): both tiers are lock-protected bounded
    /// caches; `NSWorkspace` URL and icon lookups are thread-safe; and
    /// `cgIcon` loads a thread-private `NSImage`, rasterizes it into a
    /// private `CGContext` (installing it only as the calling thread's
    /// `NSGraphicsContext`), and only publishes `loaded` into `cache` via
    /// epoch-checked `setValueIfAbsent` and `cg` into `cgCache` via
    /// epoch-checked `getOrInsert` after rasterization completes — avoiding
    /// both an `NSImage.copy()`, any cross-thread `_reps` race while SwiftUI
    /// views draw from `cache`, and stale writebacks across concurrent
    /// invalidations.
    public static func cgIcon(for bundleID: String, url: URL? = nil) -> CGImage? {
        guard let trimmed = trimmedBundleID(bundleID) else { return nil }
        let key = cacheKey(forTrimmedBundleID: trimmed)
        if let cached = cgCache.value(forKey: key) {
            return cached
        }
        let cgEpoch = cgCache.epoch(forKey: key)
        let iconEpoch = cache.epoch(forKey: key)
        let resolvedURL: URL
        if let explicitURL = validatedExplicitURL(url) {
            resolvedURL = explicitURL
        } else {
            guard let discoveredURL = resolveApplicationURL(
                forTrimmedBundleID: trimmed,
                cacheKey: key
            ) else { return nil }
            resolvedURL = discoveredURL
        }
        let loaded = NSWorkspace.shared.icon(forFile: resolvedURL.path)
        guard let cg = rasterize(loaded, pixelSide: bitmapPixelSide) else { return nil }
        let insertedIcon = cache.setValueIfAbsent(loaded, forKey: key, ifEpoch: iconEpoch)
        let result = cgCache.getOrInsert(
            cg,
            forKey: key,
            cost: bitmapPixelSide * bitmapPixelSide * 4,
            ifEpoch: cgEpoch
        )
        if insertedIcon || cgCache.epoch(forKey: key) == cgEpoch {
            missingCache.clearPositive(forKey: key, activeLoadThreshold: 0)
        }
        return result
    }

    /// Non-blocking cache lookup for rendering hot paths.
    public static func cachedCGIcon(for bundleID: String) -> CGImage? {
        guard let trimmed = trimmedBundleID(bundleID) else { return nil }
        return cgCache.value(forKey: cacheKey(forTrimmedBundleID: trimmed))
    }

    public static func frontmostIcon() -> NSImage? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let id = app.bundleIdentifier
        else { return nil }
        return icon(for: id)
    }

    /// Warm the `NSImage` cache off-main without rasterizing 160×160 `CGImage` bitmaps.
    public static func prefetchIcon(bundleID: String, url: URL? = nil) {
        guard let trimmed = trimmedBundleID(bundleID) else { return }
        let key = cacheKey(forTrimmedBundleID: trimmed)
        if cache.value(forKey: key) != nil { return }
        let iconEpoch = cache.epoch(forKey: key)
        let resolvedURL: URL
        if let explicitURL = validatedExplicitURL(url) {
            resolvedURL = explicitURL
        } else {
            guard let discoveredURL = resolveApplicationURL(
                forTrimmedBundleID: trimmed,
                cacheKey: key
            ) else { return }
            resolvedURL = discoveredURL
        }
        let loaded = NSWorkspace.shared.icon(forFile: resolvedURL.path)
        if cache.setValueIfAbsent(loaded, forKey: key, ifEpoch: iconEpoch) {
            missingCache.clearPositive(forKey: key, activeLoadThreshold: 0)
        }
    }

    /// Force-load and cache an `NSImage` + pre-decoded `CGImage`.
    public static func prefetch(bundleID: String, url: URL? = nil) {
        _ = cgIcon(for: bundleID, url: url)
    }

    /// Computes an aspect-ratio-preserving rect centered inside `bounds`.
    /// Falls back to `bounds` if either `contentSize` or `bounds` is non-finite
    /// or non-positive.
    internal static func aspectFittedRect(for contentSize: CGSize, in bounds: CGRect) -> CGRect {
        guard contentSize.width.isFinite, contentSize.height.isFinite,
              contentSize.width > 0, contentSize.height > 0,
              bounds.origin.x.isFinite, bounds.origin.y.isFinite,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0
        else {
            return bounds
        }
        let scale = min(bounds.width / contentSize.width, bounds.height / contentSize.height)
        guard scale.isFinite, scale > 0 else { return bounds }
        let w = contentSize.width * scale
        let h = contentSize.height * scale
        guard w.isFinite, h.isFinite, w > 0, h > 0 else { return bounds }
        return CGRect(
            x: bounds.minX + (bounds.width - w) / 2,
            y: bounds.minY + (bounds.height - h) / 2,
            width: w,
            height: h
        )
    }

    /// Rasterize an `NSImage` into a premultiplied BGRA sRGB `CGImage`
    /// matching Apple Silicon Metal's native texture format.
    internal static func rasterize(_ image: NSImage, pixelSide: Int) -> CGImage? {
        guard pixelSide > 0 else { return nil }
        let (bytesPerRow, overflow) = pixelSide.multipliedReportingOverflow(by: 4)
        guard !overflow else { return nil }
        let drawRect = CGRect(x: 0, y: 0, width: pixelSide, height: pixelSide)
        // Request the CGImage representation at an aspect-fitted size so
        // vector or drawing-handler NSImages do not stretch into a square.
        let proposedSize = aspectFittedRect(for: image.size, in: drawRect).size
        var rect = NSRect(origin: .zero, size: proposedSize)
        let sourceCG = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)

        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: pixelSide,
                height: pixelSide,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return sourceCG }

        ctx.interpolationQuality = .high
        if let sourceCG {
            // Preserve aspect ratio if an icon rep isn't strictly square.
            let fitted = aspectFittedRect(
                for: CGSize(width: sourceCG.width, height: sourceCG.height),
                in: drawRect
            )
            ctx.draw(sourceCG, in: fitted)
        } else {
            let prev = NSGraphicsContext.current
            defer { NSGraphicsContext.current = prev }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            let fitted = aspectFittedRect(for: image.size, in: drawRect)
            image.draw(in: fitted, from: .zero, operation: .copy, fraction: 1.0)
        }
        return ctx.makeImage()
    }

    /// Test seam.
    public static func _resetCacheForTests() {
        cache.removeAll()
        cgCache.removeAll()
        missingCache.removeAll()
        nameCache.removeAll()
        negativeConfigLock.withLock { $0 = NegativeCacheConfig() }
    }

    internal static func _setNegativeCacheForTests(
        ttl: TimeInterval = defaultMissingTTL,
        clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        urlResolver: @escaping @Sendable (String) -> URL? = {
            AppIconResolver.liveApplicationURL(for: $0)
        }
    ) {
        negativeConfigLock.withLock { config in
            config.ttl = ttl
            config.clock = clock
            config.urlResolver = urlResolver
        }
    }

    internal static func _isMissingCachedForTests(_ bundleID: String) -> Bool {
        guard let trimmed = trimmedBundleID(bundleID) else { return false }
        let clock = negativeConfigLock.withLock { $0.clock }
        return isMissingCached(cacheKey(forTrimmedBundleID: trimmed), now: clock())
    }

    internal static func _missingCacheCountLimit() -> Int { missingCache.countLimit }

    internal static func _missingCacheMaxKeyEpochsForTests() -> Int { missingCache.maxKeyEpochs }

    internal static func _missingCacheTrackedKeyEpochCountForTests() -> Int {
        missingCache.trackedKeyEpochCount
    }

    internal static func _missingCacheActiveLoadCountForTests() -> Int {
        missingCache.activeLoadCount
    }

    internal static func _nameCacheCountLimit() -> Int { nameCache.countLimit }

    internal static func _nameCacheCountForTests() -> Int { nameCache.count }

    public static func _cacheCountLimit() -> Int { cache.countLimit }
}
