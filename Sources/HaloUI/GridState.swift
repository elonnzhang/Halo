import AppKit
import Foundation
import SwiftUI
import HaloCore

/// Source of truth for the ALL honeycomb grid.
///
/// Owns:
/// - the catalogued list of installable apps (scanned once on first
///   activation, then reused across summons until invalidated);
/// - the lens pan model (`lens`) while the grid is on screen;
/// - which app the cursor (or keyboard) currently has selected so the
///   shared `commitSelection()` path can launch it.
///
/// `@MainActor` because every consumer (HaloState, HoneycombGridView,
/// AppDelegate.commitSelection) is already main-actor-isolated, and
/// SwiftUI's `@Published` integration assumes main-actor mutation.
@MainActor
public final class GridState: ObservableObject {
    /// One installed app surfaced into the grid. Sortable by name; the
    /// `bundleID` is the stable key for icon lookup + launch dispatch.
    public struct GridApp: Identifiable, Equatable, Sendable {
        public let bundleID: String
        public let name: String
        public let url: URL
        public let rank: Int
        public let usageScore: Double

        public var id: String { bundleID }

        public init(bundleID: String, name: String, url: URL, rank: Int = Int.max, usageScore: Double = 0) {
            self.bundleID = bundleID
            self.name = name
            self.url = url
            self.rank = rank
            self.usageScore = usageScore
        }
    }

    @Published public var apps: [GridApp] = [] {
        didSet { invalidateFilteredAppsCache() }
    }
    /// Suppresses hover retargeting while the grid entry animation plays.
    public var pointerSelectionSuppressed = false
    /// Bundle ID currently under the cursor (or selected via keyboard).
    /// `nil` while the user is between cells. `commitSelection()` reads
    /// this to decide what to launch.
    @Published public var selectedBundleID: String?
    /// True while `loadApps()` is in flight on a background actor. The
    /// view shows a placeholder so the first summon doesn't render an
    /// empty grid. Cleared as soon as `apps` is published.
    @Published public var isLoading: Bool = false
    /// Live search input. Updates filtered list + drives the search
    /// chip's appearance. Cleared on `resetViewport()`.
    @Published public var searchQuery: String = "" {
        didSet { invalidateFilteredAppsCache() }
    }
    /// Set on commit so the view plays the launch burst during the panel's
    /// fade, and so a second Return or click can't launch twice. Cleared
    /// by `endVisit()` or the next entry's `resetViewport()`.
    @Published public var committingBundleID: String?

    /// Pan state for the lens renderer. Lives here so AppDelegate's scroll
    /// monitor and the view drive the same model.
    public private(set) lazy var lens = HoneycombLensModel(state: self)

    /// Projected hit-test frames for the currently visible cells, in SwiftUI
    /// view coordinates (top-left origin, y-down). Written by the view's layout
    /// pass; read by the grid window's cursor-poll timer to resolve which app
    /// the pointer is over. Plain (not `@Published`) so updating it every
    /// layout doesn't churn the view.
    public var cellFrames: [String: CGRect] = [:]

    /// True while the pointer must not retarget the selection: the lens is
    /// moving, or the entry animation is still suppressing pointer selection.
    public var isPointerSelectionPaused: Bool {
        pointerSelectionSuppressed || lens.isMoving
    }

    /// Resolve the hovered app from a cursor point (view coordinates) and set
    /// it as the selection so the bottom name badge follows the pointer.
    /// Picks the cell whose frame contains the point, else the nearest within
    /// a small radius. No-op while pointer selection is paused.
    public func hoverSelect(at point: CGPoint, iconSize: CGFloat) {
        guard !isPointerSelectionPaused else { return }
        var best: (id: String, d: CGFloat)?
        for app in filteredApps {
            let id = app.bundleID
            guard let frame = cellFrames[id] else { continue }
            let dx = frame.midX - point.x
            let dy = frame.midY - point.y
            let d = (dx * dx + dy * dy).squareRoot()
            if (frame.contains(point) || d < frame.width * 0.6), best == nil || d < best!.d {
                best = (id, d)
            }
        }
        // The lens always has a focal app: off an icon, selection returns
        // to the centred app so Return still opens what sits in the middle.
        let next = best?.id ?? lens.centredID
        if selectedBundleID != next { selectedBundleID = next }
    }

    /// Apps after the search filter is applied. Empty query → full
    /// list; otherwise case-insensitive substring match against name
    /// then bundleID. Sort order is preserved.
    private var filteredAppsCache: [GridApp]?
    private var filteredAppsCacheQuery: String?

    public var filteredApps: [GridApp] {
        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        if filteredAppsCacheQuery == query, let cached = filteredAppsCache {
            return cached
        }
        guard !query.isEmpty else {
            filteredAppsCacheQuery = query
            filteredAppsCache = apps
            return apps
        }
        let needle = query.lowercased()
        let filtered = apps.filter { app in
            app.name.lowercased().contains(needle)
                || app.bundleID.lowercased().contains(needle)
        }
        filteredAppsCacheQuery = query
        filteredAppsCache = filtered
        return filtered
    }

    private func invalidateFilteredAppsCache() {
        filteredAppsCache = nil
        filteredAppsCacheQuery = nil
    }

    public init() {}

    /// Asynchronously rescan `/Applications`, `/System/Applications`,
    /// and `~/Applications`, dedupe by bundle ID, and publish a
    /// name-sorted list. Idempotent: if `apps` is already populated and
    /// `force` is false, returns immediately so cycling Tab → ALL → Tab
    /// → ALL doesn't repeatedly hit the disk.
    ///
    /// File I/O runs on a `Task.detached` so the main actor stays free
    /// for the summon animation. The publish happens back on the main
    /// actor.
    public func loadApps(
        force: Bool = false,
        usageRecords: [UsageRecord] = [],
        runningBundleIDs: Set<String> = []
    ) {
        guard force || apps.isEmpty else {
            if !usageRecords.isEmpty || !runningBundleIDs.isEmpty {
                applyUsageOrdering(records: usageRecords, runningBundleIDs: runningBundleIDs)
            }
            return
        }
        isLoading = true
        // Reset transient view state on every reload so the user sees
        // the grid from a known origin.
        resetViewport()

        Task.detached(priority: .userInitiated) {
            let scanned = PerfSignpost.measure("GridState.scanInstalledApps") {
                Self.scanInstalledApps()
            }
            let ordered = Self.orderApps(
                scanned,
                usageRecords: usageRecords,
                runningBundleIDs: runningBundleIDs
            )
            // Warm the AppIconResolver NSCache for the first viewport so
            // SwiftUI's IconCell.task hits an in-memory image instead of
            // calling NSWorkspace.icon(forFile:) ~50× on the main actor
            // during the first ALL render.
            //
            // NSWorkspace.icon is documented main-thread-only on older
            // macOS — hop back so we don't hit an assert on macOS 12-13.
            // Top-80 covers ~7-9 cols × ~5-6 visible rows + a row of
            // scroll headroom on a typical 16" display.
            let prefetchTargets = ordered.prefix(80).map(\.bundleID)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.apps = ordered
                self.isLoading = false
                for bundleID in prefetchTargets {
                    AppIconResolver.prefetch(bundleID: bundleID)
                }
            }
        }
    }

    public func applyUsageOrdering(records: [UsageRecord], runningBundleIDs: Set<String> = []) {
        apps = Self.orderApps(apps, usageRecords: records, runningBundleIDs: runningBundleIDs)
    }

    /// Synchronous variant — used by tests + by `loadApps()` on the
    /// detached task. Pure file I/O, no actor isolation needed.
    nonisolated public static func scanInstalledApps() -> [GridApp] {
        let homeApps = FileManager.default
            .urls(for: .applicationDirectory, in: .userDomainMask)
            .first
        let searchPaths: [URL] = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            homeApps,
        ].compactMap { $0 }

        var seen: Set<String> = []
        var out: [GridApp] = []

        for root in searchPaths {
            collect(in: root, depth: 0, seen: &seen, into: &out)
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    nonisolated public static func orderApps(
        _ apps: [GridApp],
        usageRecords: [UsageRecord],
        runningBundleIDs: Set<String> = []
    ) -> [GridApp] {
        guard !apps.isEmpty else { return [] }
        var usageByID: [String: UsageRecord] = [:]
        for record in usageRecords {
            let id = record.app.bundleID
            if let existing = usageByID[id] {
                usageByID[id] = UsageRecord(
                    app: record.lastUsed >= existing.lastUsed ? record.app : existing.app,
                    activations: existing.activations + record.activations,
                    lastUsed: max(existing.lastUsed, record.lastUsed)
                )
            } else {
                usageByID[id] = record
            }
        }
        let now = Date()
        let scored = apps.map { app -> (GridApp, Double) in
            guard let usage = usageByID[app.bundleID] else { return (app, 0) }
            let ageHours = max(0, now.timeIntervalSince(usage.lastUsed) / 3600)
            let recency = 1 / (1 + ageHours / 24)
            let frequency = log(Double(usage.activations) + 1)
            let runningBonus = runningBundleIDs.contains(app.bundleID) ? 1.35 : 0
            return (app, recency * 3 + frequency + runningBonus)
        }
        let sorted = scored.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            return lhs.0.name.localizedCaseInsensitiveCompare(rhs.0.name) == .orderedAscending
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

    /// Recursive walk: descend up to two levels deep so utility folders
    /// like `/Applications/Utilities` and `/System/Applications/Utilities`
    /// surface their contents. Bundles themselves are leaves — once we
    /// hit a `.app` we record it and stop descending into the bundle's
    /// internal `Contents/`.
    nonisolated private static func collect(
        in directory: URL,
        depth: Int,
        seen: inout Set<String>,
        into out: inout [GridApp]
    ) {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isApplicationKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for url in urls {
            if url.pathExtension == "app" {
                guard let bundle = Bundle(url: url),
                      let bid = bundle.bundleIdentifier,
                      !seen.contains(bid)
                else { continue }
                seen.insert(bid)
                let display: String = {
                    if let info = bundle.infoDictionary {
                        if let n = info["CFBundleDisplayName"] as? String, !n.isEmpty { return n }
                        if let n = info["CFBundleName"] as? String, !n.isEmpty { return n }
                    }
                    return (url.lastPathComponent as NSString).deletingPathExtension
                }()
                out.append(GridApp(bundleID: bid, name: display, url: url))
            } else if depth < 2 {
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    collect(in: url, depth: depth + 1, seen: &seen, into: &out)
                }
            }
        }
    }

    /// Reset transient view state without touching the cached `apps`.
    /// Called when entering grid mode (and before a rescan) so each visit
    /// starts fresh. Leaving calls `endVisit()` instead, so the panel fades
    /// out still showing what was on screen.
    public func resetViewport() {
        lens.reset()
        pointerSelectionSuppressed = false
        cellFrames = [:]
        selectedBundleID = nil
        searchQuery = ""
        committingBundleID = nil
    }

    /// Leaving grid mode without launching: stop motion and drop a pending
    /// launch, but keep the layout, search and selection so the fading panel
    /// doesn't empty out.
    public func endVisit() {
        lens.stop()
        committingBundleID = nil
    }

    // MARK: - Keyboard selection helpers

    /// Find the visual neighbour for keyboard navigation. The grid is
    /// centre-out, not row-major, so arrows choose the nearest item in
    /// the requested spatial direction using the same honeycomb layout
    /// as the renderer. This keeps keyboard motion aligned with what
    /// the user sees after usage-ranked sorting.
    public func neighbourBundleID(
        of bundleID: String?,
        delta: Int,
        columns: Int
    ) -> String? {
        let list = filteredApps
        guard !list.isEmpty else { return nil }
        // No active selection → pick the first item the arrow would
        // logically land on (delta>0 from start, delta<0 from end).
        guard let current = bundleID,
              let idx = list.firstIndex(where: { $0.bundleID == current })
        else {
            return delta >= 0 ? list.first?.bundleID : list.last?.bundleID
        }
        // Step through the lens's (strip-aware) cells, falling back to an
        // unstretched spiral if the lens hasn't synced yet.
        let points = lens.cells.count == list.count
            ? lens.cells
            : HoneycombLensGeometry.cells(count: list.count, spacing: 1)
        guard idx < points.count else { return list[idx].bundleID }
        let currentPoint = points[idx]
        let axis: CGPoint = abs(delta) == 1
            ? CGPoint(x: delta > 0 ? 1 : -1, y: 0)
            : CGPoint(x: 0, y: delta > 0 ? 1 : -1)

        var best: (index: Int, score: CGFloat)?
        for candidateIndex in list.indices where candidateIndex != idx {
            let point = points[candidateIndex]
            let vx = point.x - currentPoint.x
            let vy = point.y - currentPoint.y
            let directional = vx * axis.x + vy * axis.y
            guard directional > 0.001 else { continue }
            let lateral = abs(vx * axis.y - vy * axis.x)
            let score = lateral * 3 + directional
            if best == nil || score < best!.score {
                best = (candidateIndex, score)
            }
        }
        return best.map { list[$0.index].bundleID } ?? list[idx].bundleID
    }

    /// Append a printable character to the search query. Caller is
    /// responsible for filtering control codes.
    public func appendSearch(_ ch: Character) {
        searchQuery.append(ch)
        reconcileSearchSelection()
    }

    /// Pop the last character from the search query; idempotent on empty.
    public func backspaceSearch() {
        guard !searchQuery.isEmpty else { return }
        searchQuery.removeLast()
        reconcileSearchSelection()
    }

    private func reconcileSearchSelection() {
        let filtered = filteredApps
        if let id = selectedBundleID, filtered.contains(where: { $0.bundleID == id }) {
            return
        }
        selectedBundleID = filtered.first?.bundleID
    }

    /// Swap two apps in the in-memory catalogue. The order is not
    /// persisted yet; this gives the drag interaction a concrete,
    /// reversible macOS-grid behaviour without pretending folders are
    /// fully modelled.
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
