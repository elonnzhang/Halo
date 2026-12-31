import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import HaloCore

/// Source of truth for the ALL watchOS Launchpad honeycomb.
///
/// Owns:
/// - the catalogued list of installable apps (scanned once on first
///   activation, then reused across summons until invalidated);
/// - the set of currently running app bundle IDs (for subtle status dots);
/// - the fluid physics & viewport model (`lens`);
/// - fuzzy/acronym search filtering and selection state (`selectedBundleID`
///   for Return commit, `hoveredBundleID` for pointer lift + neighbor push);
/// - lazy cached identity color extraction for hovered/selected icons.
@MainActor
public final class GridState: ObservableObject {
    /// Lightweight snapshot of application directory modification timestamps
    /// used to detect app installs, removals, or updates without recursing
    /// into `.app` bundles.
    public struct CatalogFingerprint: Equatable, Sendable {
        public struct Entry: Equatable, Sendable {
            public let path: String
            public let exists: Bool
            public let modifiedAt: Date?

            public init(path: String, exists: Bool, modifiedAt: Date?) {
                self.path = path
                self.exists = exists
                self.modifiedAt = modifiedAt
            }
        }

        public let entries: [Entry]

        public init(entries: [Entry] = []) {
            self.entries = entries
        }
    }

    /// One installed app surfaced into the grid.
    public struct GridApp: Identifiable, Equatable, Sendable {
        public let bundleID: String
        /// Precomputed trimmed, lowercased lookup key for zero-allocation O(1)
        /// matching in 120 Hz rendering, filtering, and ordering paths.
        public let normalizedBundleIDKey: String?
        public let name: String
        public let url: URL
        public let rank: Int
        public let usageScore: Double

        public var id: String { bundleID }

        public init(bundleID: String, name: String, url: URL, rank: Int = Int.max, usageScore: Double = 0) {
            self.bundleID = bundleID
            self.normalizedBundleIDKey = GridState.normalizedBundleIDKey(bundleID)
            self.name = name
            self.url = url
            self.rank = rank
            self.usageScore = usageScore
        }
    }

    /// High-frequency hover, selection, and async-cache revision state isolated
    /// into its own `ObservableObject` (matching `lens`) so pointer sweeps and
    /// selection changes only re-evaluate `HoneycombLensCanvas`,
    /// `GridAtmosphereOverlay`, and `SelectionBadgeOverlay` — never
    /// `HoneycombGridView.body`, `backdrop`, or `topChrome` (`ProfileTabBar`).
    @MainActor
    public final class SelectionState: ObservableObject {
        @Published public var selectedBundleID: String?
        @Published public var hoveredBundleID: String?
        @Published public internal(set) var identityColorRevision: Int = 0
        @Published public internal(set) var iconCacheRevision: Int = 0

        public init() {}
    }

    public let selection = SelectionState()

    @Published public var apps: [GridApp] = [] {
        didSet {
            guard apps != oldValue else { return }
            rebuildAppIndexAndRunningCount()
            invalidateFilteredAppsCache()
        }
    }
    /// Normalizes a bundle identifier into a trimmed, lowercased lookup key,
    /// returning `nil` for empty or whitespace-only values.
    nonisolated public static func normalizedBundleIDKey(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed.lowercased()
    }

    /// Normalizes a sequence of bundle identifiers into a set of non-empty
    /// trimmed, lowercased lookup keys.
    nonisolated public static func normalizedBundleIDKeys<S: Sequence>(
        _ ids: S
    ) -> Set<String> where S.Element == String {
        var result: Set<String> = []
        result.reserveCapacity(ids.underestimatedCount)
        for raw in ids {
            if let key = normalizedBundleIDKey(raw) {
                result.insert(key)
            }
        }
        return result
    }

    /// O(1) bundle-ID lookup index kept strictly in sync with `apps`.
    public private(set) var appsByID: [String: GridApp] = [:]
    /// Case-insensitive O(1) fallback index keyed by `normalizedBundleIDKey`.
    private var appsByLowercasedID: [String: GridApp] = [:]
    /// Normalized lowercased keys of `runningBundleIDs` kept strictly in sync.
    internal private(set) var runningBundleIDKeys: Set<String> = []
    /// Cached count of catalogued apps in `apps` that are currently running.
    public private(set) var runningAppsCount: Int = 0

    /// O(1) lookup for a catalogued app by bundle identifier, checking exact
    /// match first and falling back to trimmed case-insensitive match.
    public func app(forBundleID id: String) -> GridApp? {
        if let exact = appsByID[id] {
            return exact
        }
        guard let key = Self.normalizedBundleIDKey(id) else { return nil }
        return appsByLowercasedID[key]
    }

    /// Case-insensitive, whitespace-trimmed check for whether `bundleID` is
    /// currently present in `runningBundleIDs`.
    public func isRunning(bundleID: String) -> Bool {
        guard !runningBundleIDKeys.isEmpty,
              let key = Self.normalizedBundleIDKey(bundleID)
        else { return false }
        return runningBundleIDKeys.contains(key)
    }

    /// Zero-allocation O(1) running check using `app.normalizedBundleIDKey`.
    public func isRunning(_ app: GridApp) -> Bool {
        guard !runningBundleIDKeys.isEmpty,
              let key = app.normalizedBundleIDKey
        else { return false }
        return runningBundleIDKeys.contains(key)
    }

    private var previousTopBundleIDBeforeRunningChange: String?
    private var suppressUnresolvedRunningDiscovery = false

    private func setRunningBundleIDsWithoutDiscovery(_ ids: Set<String>) {
        let wasSuppressed = suppressUnresolvedRunningDiscovery
        suppressUnresolvedRunningDiscovery = true
        defer { suppressUnresolvedRunningDiscovery = wasSuppressed }
        runningBundleIDs = ids
    }

    /// Regular apps currently running on macOS; refreshed on every ALL entry.
    @Published public var runningBundleIDs: Set<String> = [] {
        willSet {
            if runningOnlyFilter, hasActiveSearchQuery, newValue != runningBundleIDs {
                previousTopBundleIDBeforeRunningChange = filteredApps.first?.bundleID
            } else {
                previousTopBundleIDBeforeRunningChange = nil
            }
        }
        didSet {
            let previousTopID = previousTopBundleIDBeforeRunningChange
            previousTopBundleIDBeforeRunningChange = nil
            guard runningBundleIDs != oldValue else { return }
            runningBundleIDKeys = Self.normalizedBundleIDKeys(runningBundleIDs)
            recomputeRunningAppsCount()
            if runningOnlyFilter {
                invalidateFilteredAppsCache()
                reconcileFilterSelection(previousTopBundleID: previousTopID)
            }
            if !suppressUnresolvedRunningDiscovery,
               !isLoading,
               loadTask == nil,
               !apps.isEmpty,
               lastCatalogFingerprint != nil,
               hasUnresolvedRunningApps(runningBundleIDs, excludingBundleID: defaultExcludedBundleID)
            {
                scheduleBackgroundRefreshIfStale(forceRescan: true)
            }
        }
    }
    /// When true, restricts ALL to currently running apps only (`⌘L` or toggle pill).
    @Published public var runningOnlyFilter: Bool = false {
        didSet {
            guard runningOnlyFilter != oldValue else { return }
            invalidateFilteredAppsCache()
        }
    }
    /// Suppresses hover retargeting while the grid entry animation plays.
    public var pointerSelectionSuppressed = false
    /// Bundle ID actively selected (via pointer hover, keyboard navigation,
    /// search, or fallback to the centered app). `commitSelection()` reads this.
    public var selectedBundleID: String? {
        get { selection.selectedBundleID }
        set {
            guard selection.selectedBundleID != newValue else { return }
            selection.selectedBundleID = newValue
        }
    }
    /// Bundle ID specifically under the live pointer (drives hover lift and
    /// subtle neighbor repulsion). Cleared when moving off an icon, panning,
    /// zooming, or stepping with the keyboard.
    public var hoveredBundleID: String? {
        get { selection.hoveredBundleID }
        set {
            guard selection.hoveredBundleID != newValue else { return }
            selection.hoveredBundleID = newValue
        }
    }
    /// True while `loadApps()` is in flight on a background actor.
    @Published public var isLoading: Bool = false
    /// Live search input. Drives fuzzy/acronym filtering and the search bar.
    @Published public var searchQuery: String = "" {
        didSet {
            let trimmedNew = Self.trimmedSearchQuery(searchQuery)
            let trimmedOld = Self.trimmedSearchQuery(oldValue)
            guard trimmedNew != trimmedOld else { return }
            invalidateFilteredAppsCache()
        }
    }

    /// Trims surrounding whitespace/newlines from a search query so filtering,
    /// match summaries, and ALL empty-state routing treat whitespace-only input
    /// identically to an empty query.
    nonisolated public static func trimmedSearchQuery(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when `searchQuery` contains at least one non-whitespace character.
    public var hasActiveSearchQuery: Bool {
        !Self.trimmedSearchQuery(searchQuery).isEmpty
    }
    /// Set on commit so the view plays the watchOS zoom-to-launch transition
    /// during the panel fade, and prevents duplicate launches.
    @Published public var committingBundleID: String?
    /// Height of the macOS menu bar / notch band on the active display so
    /// the full-screen ALL panel covers the status bar seamlessly while
    /// keeping the top ProfileTabBar and search pill below it.
    @Published public var menuBarInset: CGFloat = 0

    /// Fluid pan & Digital Crown zoom model shared between view and monitors.
    public private(set) lazy var lens = HoneycombLensModel(state: self)

    /// Projected hit-test frames for currently visible cells in SwiftUI view
    /// coordinates (top-left origin, y-down). Plain (non-`@Published`) so
    /// layout updates never churn SwiftUI.
    public var cellFrames: [String: CGRect] = [:]

    /// Lazy cache of extracted dominant brand colors per bundle ID.
    /// Populated asynchronously off the main thread so sweeping the cursor
    /// across icons never hitches.
    private var identityColorCache: [String: IdentityColor?] = [:]
    private var identityColorInFlight: Set<String> = []
    nonisolated(unsafe) private var identityColorTasks: [String: Task<Void, Never>] = [:]
    private var identityColorTaskTokens: [String: UInt64] = [:]
    private var nextIdentityColorTaskToken: UInt64 = 0
    private var identityColorGeneration: UInt64 = 0
    /// Test seam allowing unit tests to inject a deterministic async identity
    /// color extractor instead of touching `AppIconResolver` / `DominantColorExtractor`.
    internal var identityColorExtractorOverride: (@Sendable (String) async -> (color: IdentityColor?, iconDecoded: Bool))?
    /// Test seam allowing unit tests to supply active-profile identity color
    /// overrides without mutating `AppPreferences.shared`.
    internal var identityOverridesProvider: () -> [String: IdentityColor] = {
        AppPreferences.shared.activeProfile.identityOverrides
    }
    internal var cachedIdentityColorCount: Int { identityColorCache.count }
    internal var inFlightIdentityColorCount: Int { identityColorInFlight.count }
    internal var activeIdentityColorTaskCount: Int { identityColorTasks.count }
    internal var currentIdentityColorGeneration: UInt64 { identityColorGeneration }
    /// Bumped whenever an async identity-color extraction completes so
    /// observing views (atmosphere / halo) refresh without blocking frames.
    public private(set) var identityColorRevision: Int {
        get { selection.identityColorRevision }
        set { selection.identityColorRevision = newValue }
    }
    /// Bumped as background CGImage icon prefetching finishes batches so the
    /// Canvas picks up newly decoded icons cleanly.
    public private(set) var iconCacheRevision: Int {
        get { selection.iconCacheRevision }
        set { selection.iconCacheRevision = newValue }
    }
    /// Monotonic revision bumped whenever `filteredApps` is invalidated
    /// (`apps`, `searchQuery`, `runningOnlyFilter`, or `runningBundleIDs`
    /// while `runningOnlyFilter` is active). Lets `HoneycombLensView` observe
    /// list changes without allocating or diffing `[String]` arrays per frame.
    @Published public private(set) var filteredAppsRevision: UInt64 = 0

    /// True while the ALL right-click context menu is up. Pauses pointer
    /// retargeting and keeps outside-click handling from cancelling ALL.
    @Published public var isContextMenuOpen: Bool = false
    /// `ProcessInfo.systemUptime` recorded when the ALL context menu closes.
    /// Click-outside monitors ignore clicks whose `event.timestamp` is at or
    /// before this instant so the click that dismisses `NSMenu.popUp` never
    /// also dismisses ALL Launchpad.
    public var contextMenuClosedAt: TimeInterval = 0
    /// Called on a secondary click over an icon with the target app and
    /// the click location in screen coordinates (Cocoa, y-up).
    public var onContextMenuRequest: ((GridApp, CGPoint) -> Void)?

    /// True while the pointer must not retarget selection.
    public var isPointerSelectionPaused: Bool {
        pointerSelectionSuppressed || isContextMenuOpen || lens.isMoving
    }

    /// Resolves an explicit identity color override for `bundleID`, checking
    /// exact trimmed key first and falling back deterministically to a
    /// case-insensitive trimmed match (via `ProfileTransfer.canonicalFirstKeys`).
    /// Returns `nil` for blank `bundleID`.
    nonisolated public static func resolvedIdentityOverride(
        for bundleID: String,
        in overrides: [String: IdentityColor]
    ) -> IdentityColor? {
        ProfileCardModel.resolvedIdentityOverride(for: bundleID, in: overrides)
    }

    /// Non-blocking identity color lookup for rendering hot paths.
    /// Returns user override or cached value immediately. On a cache miss it
    /// never decodes on the main actor: icon decode (when the BGRA bitmap is
    /// not cached yet) and color extraction run in a detached utility task,
    /// which bumps `identityColorRevision` once ready.
    public func identityColor(for bundleID: String) -> IdentityColor? {
        if let override = Self.resolvedIdentityOverride(for: bundleID, in: identityOverridesProvider()) {
            return override
        }
        if let cached = identityColorCache[bundleID] {
            return cached
        }
        guard identityColorInFlight.insert(bundleID).inserted else { return nil }
        let generation = identityColorGeneration
        nextIdentityColorTaskToken &+= 1
        let token = nextIdentityColorTaskToken
        identityColorTaskTokens[bundleID] = token
        let cachedIcon = AppIconResolver.cachedCGIcon(for: bundleID)
        let knownURL = app(forBundleID: bundleID)?.url
        let extractor = identityColorExtractorOverride
        let task = Task.detached(priority: .utility) { [weak self] in
            guard !Task.isCancelled else {
                await self?.cleanupCancelledIdentityColor(for: bundleID, generation: generation, token: token)
                return
            }
            let extracted: IdentityColor?
            let iconDecoded: Bool
            if let extractor {
                let result = await extractor(bundleID)
                guard !Task.isCancelled else {
                    await self?.cleanupCancelledIdentityColor(for: bundleID, generation: generation, token: token)
                    return
                }
                extracted = result.color
                iconDecoded = result.iconDecoded
            } else {
                guard !Task.isCancelled else {
                    await self?.cleanupCancelledIdentityColor(for: bundleID, generation: generation, token: token)
                    return
                }
                let icon = cachedIcon ?? AppIconResolver.cgIcon(for: bundleID, url: knownURL)
                guard !Task.isCancelled else {
                    await self?.cleanupCancelledIdentityColor(for: bundleID, generation: generation, token: token)
                    return
                }
                extracted = icon.flatMap { DominantColorExtractor().extract(from: $0) }
                iconDecoded = cachedIcon == nil && icon != nil
            }
            guard !Task.isCancelled else {
                await self?.cleanupCancelledIdentityColor(for: bundleID, generation: generation, token: token)
                return
            }
            await self?.finishIdentityColor(
                extracted,
                for: bundleID,
                iconDecoded: iconDecoded,
                generation: generation,
                token: token
            )
        }
        identityColorTasks[bundleID] = task
        return nil
    }

    private func cancelAllIdentityColorTasks(bumpGeneration: Bool) {
        for task in identityColorTasks.values {
            task.cancel()
        }
        identityColorTasks.removeAll()
        identityColorTaskTokens.removeAll()
        identityColorInFlight.removeAll()
        if bumpGeneration {
            identityColorGeneration &+= 1
        }
    }

    private func cancelIdentityColorTasks(for bundleIDs: Set<String>) {
        for bundleID in bundleIDs {
            if let task = identityColorTasks.removeValue(forKey: bundleID) {
                task.cancel()
            }
            identityColorTaskTokens.removeValue(forKey: bundleID)
            identityColorInFlight.remove(bundleID)
        }
    }

    private func cleanupCancelledIdentityColor(
        for bundleID: String,
        generation: UInt64,
        token: UInt64
    ) {
        guard generation == identityColorGeneration,
              identityColorTaskTokens[bundleID] == token
        else { return }
        identityColorTasks.removeValue(forKey: bundleID)
        identityColorTaskTokens.removeValue(forKey: bundleID)
        identityColorInFlight.remove(bundleID)
    }

    internal func finishIdentityColor(
        _ color: IdentityColor?,
        for bundleID: String,
        iconDecoded: Bool,
        generation: UInt64,
        token: UInt64? = nil
    ) {
        guard !Task.isCancelled, generation == identityColorGeneration else { return }
        if let token, identityColorTaskTokens[bundleID] != token { return }
        identityColorTasks.removeValue(forKey: bundleID)
        identityColorTaskTokens.removeValue(forKey: bundleID)
        identityColorInFlight.remove(bundleID)
        identityColorCache.updateValue(color, forKey: bundleID)
        identityColorRevision &+= 1
        if iconDecoded {
            iconCacheRevision &+= 1
        }
    }

    // MARK: - Off-main icon decoding

    private struct IconRequest: Sendable {
        let bundleID: String
        let url: URL?
    }

    /// Icons the Canvas asked for on a cache miss; drained before prefetch.
    private var urgentIconQueue: [IconRequest] = []
    /// Bundle IDs currently queued or decoding so duplicate frame requests coalesce.
    private var urgentIconInFlight: Set<String> = []
    /// Bundle IDs that failed to decode since the last forced scan; skipped on
    /// subsequent frames instead of retrying every VSync tick. Successfully
    /// decoded icons are removed from `urgentIconInFlight` on completion so a
    /// cache eviction can re-decode them cleanly.
    private var iconDecodeFailed: Set<String> = []
    /// Remaining usage-ordered warm-up requests from `scheduleGentleIconPrefetch`.
    private var prefetchIconQueue: [IconRequest] = []
    /// Requests currently executing in `iconDecodeTask` so cancelling an
    /// invalidated batch can re-queue surviving requests without stranding
    /// `urgentIconInFlight`.
    private var activeUrgentIconRequests: [IconRequest] = []
    private var activePrefetchIconRequests: [IconRequest] = []
    nonisolated(unsafe) private var iconDecodeTask: Task<Void, Never>?
    private var iconDecodeGeneration: UInt64 = 0
    nonisolated(unsafe) private var loadTask: Task<Void, Never>?
    nonisolated(unsafe) private var refreshIfStaleTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0
    private var lastCatalogFingerprint: CatalogFingerprint?
    private var lastCheckedRunningBundleIDs: Set<String> = []
    private var pendingForceRescan: Bool = false
    private var latestUsageRecords: [UsageRecord] = []
    /// Test seam allowing unit tests to inject a deterministic async scanner
    /// instead of touching the filesystem. Defaults to `Self.scanInstalledApps()`.
    internal var appScannerOverride: (@Sendable () async -> [GridApp])?
    /// Test seam allowing unit tests to inject a deterministic catalog
    /// modification fingerprint instead of touching the filesystem.
    internal var catalogFingerprintOverride: (@Sendable () -> CatalogFingerprint)?
    /// Test seam allowing unit tests to inject a deterministic async icon batch
    /// decoder instead of touching `AppIconResolver`.
    internal var iconBatchDecoderOverride: (@Sendable ([String]) async -> (decoded: Int, failed: [String]))?
    /// Optional test seam invoked before each icon batch executes with its
    /// `(bundleID, url)` pairs so tests can verify refreshed URLs.
    internal var iconBatchRequestObserver: (@Sendable ([(bundleID: String, url: URL?)]) -> Void)?
    /// Optional test seam overriding `Bundle.main.bundleIdentifier` for
    /// self-exclusion in unresolved running-app discovery.
    internal var excludedSelfBundleIDOverride: String?
    private var defaultExcludedBundleID: String? {
        excludedSelfBundleIDOverride ?? Bundle.main.bundleIdentifier
    }
    internal var isCheckingCatalogStaleness: Bool { refreshIfStaleTask != nil }
    static let iconDecodeBatchSize = 6

    /// Queue a background decode for an icon missing from
    /// `AppIconResolver`'s bitmap cache. Rendering paths call this instead of
    /// decoding synchronously; `iconCacheRevision` bumps once per decoded
    /// batch so the Canvas redraws with the new bitmaps.
    public func requestIconDecode(bundleID: String, url: URL?) {
        guard AppIconResolver.cachedCGIcon(for: bundleID) == nil,
              !iconDecodeFailed.contains(bundleID),
              urgentIconInFlight.insert(bundleID).inserted
        else { return }
        urgentIconQueue.append(IconRequest(bundleID: bundleID, url: url))
        startIconDecodeLoopIfNeeded()
    }

    /// Cancels any in-flight icon decode loop, advances the decode generation
    /// so stale completions are ignored, and clears all pending/failed queues.
    internal func cancelIconDecodeQueue() {
        iconDecodeGeneration &+= 1
        iconDecodeTask?.cancel()
        iconDecodeTask = nil
        activeUrgentIconRequests.removeAll()
        activePrefetchIconRequests.removeAll()
        urgentIconQueue.removeAll()
        prefetchIconQueue.removeAll()
        urgentIconInFlight.removeAll()
        iconDecodeFailed.removeAll()
    }

    /// True while queued or in-flight icon decodes remain. Test seam.
    var isDecodingIcons: Bool { iconDecodeTask != nil }
    var pendingUrgentIconCount: Int { urgentIconQueue.count }
    var pendingPrefetchIconCount: Int { prefetchIconQueue.count }
    var inFlightUrgentIconCount: Int { urgentIconInFlight.count }
    var failedIconDecodeCount: Int { iconDecodeFailed.count }

    private func nextIconBatch() -> (
        requests: [IconRequest],
        urgentRequests: [IconRequest],
        prefetchRequests: [IconRequest]
    ) {
        var batch: [IconRequest] = []
        var urgentRequests: [IconRequest] = []
        var prefetchRequests: [IconRequest] = []
        var urgentIDs: Set<String> = []
        var seenInBatch: Set<String> = []
        while batch.count < Self.iconDecodeBatchSize, !urgentIconQueue.isEmpty {
            let request = urgentIconQueue.removeFirst()
            if AppIconResolver.cachedCGIcon(for: request.bundleID) != nil
                || iconDecodeFailed.contains(request.bundleID)
                || !seenInBatch.insert(request.bundleID).inserted
            {
                if !urgentIDs.contains(request.bundleID) {
                    urgentIconInFlight.remove(request.bundleID)
                }
                continue
            }
            batch.append(request)
            urgentRequests.append(request)
            urgentIDs.insert(request.bundleID)
        }
        while batch.count < Self.iconDecodeBatchSize, !prefetchIconQueue.isEmpty {
            let request = prefetchIconQueue.removeFirst()
            guard AppIconResolver.cachedCGIcon(for: request.bundleID) == nil,
                  !iconDecodeFailed.contains(request.bundleID),
                  !urgentIconInFlight.contains(request.bundleID),
                  seenInBatch.insert(request.bundleID).inserted
            else { continue }
            batch.append(request)
            prefetchRequests.append(request)
        }
        return (batch, urgentRequests, prefetchRequests)
    }

    private func startIconDecodeLoopIfNeeded() {
        guard iconDecodeTask == nil else { return }
        let generation = iconDecodeGeneration
        iconDecodeTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let batch: (
                    requests: [IconRequest],
                    urgentRequests: [IconRequest],
                    prefetchRequests: [IconRequest]
                )
                let decoder: (@Sendable ([String]) async -> (decoded: Int, failed: [String]))?
                let observer: (@Sendable ([(bundleID: String, url: URL?)]) -> Void)?
                do {
                    guard let self, self.iconDecodeGeneration == generation else { return }
                    batch = self.nextIconBatch()
                    guard !batch.requests.isEmpty else {
                        self.activeUrgentIconRequests.removeAll()
                        self.activePrefetchIconRequests.removeAll()
                        self.iconDecodeTask = nil
                        return
                    }
                    self.activeUrgentIconRequests = batch.urgentRequests
                    self.activePrefetchIconRequests = batch.prefetchRequests
                    decoder = self.iconBatchDecoderOverride
                    observer = self.iconBatchRequestObserver
                }
                let requests = batch.requests
                let worker = Task.detached(priority: .utility) {
                    observer?(requests.map { ($0.bundleID, $0.url) })
                    if let decoder {
                        return await decoder(requests.map(\.bundleID))
                    }
                    return PerfSignpost.measure("GridState.decodeIconBatch") {
                        Self.decodeIcons(requests)
                    }
                }
                let result = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard let self, !Task.isCancelled, self.iconDecodeGeneration == generation else {
                    break
                }
                self.activeUrgentIconRequests.removeAll()
                self.activePrefetchIconRequests.removeAll()
                for request in batch.urgentRequests {
                    self.urgentIconInFlight.remove(request.bundleID)
                }
                for failedID in result.failed {
                    self.iconDecodeFailed.insert(failedID)
                }
                if result.decoded > 0 {
                    self.iconCacheRevision &+= 1
                }
            }
            if let self, self.iconDecodeGeneration == generation {
                self.activeUrgentIconRequests.removeAll()
                self.activePrefetchIconRequests.removeAll()
                self.iconDecodeTask = nil
            }
        }
    }

    nonisolated private static func decodeIcons(_ batch: [IconRequest]) -> (decoded: Int, failed: [String]) {
        var decoded = 0
        var failed: [String] = []
        for request in batch where AppIconResolver.cachedCGIcon(for: request.bundleID) == nil {
            if Task.isCancelled { break }
            if AppIconResolver.cgIcon(for: request.bundleID, url: request.url) != nil {
                decoded += 1
            } else {
                failed.append(request.bundleID)
            }
        }
        return (decoded, failed)
    }

    /// True only for lens-only test fixtures where `lens.sync(ids:)` was called
    /// directly without ever populating `apps` or modifying search/filter state.
    private var usesUnboundLensIDs: Bool {
        apps.isEmpty && filteredAppsRevision == 0 && !lens.ids.isEmpty
    }

    /// True when `bundleID` is present in the current `filteredApps` list.
    public func isFilteredApp(_ bundleID: String) -> Bool {
        if usesUnboundLensIDs {
            return lens.ids.contains(bundleID)
        }
        _ = filteredApps
        if let ids = filteredAppBundleIDsCache {
            return ids.contains(bundleID)
        }
        let ids = Set(filteredApps.map(\.bundleID))
        filteredAppBundleIDsCache = ids
        return ids.contains(bundleID)
    }

    /// True when `lens.ids` matches the current `filteredApps` list in order.
    /// Guards against trusting stale `lens.hitTest` or `lens.centredID` values
    /// in the window between a search/filter change (`filteredAppsRevision` bump)
    /// and `HoneycombLensView`'s next SwiftUI `syncModel` pass.
    public var isLensSyncedWithFilteredApps: Bool {
        if usesUnboundLensIDs {
            return true
        }
        let filtered = filteredApps
        guard lens.ids.count == filtered.count else { return false }
        for index in filtered.indices where lens.ids[index] != filtered[index].bundleID {
            return false
        }
        return true
    }

    /// Pure policy resolving the next `(hovered, selected)` bundle IDs for a
    /// hover poll or pointer-outside-panel update.
    ///
    /// - A non-nil `hitID` is accepted only when it is a member of `filteredApps`.
    /// - When `hitID` is `nil` (or rejected), `hovered` clears to `nil`:
    ///   - If selection was NOT owned by pointer hover (`previousHoveredID == nil`
    ///     or `previousHoveredID != currentSelectedID`), a currently valid
    ///     `currentSelectedID` is preserved so keyboard arrow and search
    ///     selection are never hijacked by blank-area, top-chrome, or
    ///     secondary-display mouse jitter.
    ///   - If pointer hover itself set `currentSelectedID`, moving off the icon
    ///     releases selection back to a valid `centredID` (or `firstFilteredID`).
    ///   - If `currentSelectedID` is `nil` or no longer in `filteredApps`,
    ///     selection falls back to a valid `centredID` (or `firstFilteredID`).
    nonisolated public static func resolveHoverSelection(
        hitID: String?,
        previousHoveredID: String?,
        currentSelectedID: String?,
        centredID: String?,
        firstFilteredID: String?,
        isMemberOfFilteredApps: (String) -> Bool
    ) -> (hovered: String?, selected: String?) {
        if let hitID, isMemberOfFilteredApps(hitID) {
            return (hovered: hitID, selected: hitID)
        }

        let validCurrentSelected: String? = currentSelectedID.flatMap {
            isMemberOfFilteredApps($0) ? $0 : nil
        }
        let validCentred: String? = centredID.flatMap {
            isMemberOfFilteredApps($0) ? $0 : nil
        }
        let fallback = validCentred ?? firstFilteredID

        let wasHoverDrivenSelection = previousHoveredID != nil && previousHoveredID == currentSelectedID
        if wasHoverDrivenSelection {
            return (hovered: nil, selected: fallback)
        }
        if let validCurrentSelected {
            return (hovered: nil, selected: validCurrentSelected)
        }
        return (hovered: nil, selected: fallback)
    }

    /// Called when the pointer moves outside the ALL panel (for example onto a
    /// secondary display). Clears hover while preserving keyboard/search
    /// selection and never trusting an unsynced `lens`.
    public func clearHoverFromOutsidePanel() {
        guard !isPointerSelectionPaused else { return }
        let centredID = isLensSyncedWithFilteredApps ? lens.centredID : nil
        let resolved = Self.resolveHoverSelection(
            hitID: nil,
            previousHoveredID: hoveredBundleID,
            currentSelectedID: selectedBundleID,
            centredID: centredID,
            firstFilteredID: filteredApps.first?.bundleID,
            isMemberOfFilteredApps: { self.isFilteredApp($0) }
        )
        if hoveredBundleID != resolved.hovered {
            hoveredBundleID = resolved.hovered
        }
        if selectedBundleID != resolved.selected {
            selectedBundleID = resolved.selected
        }
    }

    /// Resolve the hovered app using allocation-free geometry hit-testing
    /// (zero per-frame dictionary rebuilds).
    public func hoverSelect(at point: CGPoint, viewSize: CGSize, topSafeInset: CGFloat) {
        guard !isPointerSelectionPaused else { return }
        guard point.x.isFinite, point.y.isFinite,
              viewSize.width.isFinite, viewSize.height.isFinite,
              viewSize.width > 0, viewSize.height > 0,
              topSafeInset.isFinite
        else { return }
        let synced = isLensSyncedWithFilteredApps
        let hitID = synced
            ? lens.hitTest(viewPoint: point, viewSize: viewSize, topSafeInset: max(0, topSafeInset))
            : nil
        let centredID = synced ? lens.centredID : nil
        let resolved = Self.resolveHoverSelection(
            hitID: hitID,
            previousHoveredID: hoveredBundleID,
            currentSelectedID: selectedBundleID,
            centredID: centredID,
            firstFilteredID: filteredApps.first?.bundleID,
            isMemberOfFilteredApps: { self.isFilteredApp($0) }
        )
        if hoveredBundleID != resolved.hovered {
            hoveredBundleID = resolved.hovered
        }
        if selectedBundleID != resolved.selected {
            selectedBundleID = resolved.selected
        }
    }

    /// Resolve the hovered app from a cursor point (view coordinates) and
    /// update `hoveredBundleID` + `selectedBundleID`. When the cursor rests
    /// off any icon, `hoveredBundleID` clears; hover-driven selection falls
    /// back to the centered app while keyboard/search selection is preserved.
    public func hoverSelect(at point: CGPoint, iconSize: CGFloat) {
        guard !isPointerSelectionPaused else { return }
        guard point.x.isFinite, point.y.isFinite else { return }
        var best: (id: String, d: CGFloat)?
        for app in filteredApps {
            let id = app.bundleID
            guard let frame = cellFrames[id],
                  !frame.isNull, !frame.isInfinite, !frame.isEmpty,
                  frame.midX.isFinite, frame.midY.isFinite, frame.width.isFinite
            else { continue }
            let dx = frame.midX - point.x
            let dy = frame.midY - point.y
            let d = hypot(dx, dy)
            guard d.isFinite else { continue }
            if (frame.contains(point) || d < frame.width * 0.56), best == nil || d < best!.d {
                best = (id, d)
            }
        }
        let centredID = isLensSyncedWithFilteredApps ? lens.centredID : nil
        let resolved = Self.resolveHoverSelection(
            hitID: best?.id,
            previousHoveredID: hoveredBundleID,
            currentSelectedID: selectedBundleID,
            centredID: centredID,
            firstFilteredID: filteredApps.first?.bundleID,
            isMemberOfFilteredApps: { self.isFilteredApp($0) }
        )
        if hoveredBundleID != resolved.hovered {
            hoveredBundleID = resolved.hovered
        }
        if selectedBundleID != resolved.selected {
            selectedBundleID = resolved.selected
        }
    }

    // MARK: - Fuzzy / acronym / substring search

    private var filteredAppsCache: [GridApp]?
    private var filteredAppBundleIDsCache: Set<String>?
    private var filteredAppsCacheQuery: String?
    private var filteredAppsCacheRunningOnly: Bool?

    private func rebuildAppIndexAndRunningCount() {
        var index: [String: GridApp] = [:]
        index.reserveCapacity(apps.count)
        var lowercasedIndex: [String: GridApp] = [:]
        lowercasedIndex.reserveCapacity(apps.count)
        var runningCount = 0
        for app in apps {
            if index[app.bundleID] == nil {
                index[app.bundleID] = app
            }
            if let key = app.normalizedBundleIDKey {
                if lowercasedIndex[key] == nil {
                    lowercasedIndex[key] = app
                }
                if runningBundleIDKeys.contains(key) {
                    runningCount += 1
                }
            }
        }
        appsByID = index
        appsByLowercasedID = lowercasedIndex
        runningAppsCount = runningCount
    }

    private func recomputeRunningAppsCount() {
        guard !apps.isEmpty, !runningBundleIDKeys.isEmpty else {
            runningAppsCount = 0
            return
        }
        if appsByLowercasedID.count == apps.count && runningBundleIDKeys.count < apps.count {
            var count = 0
            for key in runningBundleIDKeys where appsByLowercasedID[key] != nil {
                count += 1
            }
            runningAppsCount = count
        } else {
            var count = 0
            for app in apps where isRunning(app) {
                count += 1
            }
            runningAppsCount = count
        }
    }

    /// Apps matching `runningOnlyFilter` and `searchQuery`, ranked by match
    /// quality (exact → prefix → word/CamelCase acronym → substring → fuzzy
    /// subsequence → bundleID) with existing usage order breaking ties.
    public var filteredApps: [GridApp] {
        let query = Self.trimmedSearchQuery(searchQuery)
        if filteredAppsCacheQuery == query,
           filteredAppsCacheRunningOnly == runningOnlyFilter,
           let cached = filteredAppsCache {
            return cached
        }
        let candidates: [GridApp] = runningOnlyFilter
            ? apps.filter { isRunning($0) }
            : apps
        guard !query.isEmpty else {
            filteredAppsCacheQuery = query
            filteredAppsCacheRunningOnly = runningOnlyFilter
            filteredAppsCache = candidates
            return candidates
        }
        var scored: [(app: GridApp, score: Int, order: Int)] = []
        scored.reserveCapacity(candidates.count)
        for (order, app) in candidates.enumerated() {
            if let score = Self.fuzzyScore(query: query, app: app) {
                scored.append((app, score, order))
            }
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.order < rhs.order
        }
        let filtered = scored.map(\.app)
        filteredAppsCacheQuery = query
        filteredAppsCacheRunningOnly = runningOnlyFilter
        filteredAppsCache = filtered
        return filtered
    }

    /// Search / filter hit count for the search pill: `(filteredApps.count, apps.count)`
    /// whenever a non-blank query or `runningOnlyFilter` is active, otherwise `nil`.
    public var searchMatchSummary: (matched: Int, total: Int)? {
        guard hasActiveSearchQuery || runningOnlyFilter else { return nil }
        return (filteredApps.count, apps.count)
    }

    /// Score how well `query` matches an app's `name` or `bundleID`.
    nonisolated private static func foldForSearch(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    nonisolated private static func foldedASCII(_ ch: Character) -> Character? {
        guard let ascii = ch.asciiValue else { return nil }
        if ascii >= 65 && ascii <= 90 {
            return Character(UnicodeScalar(ascii + 32))
        }
        return ch
    }

    /// Returns `nil` when there is no match. Higher scores rank closer to the
    /// honeycomb center.
    nonisolated public static func fuzzyScore(query: String, name: String, bundleID: String) -> Int? {
        let trimmed = Self.trimmedSearchQuery(query)
        guard !trimmed.isEmpty else { return 0 }

        let q = foldForSearch(trimmed)
        guard !q.isEmpty else { return nil }
        let lowerName = foldForSearch(name)
        let lowerID = foldForSearch(bundleID)

        // Tier 1: exact name match
        if lowerName == q { return 1200 }

        // Tier 2: prefix match on name (shorter excess ranks higher)
        if lowerName.hasPrefix(q) {
            return 950 - min(max(0, lowerName.count - q.count), 100)
        }

        // Tier 3: acronym / word-start & CamelCase initials match
        // e.g. "vsc" → "Visual Studio Code", "am" → "Activity Monitor"
        let initials = extractInitials(from: name)
        if !initials.isEmpty {
            if initials == q { return 860 }
            if initials.hasPrefix(q) {
                return 800 - min(max(0, initials.count - q.count), 50)
            }
        }

        // Tier 4: contiguous substring in app name
        if let range = lowerName.range(of: q) {
            let foldedName = foldedCharacters(from: name)
            if let bestScore = bestContiguousMatchScore(of: Array(q), in: foldedName) {
                return bestScore
            }
            let offset = lowerName.distance(from: lowerName.startIndex, to: range.lowerBound)
            let wordStartBonus = isWordBoundary(in: foldedName, atOffset: offset) ? 80 : 0
            return 640 + wordStartBonus - min(offset, 30) * 4
        }

        // Tier 5: ordered fuzzy subsequence in app name (compact + boundary-aware)
        let compactQ = q.filter { !$0.isWhitespace }
        if !compactQ.isEmpty, let subScore = subsequenceScore(needle: compactQ, haystack: name) {
            return 340 + subScore
        }

        // Tier 6: substring match in bundleID (e.g. "com.apple.dt.xcode")
        if let range = lowerID.range(of: q) {
            let offset = lowerID.distance(from: lowerID.startIndex, to: range.lowerBound)
            return 220 - min(offset, 50) * 2
        }

        return nil
    }

    /// Score a `GridApp` against `query`, matching both its displayed (possibly
    /// localized) `name` and — when different — its unlocalized `.app` bundle
    /// filename stem (with a slight tie-break penalty so primary display-name
    /// matches always win ties). This ensures localized macOS locales (e.g.
    /// `"计算器"` at `Calculator.app`, `"访达"` at `Finder.app`) respond to both
    /// localized and English queries without English prefix hits falling down
    /// to Tier 6 bundleID behind unrelated loose fuzzy matches.
    nonisolated public static func fuzzyScore(query: String, app: GridApp) -> Int? {
        let trimmed = Self.trimmedSearchQuery(query)
        guard !trimmed.isEmpty else { return 0 }

        let primary = fuzzyScore(query: trimmed, name: app.name, bundleID: app.bundleID)
        guard app.url.pathExtension.lowercased() == "app" else { return primary }

        let stem = (app.url.lastPathComponent as NSString)
            .deletingPathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty,
              stem.caseInsensitiveCompare(app.name) != .orderedSame,
              let altScore = fuzzyScore(query: trimmed, name: stem, bundleID: "")
        else {
            return primary
        }
        let adjustedAlt = max(1, altScore - 10)
        if let primary {
            return max(primary, adjustedAlt)
        }
        return adjustedAlt
    }

    /// Shared word-boundary predicate for both `extractInitials(from:)` and
    /// `foldedCharacters(from:)`, run on original (unfolded) character indices.
    /// Recognizes start-of-string, post-separator, CamelCase, acronym-to-word
    /// (e.g. `"VSCode"` → `'C'`, `"SQLPro"` → `'P'`), and digit↔letter
    /// transitions (e.g. `"1Password"` → `'P'`, `"iTerm2"` → `'2'`).
    nonisolated private static func isSearchWordBoundary(in chars: [Character], at index: Int) -> Bool {
        guard index > 0 else { return true }
        let prev = chars[index - 1]
        let ch = chars[index]
        let afterSeparator = !prev.isLetter && !prev.isNumber
        let camelBoundary = prev.isLowercase && ch.isUppercase
        let acronymToWord = prev.isUppercase && ch.isUppercase && index + 1 < chars.count && chars[index + 1].isLowercase
        let digitLetterBoundary = (prev.isNumber && ch.isLetter) || (prev.isLetter && ch.isNumber)
        return afterSeparator || camelBoundary || acronymToWord || digitLetterBoundary
    }

    /// Extract lowercase, diacritic-folded word-start, CamelCase, acronym-to-word,
    /// and digit↔letter boundary initials from an app name.
    nonisolated private static func extractInitials(from name: String) -> String {
        let chars = Array(name)
        var out = ""
        for i in chars.indices {
            let ch = chars[i]
            guard ch.isLetter || ch.isNumber else { continue }
            if isSearchWordBoundary(in: chars, at: i) {
                if let ascii = foldedASCII(ch) {
                    out.append(ascii)
                } else {
                    out.append(foldForSearch(String(ch)))
                }
            }
        }
        return out
    }

    private struct FoldedCharacter: Sendable {
        let char: Character
        let isWordBoundary: Bool
    }

    /// Fold `text` into search-normalized characters while preserving each
    /// character's original word/CamelCase/acronym/digit boundary flag.
    /// Multi-character expansions (e.g. `"ß"` → `"ss"`, `"ﬁ"` → `"fi"`,
    /// `"ﬃ"` → `"ffi"`) inherit the boundary flag only on their first
    /// expanded character.
    nonisolated private static func foldedCharacters(from text: String) -> [FoldedCharacter] {
        let origChars = Array(text)
        var result: [FoldedCharacter] = []
        result.reserveCapacity(origChars.count)

        for i in origChars.indices {
            let ch = origChars[i]
            let isBoundary = isSearchWordBoundary(in: origChars, at: i)

            if let ascii = foldedASCII(ch) {
                result.append(FoldedCharacter(char: ascii, isWordBoundary: isBoundary))
            } else {
                let folded = foldForSearch(String(ch))
                for (subIndex, foldedChar) in folded.enumerated() {
                    result.append(FoldedCharacter(
                        char: foldedChar,
                        isWordBoundary: subIndex == 0 && isBoundary
                    ))
                }
            }
        }
        return result
    }

    nonisolated private static func isWordBoundary(in foldedChars: [FoldedCharacter], atOffset offset: Int) -> Bool {
        guard offset > 0 else { return true }
        guard offset < foldedChars.count else { return false }
        return foldedChars[offset].isWordBoundary
    }

    /// Linear-time O(N + M) KMP scan over all contiguous occurrences of `needle`
    /// in `foldedChars`, returning the highest Tier 4 score (`[520, 720]`) so a
    /// later word-boundary occurrence beats an earlier mid-word substring.
    nonisolated private static func bestContiguousMatchScore(
        of needle: [Character],
        in foldedChars: [FoldedCharacter]
    ) -> Int? {
        let m = needle.count
        let n = foldedChars.count
        guard m > 0, m <= n else { return nil }

        var lps = Array(repeating: 0, count: m)
        var len = 0
        var i = 1
        while i < m {
            if needle[i] == needle[len] {
                len += 1
                lps[i] = len
                i += 1
            } else if len > 0 {
                len = lps[len - 1]
            } else {
                lps[i] = 0
                i += 1
            }
        }

        var hi = 0
        var ni = 0
        var bestScore: Int?
        while hi < n {
            if foldedChars[hi].char == needle[ni] {
                hi += 1
                ni += 1
                if ni == m {
                    let start = hi - m
                    let wordStartBonus = isWordBoundary(in: foldedChars, atOffset: start) ? 80 : 0
                    let score = 640 + wordStartBonus - min(start, 30) * 4
                    if let currentBest = bestScore {
                        if score > currentBest { bestScore = score }
                    } else {
                        bestScore = score
                    }
                    ni = lps[ni - 1]
                }
            } else if ni > 0 {
                ni = lps[ni - 1]
            } else {
                hi += 1
            }
        }
        return bestScore
    }

    /// Match `needle` (already folded and whitespace-stripped) as an ordered
    /// subsequence of `haystack`, rewarding consecutive runs, word boundaries,
    /// and tight spans. Runs an O(N) fast existence check first so non-matches
    /// return `nil` with zero DP allocations, then solves exact O(m × n)
    /// rolling-row DP for normal names (`m <= 32 && n <= 128`) with an O(N)
    /// greedy fallback for oversized synthetic strings.
    nonisolated private static func subsequenceScore(needle: String, haystack: String) -> Int? {
        let qChars = Array(needle)
        let foldedHaystack = foldedCharacters(from: haystack)
        let m = qChars.count
        let n = foldedHaystack.count
        guard m > 0, m <= n else { return nil }

        // O(N) zero-allocation subsequence existence check + greedy fallback score.
        var qi = 0
        var firstMatch = -1
        var lastMatch = -1
        var bonus = 0

        for hi in 0..<n {
            guard qi < m else { break }
            if foldedHaystack[hi].char == qChars[qi] {
                if firstMatch == -1 { firstMatch = hi }
                if lastMatch == hi - 1 {
                    bonus += 24 // consecutive letters
                }
                if hi == 0 {
                    bonus += 20
                } else if foldedHaystack[hi].isWordBoundary {
                    bonus += 28 // word or CamelCase start
                }
                lastMatch = hi
                qi += 1
            }
        }

        guard qi == m, firstMatch >= 0 else { return nil }

        // Tier 4's floor is 640 - 30 * 4 = 520, so cap Tier 5 (340 + subScore)
        // strictly below 520 (`340 + 179 = 519`).
        if m > 32 || n > 128 {
            let span = lastMatch - firstMatch + 1
            let gaps = max(0, span - m)
            return min(179, max(1, bonus - gaps * 6 - firstMatch * 2))
        }

        // Exact O(m × n) rolling 2-row DP maximizing:
        //   sum(posBonus[j_k]) + 24 * consecutiveCount - 6 * totalGaps - 2 * j_0
        let unreachable = Int.min
        var prev = Array(repeating: unreachable, count: n)
        var curr = Array(repeating: unreachable, count: n)

        let firstChar = qChars[0]
        for j in 0..<(n - m + 1) {
            if foldedHaystack[j].char == firstChar {
                let posBonus = j == 0 ? 20 : (foldedHaystack[j].isWordBoundary ? 28 : 0)
                prev[j] = posBonus - j * 2
            }
        }

        if m > 1 {
            for k in 1..<m {
                let target = qChars[k]
                let minJ = k
                let maxJ = n - (m - k)
                var bestGapTerm = unreachable

                for idx in 0..<n {
                    curr[idx] = unreachable
                }

                for j in minJ...maxJ {
                    if j >= 2 {
                        let p = j - 2
                        if prev[p] != unreachable {
                            let candidate = prev[p] + p * 6
                            if candidate > bestGapTerm {
                                bestGapTerm = candidate
                            }
                        }
                    }

                    guard foldedHaystack[j].char == target else { continue }
                    let posBonus = foldedHaystack[j].isWordBoundary ? 28 : 0
                    var best = unreachable

                    if prev[j - 1] != unreachable {
                        best = prev[j - 1] + 24 + posBonus
                    }
                    if bestGapTerm != unreachable {
                        let gapScore = bestGapTerm - (j - 1) * 6 + posBonus
                        if gapScore > best {
                            best = gapScore
                        }
                    }
                    curr[j] = best
                }

                swap(&prev, &curr)
            }
        }

        var rawBest = unreachable
        for j in (m - 1)..<n {
            if prev[j] > rawBest {
                rawBest = prev[j]
            }
        }
        guard rawBest != unreachable else { return nil }
        return min(179, max(1, rawBest))
    }

    private func invalidateFilteredAppsCache() {
        filteredAppsCache = nil
        filteredAppBundleIDsCache = nil
        filteredAppsCacheQuery = nil
        filteredAppsCacheRunningOnly = nil
        filteredAppsRevision &+= 1
    }

    // MARK: - Viewport geometry

    /// Top padding applied to `HoneycombGridView.topChrome`, shared with
    /// `viewportTopSafeInset(profilePillCount:menuBarInset:)` so auto-hidden
    /// menu bars and full-screen Spaces (`menuBarInset == 0`) never let the
    /// search bar protrude below the lens safe inset.
    nonisolated public static func topChromeTopPadding(menuBarInset: CGFloat) -> CGFloat {
        let safeMenuBarInset: CGFloat = menuBarInset.isFinite ? max(0, menuBarInset) : 0
        return max(18, safeMenuBarInset + 10)
    }

    /// Height reserved above the honeycomb viewport: the ProfileTabBar row
    /// (when more than one profile exists, including any extra height when
    /// `panelScale > 1.0`) or the search pill, plus the menu bar band the
    /// full-screen ALL panel covers. Matches the inset used by
    /// `HoneycombGridView`, `HaloGridWindow` hover hit-testing, and
    /// `GridModeController` cursor-anchored zoom.
    nonisolated public static func viewportTopSafeInset(
        profilePillCount: Int,
        menuBarInset: CGFloat,
        panelScale: CGFloat = 1.0
    ) -> CGFloat {
        let topPadding = topChromeTopPadding(menuBarInset: menuBarInset)
        guard profilePillCount > 1 else {
            return topPadding + 42
        }
        let safeScale = panelScale.isFinite ? min(max(panelScale, 0.5), 1.15) : 1.0
        let scaledTabBarExtra = ceil(48 * max(0, safeScale - 1.0))
        return topPadding + 78 + scaledTabBarExtra
    }

    /// Cursor offset from the honeycomb viewport centre in SwiftUI view
    /// coordinates (y-down), used as the zoom anchor. `mouse` and
    /// `panelFrame` are Cocoa screen coordinates (y-up). Returns `.zero` when
    /// the cursor is outside the panel or any input is non-finite / degenerate.
    nonisolated public static func cursorOffsetFromViewportCenter(
        mouse: CGPoint,
        panelFrame frame: CGRect,
        topSafeInset: CGFloat
    ) -> CGSize {
        guard topSafeInset.isFinite,
              RadialPanelFrame.containsInclusive(frame, point: mouse)
        else { return .zero }

        let safeInset = max(0, topSafeInset)
        let localX = mouse.x - frame.minX
        let localY = frame.maxY - mouse.y
        let centreX = frame.width / 2
        let centreY = safeInset + max(1, frame.height - safeInset) / 2
        let dx = localX - centreX
        let dy = localY - centreY
        guard dx.isFinite, dy.isFinite else { return .zero }
        return CGSize(width: dx, height: dy)
    }

    /// Whether a caller that just dispatched `NSRunningApplication.terminate()`
    /// may clear `runningBundleIDs` immediately instead of waiting for
    /// `NSWorkspace.didTerminateApplicationNotification`.
    ///
    /// `terminate()` returns `true` as soon as the Quit Apple Event is queued;
    /// apps with unsaved documents may stay running if the user cancels the
    /// prompt, or another `.regular` instance may remain alive. Only clear
    /// immediately when termination was accepted and zero unterminated
    /// instances remain.
    nonisolated public static func shouldClearRunningStateImmediately(
        terminateAccepted: Bool,
        remainingUnterminatedCount: Int
    ) -> Bool {
        terminateAccepted && remainingUnterminatedCount == 0
    }

    public init() {}

    deinit {
        loadTask?.cancel()
        refreshIfStaleTask?.cancel()
        iconDecodeTask?.cancel()
        for task in identityColorTasks.values {
            task.cancel()
        }
    }

    // MARK: - App loading & ordering

    /// Returns `true` when at least one non-empty running bundle ID (excluding
    /// `excludingBundleID`) is neither indexed in `appsByLowercasedID` nor
    /// already accounted for in `lastCheckedRunningBundleIDs`.
    internal func hasUnresolvedRunningApps(
        _ runningBundleIDs: Set<String>,
        excludingBundleID: String? = Bundle.main.bundleIdentifier
    ) -> Bool {
        let excludedKey = excludingBundleID.flatMap(Self.normalizedBundleIDKey)
        for rawID in runningBundleIDs {
            guard let key = Self.normalizedBundleIDKey(rawID) else { continue }
            if let excludedKey, key == excludedKey {
                continue
            }
            if appsByLowercasedID[key] == nil && !lastCheckedRunningBundleIDs.contains(key) {
                return true
            }
        }
        return false
    }

    public func loadApps(
        force: Bool = false,
        usageRecords: [UsageRecord] = [],
        runningBundleIDs: Set<String> = []
    ) {
        setRunningBundleIDsWithoutDiscovery(runningBundleIDs)
        self.latestUsageRecords = usageRecords
        if !force {
            if !apps.isEmpty {
                if !usageRecords.isEmpty
                    || !runningBundleIDs.isEmpty
                    || apps.contains(where: { $0.usageScore != 0 })
                {
                    applyUsageOrdering(records: usageRecords, runningBundleIDs: runningBundleIDs)
                }
                reconcileSearchSelection()
                let needsRunningDiscovery = hasUnresolvedRunningApps(
                    runningBundleIDs,
                    excludingBundleID: defaultExcludedBundleID
                )
                scheduleBackgroundRefreshIfStale(forceRescan: needsRunningDiscovery)
                return
            }
            if isLoading && loadTask != nil {
                // Coalesce overlapping non-forced loads onto the in-flight scan;
                // it will commit against the freshest `latestUsageRecords` and
                // `runningBundleIDs` once the scan finishes.
                return
            }
        } else {
            loadTask?.cancel()
            loadTask = nil
            lastCatalogFingerprint = nil
            lastCheckedRunningBundleIDs.removeAll()
            pendingForceRescan = false
            cancelIconDecodeQueue()
            cancelAllIdentityColorTasks(bumpGeneration: true)
            identityColorCache.removeAll()
            identityColorRevision &+= 1
        }

        refreshIfStaleTask?.cancel()
        refreshIfStaleTask = nil
        pendingForceRescan = false
        loadGeneration &+= 1
        let generation = loadGeneration
        isLoading = true
        urgentIconInFlight.removeAll()
        iconDecodeFailed.removeAll()
        resetViewport()

        let checkedRunning = Self.normalizedBundleIDKeys(runningBundleIDs)
        let scanner = appScannerOverride
        let fingerprintProvider = catalogFingerprintOverride
        loadTask = Task.detached(priority: .userInitiated) { [weak self] in
            // Capture the directory fingerprint BEFORE scanning so changes made
            // while the scan is running still trigger a refresh on next reopen.
            let scannedFingerprint: CatalogFingerprint
            if let fingerprintProvider {
                scannedFingerprint = fingerprintProvider()
            } else {
                scannedFingerprint = Self.catalogModificationFingerprint()
            }
            guard !Task.isCancelled else { return }
            let scanned: [GridApp]
            if let scanner {
                scanned = await scanner()
            } else {
                scanned = PerfSignpost.measure("GridState.scanInstalledApps") {
                    Self.scanInstalledApps()
                }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
                let ordered = Self.orderApps(
                    scanned,
                    usageRecords: self.latestUsageRecords,
                    runningBundleIDs: self.runningBundleIDs
                )
                self.lastCatalogFingerprint = scannedFingerprint
                self.lastCheckedRunningBundleIDs = checkedRunning
                self.apps = ordered
                self.isLoading = false
                self.loadTask = nil
                self.reconcileSearchSelection()
                self.iconCacheRevision &+= 1
                self.scheduleGentleIconPrefetch(ordered)
                if self.hasUnresolvedRunningApps(
                    self.runningBundleIDs,
                    excludingBundleID: self.defaultExcludedBundleID
                ) {
                    self.scheduleBackgroundRefreshIfStale(forceRescan: true)
                }
            }
        }
    }

    /// Deduplicated background staleness check run on warm ALL re-entry.
    /// Keeps the warm path 100% synchronous and non-blocking: rescans off
    /// `@MainActor` when watched application directory timestamps differ from
    /// the fingerprint captured on the last scan, or when `forceRescan` is
    /// requested to discover newly launched external running apps.
    private func scheduleBackgroundRefreshIfStale(forceRescan: Bool = false) {
        guard let previousFingerprint = lastCatalogFingerprint else { return }
        if refreshIfStaleTask != nil {
            if forceRescan {
                pendingForceRescan = true
            }
            return
        }

        let generation = loadGeneration
        let checkedRunning = Self.normalizedBundleIDKeys(runningBundleIDs)
        let scanner = appScannerOverride
        let fingerprintProvider = catalogFingerprintOverride
        refreshIfStaleTask = Task.detached(priority: .utility) { [weak self] in
            let currentFingerprint: CatalogFingerprint
            if let fingerprintProvider {
                currentFingerprint = fingerprintProvider()
            } else {
                currentFingerprint = Self.catalogModificationFingerprint()
            }
            guard !Task.isCancelled, forceRescan || currentFingerprint != previousFingerprint else {
                await MainActor.run { [weak self] in
                    guard let self, self.loadGeneration == generation else { return }
                    self.refreshIfStaleTask = nil
                    if self.pendingForceRescan {
                        self.pendingForceRescan = false
                        if self.hasUnresolvedRunningApps(
                            self.runningBundleIDs,
                            excludingBundleID: self.defaultExcludedBundleID
                        ) {
                            self.scheduleBackgroundRefreshIfStale(forceRescan: true)
                        }
                    }
                }
                return
            }

            let scanned: [GridApp]
            if let scanner {
                scanned = await scanner()
            } else {
                scanned = PerfSignpost.measure("GridState.scanInstalledApps") {
                    Self.scanInstalledApps()
                }
            }
            await MainActor.run { [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.refreshIfStaleTask = nil
                guard !Task.isCancelled else { return }
                self.applyBackgroundCatalogRefresh(
                    scanned,
                    fingerprint: currentFingerprint,
                    checkedRunningBundleIDs: checkedRunning
                )
                if self.pendingForceRescan {
                    self.pendingForceRescan = false
                    if self.hasUnresolvedRunningApps(
                        self.runningBundleIDs,
                        excludingBundleID: self.defaultExcludedBundleID
                    ) {
                        self.scheduleBackgroundRefreshIfStale(forceRescan: true)
                    }
                }
            }
        }
    }

    private func applyBackgroundCatalogRefresh(
        _ scanned: [GridApp],
        fingerprint: CatalogFingerprint,
        checkedRunningBundleIDs: Set<String>
    ) {
        let oldAppsByID = appsByID
        let oldIDs = Set(apps.map(\.bundleID))
        let newIDs = Set(scanned.map(\.bundleID))
        let addedIDs = newIDs.subtracting(oldIDs)
        let removedIDs = oldIDs.subtracting(newIDs)
        var updatedIDs: Set<String> = []
        for app in scanned {
            if let existing = oldAppsByID[app.bundleID],
               existing.url != app.url || existing.name != app.name
            {
                updatedIDs.insert(app.bundleID)
            }
        }

        let refreshedIDs = addedIDs.union(updatedIDs)
        let invalidatedIDs = removedIDs.union(refreshedIDs)
        if !invalidatedIDs.isEmpty {
            let cancelledUrgent = activeUrgentIconRequests
            let cancelledPrefetch = activePrefetchIconRequests
            iconDecodeGeneration &+= 1
            iconDecodeTask?.cancel()
            iconDecodeTask = nil
            activeUrgentIconRequests.removeAll()
            activePrefetchIconRequests.removeAll()

            for bundleID in invalidatedIDs {
                urgentIconInFlight.remove(bundleID)
            }
            urgentIconQueue.removeAll { invalidatedIDs.contains($0.bundleID) }
            prefetchIconQueue.removeAll { invalidatedIDs.contains($0.bundleID) }

            var queuedUrgentIDs = Set(urgentIconQueue.map(\.bundleID))
            var requeuedUrgent: [IconRequest] = []
            for request in cancelledUrgent where !invalidatedIDs.contains(request.bundleID) {
                if AppIconResolver.cachedCGIcon(for: request.bundleID) != nil
                    || iconDecodeFailed.contains(request.bundleID)
                {
                    urgentIconInFlight.remove(request.bundleID)
                    continue
                }
                if queuedUrgentIDs.insert(request.bundleID).inserted {
                    urgentIconInFlight.insert(request.bundleID)
                    requeuedUrgent.append(request)
                }
            }
            if !requeuedUrgent.isEmpty {
                urgentIconQueue.insert(contentsOf: requeuedUrgent, at: 0)
            }

            var queuedPrefetchIDs = Set(prefetchIconQueue.map(\.bundleID))
            var requeuedPrefetch: [IconRequest] = []
            for request in cancelledPrefetch where !invalidatedIDs.contains(request.bundleID) {
                guard AppIconResolver.cachedCGIcon(for: request.bundleID) == nil,
                      !iconDecodeFailed.contains(request.bundleID),
                      !urgentIconInFlight.contains(request.bundleID),
                      queuedPrefetchIDs.insert(request.bundleID).inserted
                else { continue }
                requeuedPrefetch.append(request)
            }
            if !requeuedPrefetch.isEmpty {
                prefetchIconQueue.insert(contentsOf: requeuedPrefetch, at: 0)
            }
        }

        var identityColorAffected = false
        for bundleID in invalidatedIDs {
            iconDecodeFailed.remove(bundleID)
            AppIconResolver.invalidateIcon(for: bundleID)
            if identityColorCache.removeValue(forKey: bundleID) != nil {
                identityColorAffected = true
            }
            if identityColorInFlight.contains(bundleID) {
                identityColorAffected = true
            }
            if selectedBundleID == bundleID || hoveredBundleID == bundleID {
                identityColorAffected = true
            }
        }
        if !updatedIDs.isEmpty {
            AppIconResolver.clearNameCache()
        }
        if !removedIDs.isEmpty || !updatedIDs.isEmpty {
            cancelAllIdentityColorTasks(bumpGeneration: true)
        } else if !addedIDs.isEmpty {
            cancelIdentityColorTasks(for: addedIDs)
        }
        if identityColorAffected {
            identityColorRevision &+= 1
        }

        lastCatalogFingerprint = fingerprint
        lastCheckedRunningBundleIDs = checkedRunningBundleIDs
        let ordered = Self.orderApps(
            scanned,
            usageRecords: latestUsageRecords,
            runningBundleIDs: runningBundleIDs
        )
        let orderChanged = ordered.map(\.bundleID) != apps.map(\.bundleID)
        let catalogChanged = !addedIDs.isEmpty || !removedIDs.isEmpty || !updatedIDs.isEmpty || orderChanged
        if catalogChanged {
            let previousTopID = filteredApps.first?.bundleID
            apps = ordered
            reconcileFilterSelection(previousTopBundleID: previousTopID)
            iconCacheRevision &+= 1
            let appsToPrefetch = ordered.filter { refreshedIDs.contains($0.bundleID) }
            if !appsToPrefetch.isEmpty {
                enqueueGentleIconPrefetch(appsToPrefetch)
            }
        }
        if !urgentIconQueue.isEmpty || !prefetchIconQueue.isEmpty {
            startIconDecodeLoopIfNeeded()
        }
    }

    /// Background warm-up called shortly after app launch so the very first
    /// entry into ALL already has its app list and top icons ready without
    /// ever contending with wheel summons.
    public func warmUpIfNeeded(usageRecords: [UsageRecord] = [], runningBundleIDs: Set<String> = []) {
        guard apps.isEmpty && !isLoading && loadTask == nil else { return }
        loadApps(force: false, usageRecords: usageRecords, runningBundleIDs: runningBundleIDs)
    }

    /// Pre-decode icons into `AppIconResolver`'s BGRA `CGImage` cache off the
    /// main actor, in small usage-ordered batches on a detached utility task.
    /// Canvas cache misses (`requestIconDecode`) jump ahead of this queue.
    private func scheduleGentleIconPrefetch(_ apps: [GridApp]) {
        prefetchIconQueue = apps.map { IconRequest(bundleID: $0.bundleID, url: $0.url) }
        guard !prefetchIconQueue.isEmpty else { return }
        startIconDecodeLoopIfNeeded()
    }

    private func enqueueGentleIconPrefetch(_ apps: [GridApp]) {
        guard !apps.isEmpty else { return }
        prefetchIconQueue.append(contentsOf: apps.map { IconRequest(bundleID: $0.bundleID, url: $0.url) })
        startIconDecodeLoopIfNeeded()
    }

    public func applyUsageOrdering(records: [UsageRecord], runningBundleIDs: Set<String> = []) {
        self.latestUsageRecords = records
        setRunningBundleIDsWithoutDiscovery(runningBundleIDs)
        let ordered = Self.orderApps(apps, usageRecords: records, runningBundleIDs: runningBundleIDs)
        if ordered != apps {
            apps = ordered
        }
    }

    nonisolated public static let defaultAdditionalAppURLs: [URL] = [
        URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
    ]

    nonisolated internal static func defaultSearchPaths() -> [URL] {
        let homeApps = FileManager.default
            .urls(for: .applicationDirectory, in: .userDomainMask)
            .first
        return [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            homeApps,
        ].compactMap { $0 }
    }

    nonisolated public static func catalogModificationFingerprint() -> CatalogFingerprint {
        catalogModificationFingerprint(
            in: defaultSearchPaths(),
            additionalAppURLs: defaultAdditionalAppURLs
        )
    }

    /// Fast, shallow modification fingerprint for watched application root
    /// directories, their depth-1 non-bundle subdirectories (such as `Utilities`),
    /// and any additional system app URLs (such as `Finder.app`). Never recurses
    /// into `.app` bundles, packages, or symlink loops.
    nonisolated public static func catalogModificationFingerprint(
        in directories: [URL],
        additionalAppURLs: [URL] = defaultAdditionalAppURLs
    ) -> CatalogFingerprint {
        var entriesByPath: [String: CatalogFingerprint.Entry] = [:]
        let fm = FileManager.default

        for directory in directories {
            let resolvedURL = directory.resolvingSymlinksInPath().standardizedFileURL
            let standardizedPath = resolvedURL.path
            let freshURL = URL(fileURLWithPath: standardizedPath)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: standardizedPath, isDirectory: &isDir), isDir.boolValue else {
                entriesByPath[standardizedPath] = CatalogFingerprint.Entry(
                    path: standardizedPath,
                    exists: false,
                    modifiedAt: nil
                )
                continue
            }

            let rootModifiedAt = (try? freshURL.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
            entriesByPath[standardizedPath] = CatalogFingerprint.Entry(
                path: standardizedPath,
                exists: true,
                modifiedAt: rootModifiedAt
            )

            // Depth-1 non-bundle subdirs only (e.g. Utilities); deeper nesting stays outside the fast stat boundary.
            let childURLs = (try? fm.contentsOfDirectory(
                at: freshURL,
                includingPropertiesForKeys: [
                    .isDirectoryKey,
                    .isPackageKey,
                    .isSymbolicLinkKey,
                    .contentTypeKey,
                    .contentModificationDateKey,
                ],
                options: [.skipsHiddenFiles]
            )) ?? []

            for child in childURLs {
                if child.pathExtension.lowercased() == "app" {
                    continue
                }
                guard let values = try? child.resourceValues(
                    forKeys: [
                        .isDirectoryKey,
                        .isPackageKey,
                        .isSymbolicLinkKey,
                        .contentTypeKey,
                        .contentModificationDateKey,
                    ]
                ),
                      values.isDirectory == true,
                      values.isPackage == false,
                      values.isSymbolicLink == false,
                      values.contentType?.conforms(to: .bundle) != true,
                      values.contentType?.conforms(to: .package) != true
                else { continue }

                let childPath = child.standardizedFileURL.path
                entriesByPath[childPath] = CatalogFingerprint.Entry(
                    path: childPath,
                    exists: true,
                    modifiedAt: values.contentModificationDate
                )
            }
        }

        for appURL in additionalAppURLs {
            let standardizedPath = appURL.standardizedFileURL.path
            let freshURL = URL(fileURLWithPath: standardizedPath)
            if fm.fileExists(atPath: standardizedPath) {
                let modifiedAt = (try? freshURL.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate
                entriesByPath[standardizedPath] = CatalogFingerprint.Entry(
                    path: standardizedPath,
                    exists: true,
                    modifiedAt: modifiedAt
                )
            } else {
                entriesByPath[standardizedPath] = CatalogFingerprint.Entry(
                    path: standardizedPath,
                    exists: false,
                    modifiedAt: nil
                )
            }
        }

        return CatalogFingerprint(
            entries: entriesByPath.values.sorted { $0.path < $1.path }
        )
    }

    /// Pure predicate that trims surrounding whitespace from `bundleID` and
    /// excludes `excludingBundleID` case-insensitively. Useful for events
    /// (such as `didTerminateApplicationNotification`) where the process is
    /// already terminated (`isTerminated == true` or `pid <= 0`).
    nonisolated public static func normalizedExternalBundleID(
        _ bundleID: String?,
        excludingBundleID: String? = Bundle.main.bundleIdentifier
    ) -> String? {
        guard let rawID = bundleID else { return nil }
        let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let excluded = excludingBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !excluded.isEmpty,
           trimmed.caseInsensitiveCompare(excluded) == .orderedSame
        {
            return nil
        }
        return trimmed
    }

    /// Pure predicate that normalizes a running application's bundle identifier
    /// when it represents a live, non-terminated `.regular` macOS application
    /// with a valid positive process identifier, excluding `excludingPID`
    /// (when positive) before falling back to case-insensitive `excludingBundleID`
    /// comparison after trimming surrounding whitespace.
    nonisolated public static func normalizedLiveRegularBundleID(
        bundleID: String?,
        activationPolicy: NSApplication.ActivationPolicy,
        isTerminated: Bool,
        processIdentifier: pid_t,
        excludingBundleID: String? = Bundle.main.bundleIdentifier,
        excludingPID: pid_t? = ProcessInfo.processInfo.processIdentifier
    ) -> String? {
        guard !isTerminated,
              activationPolicy == .regular,
              processIdentifier > 0
        else { return nil }
        if let selfPID = excludingPID, selfPID > 0, processIdentifier == selfPID {
            return nil
        }
        return normalizedExternalBundleID(bundleID, excludingBundleID: excludingBundleID)
    }

    /// Convenience wrapper extracting live `.regular` app identity from an
    /// `NSRunningApplication`.
    nonisolated public static func normalizedLiveRegularBundleID(
        _ app: NSRunningApplication,
        excludingBundleID: String? = Bundle.main.bundleIdentifier,
        excludingPID: pid_t? = ProcessInfo.processInfo.processIdentifier
    ) -> String? {
        normalizedLiveRegularBundleID(
            bundleID: app.bundleIdentifier,
            activationPolicy: app.activationPolicy,
            isTerminated: app.isTerminated,
            processIdentifier: app.processIdentifier,
            excludingBundleID: excludingBundleID,
            excludingPID: excludingPID
        )
    }

    /// Returns `true` when `app` is a live, non-terminated `.regular` macOS app
    /// with a positive PID and non-empty bundle identifier other than
    /// `excludingPID` / `excludingBundleID`.
    nonisolated public static func isLiveRegularRunningApp(
        _ app: NSRunningApplication,
        excludingBundleID: String? = Bundle.main.bundleIdentifier,
        excludingPID: pid_t? = ProcessInfo.processInfo.processIdentifier
    ) -> Bool {
        normalizedLiveRegularBundleID(
            app,
            excludingBundleID: excludingBundleID,
            excludingPID: excludingPID
        ) != nil
    }

    /// Returns normalized bundle identifiers for all live, non-terminated
    /// `.regular` macOS apps in `apps` (excluding `excludingPID`,
    /// `excludingBundleID`, and any bundle identifier present in `blocklist`).
    nonisolated public static func liveRegularRunningBundleIDs(
        from apps: [NSRunningApplication] = NSWorkspace.shared.runningApplications,
        excludingBundleID: String? = Bundle.main.bundleIdentifier,
        excludingPID: pid_t? = ProcessInfo.processInfo.processIdentifier,
        blocklist: Set<String> = []
    ) -> Set<String> {
        let blocklistKeys = normalizedBundleIDKeys(blocklist)
        var result: Set<String> = []
        result.reserveCapacity(apps.count)
        for app in apps {
            if let bundleID = normalizedLiveRegularBundleID(
                app,
                excludingBundleID: excludingBundleID,
                excludingPID: excludingPID
            ), let key = normalizedBundleIDKey(bundleID), !blocklistKeys.contains(key) {
                result.insert(bundleID)
            }
        }
        return result
    }

    /// Returns bundle URLs for currently running, non-terminated `.regular`
    /// macOS apps (excluding `excludingPID` and `excludingBundleID`) whose
    /// `.app` bundle exists on disk. Deduplicated case-insensitively by bundle
    /// identifier (keeping first) and sorted deterministically by
    /// `(bundleID.lowercased(), url.path)`.
    nonisolated internal static func runningRegularAppURLs(
        excludingBundleID: String? = Bundle.main.bundleIdentifier,
        excludingPID: pid_t? = ProcessInfo.processInfo.processIdentifier
    ) -> [URL] {
        let fm = FileManager.default
        var seen: Set<String> = []
        var pairs: [(normalizedKey: String, url: URL)] = []

        for app in NSWorkspace.shared.runningApplications {
            guard let bundleID = normalizedLiveRegularBundleID(
                bundleID: app.bundleIdentifier,
                activationPolicy: app.activationPolicy,
                isTerminated: app.isTerminated,
                processIdentifier: app.processIdentifier,
                excludingBundleID: excludingBundleID,
                excludingPID: excludingPID
            ) else { continue }
            guard let url = app.bundleURL,
                  url.isFileURL,
                  url.pathExtension.lowercased() == "app",
                  fm.fileExists(atPath: url.path)
            else { continue }
            let normalizedKey = bundleID.lowercased()
            guard seen.insert(normalizedKey).inserted else { continue }
            pairs.append((normalizedKey, url))
        }

        pairs.sort { lhs, rhs in
            if lhs.normalizedKey != rhs.normalizedKey { return lhs.normalizedKey < rhs.normalizedKey }
            return lhs.url.path(percentEncoded: false) < rhs.url.path(percentEncoded: false)
        }
        return pairs.map(\.url)
    }

    nonisolated public static func scanInstalledApps() -> [GridApp] {
        return scanInstalledApps(
            in: defaultSearchPaths(),
            additionalAppURLs: defaultAdditionalAppURLs + runningRegularAppURLs()
        )
    }

    nonisolated internal static func scanInstalledApps(
        in searchPaths: [URL],
        additionalAppURLs: [URL] = [],
        excludingBundleID: String? = Bundle.main.bundleIdentifier
    ) -> [GridApp] {
        var seen: Set<String> = []
        if let excluded = excludingBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !excluded.isEmpty {
            seen.insert(excluded.lowercased())
        }
        var out: [GridApp] = []

        for root in searchPaths {
            collect(in: root, depth: 0, seen: &seen, into: &out)
        }
        for appURL in additionalAppURLs {
            collectApp(at: appURL, seen: &seen, into: &out)
        }
        return out.sorted {
            let nameOrder = $0.name.localizedCaseInsensitiveCompare($1.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return $0.bundleID < $1.bundleID
        }
    }

    /// Resolve an app bundle's human-facing display name, preferring localized
    /// InfoPlist entries (`InfoPlist.loctable` / `*.lproj/InfoPlist.strings`)
    /// before falling back to unlocalized `Info.plist` keys and finally the
    /// `.app` filename stem.
    nonisolated internal static func resolvedAppDisplayName(
        localizedInfo: [String: Any]?,
        info: [String: Any]?,
        bundleURL: URL
    ) -> String {
        AppIconResolver.resolvedAppName(
            localizedInfo: localizedInfo,
            info: info,
            bundleURL: bundleURL
        )
    }

    nonisolated public static func orderApps(
        _ apps: [GridApp],
        usageRecords: [UsageRecord],
        runningBundleIDs: Set<String> = []
    ) -> [GridApp] {
        guard !apps.isEmpty else { return [] }
        let activeUsage = HaloEngine.canonicalise(usageRecords.filter { $0.activations > 0 })
        var usageByKey: [String: UsageRecord] = [:]
        usageByKey.reserveCapacity(activeUsage.count)
        for record in activeUsage {
            if let key = normalizedBundleIDKey(record.app.bundleID) {
                usageByKey[key] = record
            }
        }
        let runningKeys = normalizedBundleIDKeys(runningBundleIDs)
        let now = Date()
        let scored = apps.map { app -> (GridApp, Double) in
            let appKey = app.normalizedBundleIDKey
            let runningBonus = appKey.map(runningKeys.contains) == true ? 1.35 : 0
            guard let appKey, let usage = usageByKey[appKey] else { return (app, runningBonus) }
            guard usage.lastUsed.timeIntervalSinceReferenceDate.isFinite else {
                return (app, runningBonus)
            }
            let ageHours = max(0, now.timeIntervalSince(usage.lastUsed) / 3600)
            guard ageHours.isFinite else { return (app, runningBonus) }
            let recency = 1 / (1 + ageHours / 24)
            let frequency = log(Double(max(0, usage.activations)) + 1)
            let score = recency * 3 + frequency + runningBonus
            return (app, score.isFinite ? score : runningBonus)
        }
        let sorted = scored.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            let nameOrder = lhs.0.name.localizedCaseInsensitiveCompare(rhs.0.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.0.bundleID < rhs.0.bundleID
        }
        return sorted.enumerated().map { rank, pair in
            GridApp(
                bundleID: pair.0.bundleID,
                name: pair.0.name,
                url: pair.0.url,
                rank: rank,
                usageScore: pair.1
            )
        }
    }

    nonisolated private static func collectApp(
        at url: URL,
        seen: inout Set<String>,
        into out: inout [GridApp]
    ) {
        guard url.isFileURL, url.pathExtension.lowercased() == "app" else { return }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue,
              let bundle = Bundle(url: url),
              let bid = bundle.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bid.isEmpty
        else { return }
        let normalizedKey = bid.lowercased()
        guard seen.insert(normalizedKey).inserted else { return }
        let display = resolvedAppDisplayName(
            localizedInfo: bundle.localizedInfoDictionary,
            info: bundle.infoDictionary,
            bundleURL: url
        )
        out.append(GridApp(bundleID: bid, name: display, url: url))
    }

    nonisolated private static func collect(
        in directory: URL,
        depth: Int,
        seen: inout Set<String>,
        into out: inout [GridApp]
    ) {
        guard directory.isFileURL else { return }
        let urls = ((try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isPackageKey,
                .isSymbolicLinkKey,
                .isApplicationKey,
                .contentTypeKey,
            ],
            options: [.skipsHiddenFiles]
        )) ?? []).sorted {
            $0.path(percentEncoded: false) < $1.path(percentEncoded: false)
        }

        var subdirectories: [URL] = []
        // Phase 1: collect all .app bundles at the current directory level first so
        // top-level bundles always win deduplication over nested copies.
        for url in urls {
            if url.pathExtension.lowercased() == "app" {
                collectApp(at: url, seen: &seen, into: &out)
            } else if depth < 2 {
                guard let values = try? url.resourceValues(
                    forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .contentTypeKey]
                ),
                      values.isDirectory == true,
                      values.isPackage == false,
                      values.isSymbolicLink == false,
                      values.contentType?.conforms(to: .bundle) != true,
                      values.contentType?.conforms(to: .package) != true
                else { continue }
                subdirectories.append(url)
            }
        }

        // Phase 2: recurse into non-package, non-symlink subdirectories in deterministic order.
        for subdirectory in subdirectories {
            collect(in: subdirectory, depth: depth + 1, seen: &seen, into: &out)
        }
    }

    // MARK: - Visit lifecycle

    public func resetViewport() {
        lens.reset()
        pointerSelectionSuppressed = false
        cellFrames = [:]
        selectedBundleID = nil
        hoveredBundleID = nil
        searchQuery = ""
        runningOnlyFilter = false
        committingBundleID = nil
        isContextMenuOpen = false
        contextMenuClosedAt = 0
    }

    public func endVisit() {
        lens.stop()
        pointerSelectionSuppressed = false
        hoveredBundleID = nil
        committingBundleID = nil
        isContextMenuOpen = false
        cancelAllIdentityColorTasks(bumpGeneration: true)
    }

    /// Cancels all in-flight background work (catalog scan, staleness refresh,
    /// icon decode queue, and identity-color extraction) while preserving
    /// already-loaded `apps`, `lastCatalogFingerprint`, and warm caches so
    /// post-wake ALL re-entry stays instant. An interrupted cold scan
    /// (`apps.isEmpty`) clears `isLoading` so the next `loadApps()` or
    /// `warmUpIfNeeded()` restarts cleanly.
    public func cancelBackgroundWork() {
        loadGeneration &+= 1
        loadTask?.cancel()
        loadTask = nil
        refreshIfStaleTask?.cancel()
        refreshIfStaleTask = nil
        if isLoading {
            isLoading = false
        }
        pendingForceRescan = false
        cancelIconDecodeQueue()
        cancelAllIdentityColorTasks(bumpGeneration: true)
    }

    // MARK: - Keyboard selection & search helpers

    public func neighbourBundleID(
        of bundleID: String?,
        delta: Int,
        columns: Int
    ) -> String? {
        let list = filteredApps
        guard !list.isEmpty else { return nil }
        guard let current = bundleID,
              let idx = list.firstIndex(where: { $0.bundleID == current })
        else {
            return delta >= 0 ? list.first?.bundleID : list.last?.bundleID
        }
        guard delta != 0 else { return list[idx].bundleID }

        let safeColumns = max(1, columns)
        let points = lens.cells.count == list.count
            ? lens.cells
            : HoneycombLensGeometry.cells(
                count: list.count,
                spacing: lens.metrics.spacing,
                stretch: lens.metrics.stretch
            )
        guard idx < points.count else { return list[idx].bundleID }
        let currentPoint = points[idx]
        guard currentPoint.x.isFinite, currentPoint.y.isFinite else {
            let step: Int = (delta == 1 || delta == -1) ? delta : (delta > 0 ? safeColumns : -safeColumns)
            let target: Int
            if step > 0 {
                target = step >= (list.count - 1 - idx) ? list.count - 1 : idx + step
            } else {
                let magnitude = step == Int.min ? Int.max : -step
                target = magnitude >= idx ? 0 : idx - magnitude
            }
            return list[target].bundleID
        }

        let direction: HoneycombLensGeometry.NavigationDirection
        if delta == 1 {
            direction = .right
        } else if delta == -1 {
            direction = .left
        } else if delta > 1 {
            direction = .down
        } else {
            direction = .up
        }
        if let targetIndex = HoneycombLensGeometry.neighbourIndex(
            from: idx,
            direction: direction,
            in: points
        ), list.indices.contains(targetIndex) {
            return list[targetIndex].bundleID
        }
        return list[idx].bundleID
    }

    /// Append a printable character to the search query and auto-select the
    /// highest-ranked match so pressing Return launches it immediately.
    /// Leading whitespace is ignored while no search is active so whitespace-only
    /// input never enters an active search state.
    public func appendSearch(_ ch: Character) {
        guard hasActiveSearchQuery || !ch.isWhitespace else { return }
        hoveredBundleID = nil
        searchQuery.append(ch)
        reconcileSearchSelection()
    }

    /// Pop the last character from the search query; idempotent on empty.
    public func backspaceSearch() {
        guard !searchQuery.isEmpty else { return }
        hoveredBundleID = nil
        searchQuery.removeLast()
        reconcileSearchSelection()
    }

    /// Clear the entire search query in one step (`⌘⌫` or clicking clear).
    public func clearSearch() {
        guard !searchQuery.isEmpty else { return }
        hoveredBundleID = nil
        searchQuery = ""
        reconcileSearchSelection()
    }

    /// Toggle the Running-Only filter (`⌘L` or the top-bar pill), keeping
    /// selection valid on a matching running app and resetting zoom gently
    /// around the active selection. When the filtered list changes,
    /// `HoneycombLensView`'s model sync re-targets the updated cell layout.
    public func toggleRunningOnlyFilter() {
        let previousTopID = filteredApps.first?.bundleID
        hoveredBundleID = nil
        runningOnlyFilter.toggle()
        reconcileFilterSelection(previousTopBundleID: previousTopID)
        if abs(lens.zoom - 1.0) > 0.02 || abs((lens.zoomTarget ?? lens.zoom) - 1.0) > 0.02 {
            let nextIDs = filteredApps.map(\.bundleID)
            let willSyncNewLayout = nextIDs != lens.ids
            lens.resetZoom(
                centeringOn: selectedBundleID,
                recenterCamera: !willSyncNewLayout,
                allowAnimationWhenCurrentlyEmpty: !nextIDs.isEmpty
            )
        }
    }

    private func reconcileFilterSelection(previousTopBundleID: String?) {
        let filtered = filteredApps
        if let hovered = hoveredBundleID, !filtered.contains(where: { $0.bundleID == hovered }) {
            hoveredBundleID = nil
        }
        if hasActiveSearchQuery,
           let newTopID = filtered.first?.bundleID,
           newTopID != previousTopBundleID
        {
            selectedBundleID = newTopID
            return
        }
        if let id = selectedBundleID, filtered.contains(where: { $0.bundleID == id }) {
            return
        }
        selectedBundleID = filtered.first?.bundleID
    }

    private func reconcileSearchSelection() {
        let filtered = filteredApps
        if let hovered = hoveredBundleID, !filtered.contains(where: { $0.bundleID == hovered }) {
            hoveredBundleID = nil
        }
        // When a search query is active, always prefer the highest-scoring
        // match (index 0) unless the current selection is already #0.
        if hasActiveSearchQuery {
            selectedBundleID = filtered.first?.bundleID
            return
        }
        if let id = selectedBundleID, filtered.contains(where: { $0.bundleID == id }) {
            return
        }
        selectedBundleID = filtered.first?.bundleID
    }

    public func moveApp(bundleID: String, near targetBundleID: String, reduceMotion: Bool = false) {
        guard bundleID != targetBundleID,
              let from = apps.firstIndex(where: { $0.bundleID == bundleID }),
              let to = apps.firstIndex(where: { $0.bundleID == targetBundleID })
        else { return }
        withAnimation(.Halo.gridReflow(reduceMotion: reduceMotion)) {
            apps.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
        selectedBundleID = bundleID
    }
}

/// Tactile tick for live curation (⌘P pin toggles, ALL context menu).
/// Public so HaloApp can reach the internal `HapticFeedback`.
@MainActor
public enum LiveCurationFeedback {
    public static func selectionTick() { HapticFeedback.selectionTick() }
    public static func commit() { HapticFeedback.commit() }
}
