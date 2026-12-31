import AppKit
import SwiftUI
import HaloUI

/// Off-main loader for the installed-app catalogue behind `AppListPicker`.
///
/// Mirrors `GridState.loadApps`: scans on a detached task, publishes on the
/// main actor, and warms `AppIconResolver`'s cache for the first viewport so
/// opening the picker never blocks on file I/O or icon decode. Kept a small
/// `@MainActor` class (rather than inline `Task` in the View) so the detached
/// closure captures `[weak self]` on a Sendable reference instead of the
/// picker struct, which stores a non-Sendable `onPick` closure.
@MainActor
private final class AppCatalogLoader: ObservableObject {
    @Published var apps: [GridState.GridApp] = []
    @Published var runningBundleIDs: Set<String> = []
    @Published var isLoading = true

    private var isWindowActive = false
    private var isHostPaused = false
    private var hasCompletedPrefetch = false
    private var pendingPrefetchEntries: [(bundleID: String, url: URL)] = []
    private var loadGeneration: UInt64 = 0
    private var prefetchGeneration: UInt64 = 0
    nonisolated(unsafe) private var loadTask: Task<Void, Never>?
    nonisolated(unsafe) private var prefetchTask: Task<Void, Never>?

    deinit {
        loadTask?.cancel()
        prefetchTask?.cancel()
    }

    func load() {
        guard AppPickerSearch.shouldRunCatalogWork(
            isWindowActive: isWindowActive,
            isHostPaused: isHostPaused
        ),
              isLoading,
              loadTask == nil else { return }   // one scan per picker instance
        loadGeneration &+= 1
        let generation = loadGeneration
        loadTask = Task.detached(priority: .userInitiated) { [weak self] in
            // Reuse the ALL grid's scanner: /Applications, /System/Applications,
            // ~/Applications with depth-2 recursion (Utilities surface), deduped
            // by bundleID, alphabetically sorted — coverage parity for free.
            let scanned = GridState.scanInstalledApps()
            guard !Task.isCancelled else { return }
            let runningIDs = GridState.liveRegularRunningBundleIDs()
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self,
                      !Task.isCancelled,
                      self.loadGeneration == generation,
                      AppPickerSearch.shouldRunCatalogWork(
                          isWindowActive: self.isWindowActive,
                          isHostPaused: self.isHostPaused
                      ) else {
                    return
                }
                self.apps = scanned
                self.runningBundleIDs = runningIDs
                self.isLoading = false
                self.loadTask = nil

                // Warm the NSImage cache off-main (running apps first, then
                // installed apps) without rasterizing 160×160 CGImage bitmaps.
                let runningKeys = GridState.normalizedBundleIDKeys(runningIDs)
                let runningEntries = scanned
                    .filter { $0.normalizedBundleIDKey.map(runningKeys.contains) ?? false }
                    .map { (bundleID: $0.bundleID, url: $0.url) }
                let installedEntries = scanned
                    .filter { !($0.normalizedBundleIDKey.map(runningKeys.contains) ?? false) }
                    .map { (bundleID: $0.bundleID, url: $0.url) }
                let prefetchEntries = Array((runningEntries + installedEntries).prefix(80))
                self.pendingPrefetchEntries = prefetchEntries
                self.hasCompletedPrefetch = prefetchEntries.isEmpty
                self.startPrefetchIfNeeded()
            }
        }
    }

    func pause(isWindowActive: Bool = false, isHostPaused: Bool = true) {
        self.isWindowActive = isWindowActive
        self.isHostPaused = isHostPaused
        loadGeneration &+= 1
        loadTask?.cancel()
        loadTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    func resumeIfNeeded(isWindowActive: Bool = true, isHostPaused: Bool = false) {
        self.isWindowActive = isWindowActive
        self.isHostPaused = isHostPaused
        guard AppPickerSearch.shouldRunCatalogWork(
            isWindowActive: isWindowActive,
            isHostPaused: isHostPaused
        ) else { return }
        if isLoading {
            load()
        } else {
            startPrefetchIfNeeded()
        }
    }

    func cancelTasks() {
        isWindowActive = false
        isHostPaused = false
        loadGeneration &+= 1
        prefetchGeneration &+= 1
        loadTask?.cancel()
        loadTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    private func startPrefetchIfNeeded() {
        pendingPrefetchEntries.removeAll { AppIconResolver.cachedIcon(for: $0.bundleID) != nil }
        if pendingPrefetchEntries.isEmpty {
            hasCompletedPrefetch = true
            return
        }
        guard prefetchTask == nil,
              AppPickerSearch.shouldResumePrefetch(
                  isWindowActive: isWindowActive,
                  isLoading: isLoading,
                  hasCompletedPrefetch: hasCompletedPrefetch,
                  hasPendingEntries: !pendingPrefetchEntries.isEmpty,
                  isHostPaused: isHostPaused
              ) else { return }

        prefetchGeneration &+= 1
        let generation = prefetchGeneration
        let entries = pendingPrefetchEntries
        prefetchTask = Task.detached(priority: .utility) { [weak self] in
            var processedCount = 0
            for entry in entries {
                if Task.isCancelled { break }
                if AppIconResolver.cachedIcon(for: entry.bundleID) == nil {
                    AppIconResolver.prefetchIcon(bundleID: entry.bundleID, url: entry.url)
                }
                processedCount += 1
            }
            let remaining = Array(entries.dropFirst(processedCount))
            await MainActor.run { [weak self] in
                guard let self, self.prefetchGeneration == generation else { return }
                self.pendingPrefetchEntries = remaining
                if remaining.isEmpty {
                    self.hasCompletedPrefetch = true
                }
                self.prefetchTask = nil
            }
        }
    }
}

/// Shared Finder-style app picker used by both the Settings → Apps sheet
/// (`AppPickerSheet`) and the live empty-slot window (`PinPickerView`).
///
/// Finder-minimal rows — app icon + name, no bundleID. Alphabetical order.
/// A custom top search field (rather than `.searchable`) so the same view
/// behaves identically inside a sheet and a bare `NSWindow` without a
/// navigation container. Hosted inside a fixed-size frame by each caller.
struct AppListPicker: View {
    var isHostPaused: Bool = false
    let onPick: (String?) -> Void

    @StateObject private var loader = AppCatalogLoader()
    @State private var search = ""
    @State private var showSkeleton = false
    @State private var didPick = false
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState

    private var isWindowActive: Bool {
        controlActiveState != .inactive
    }

    private var isLiveCatalogActive: Bool {
        AppPickerSearch.shouldRunCatalogWork(
            isWindowActive: isWindowActive,
            isHostPaused: isHostPaused
        )
    }

    private struct SkeletonDelayKey: Equatable {
        let isLoading: Bool
        let isLiveCatalogActive: Bool
    }

    var body: some View {
        VStack(spacing: 0) {
            searchRow
            Divider()
            content
        }
        .onAppear {
            if isLiveCatalogActive {
                loader.resumeIfNeeded(isWindowActive: isWindowActive, isHostPaused: isHostPaused)
            } else {
                loader.pause(isWindowActive: isWindowActive, isHostPaused: isHostPaused)
            }
            DispatchQueue.main.async {
                searchFocused = true
            }
        }
        .compatOnChange(of: isLiveCatalogActive) { active in
            if active {
                loader.resumeIfNeeded(isWindowActive: isWindowActive, isHostPaused: isHostPaused)
            } else {
                loader.pause(isWindowActive: isWindowActive, isHostPaused: isHostPaused)
            }
        }
        .onDisappear {
            loader.cancelTasks()
        }
        .onExitCommand {
            guard !didPick else { return }
            if !search.isEmpty {
                search = ""
                searchFocused = true
            } else {
                completePick(nil)
            }
        }
        .task(id: SkeletonDelayKey(isLoading: loader.isLoading, isLiveCatalogActive: isLiveCatalogActive)) {
            guard loader.isLoading else {
                showSkeleton = false
                return
            }
            guard isLiveCatalogActive else {
                return
            }
            if showSkeleton { return }
            // Tip 017: delay loading visuals by 250ms so fast scans never flash.
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled,
                  loader.isLoading,
                  isLiveCatalogActive else { return }
            withAnimation(.easeOut(duration: reduceMotion ? 0.08 : 0.18)) {
                showSkeleton = true
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if loader.isLoading {
            if showSkeleton {
                skeletonContent
                    .transition(.opacity)
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            let ranked = rankedSearch
            if ranked.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(NSLocalizedString("No matching apps", comment: "App picker empty state"))
                        .font(.headline)
                    Text(NSLocalizedString("Try a different name or bundle ID.", comment: "App picker empty state"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !search.isEmpty {
                        Button(NSLocalizedString("Clear search", comment: "App picker empty state action")) {
                            search = ""
                            searchFocused = true
                        }
                        .compatGlassButtonStyle()
                        .controlSize(.small)
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if ranked.showsInstalledSectionFirst {
                            if !ranked.installed.isEmpty {
                                installedSection(apps: ranked.installed, topMatchID: ranked.topMatchID)
                            }
                            if !ranked.running.isEmpty {
                                runningSection(apps: ranked.running, topMatchID: ranked.topMatchID)
                            }
                        } else {
                            if !ranked.running.isEmpty {
                                runningSection(apps: ranked.running, topMatchID: ranked.topMatchID)
                            }
                            if !ranked.installed.isEmpty {
                                installedSection(apps: ranked.installed, topMatchID: ranked.topMatchID)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
            }
        }
    }

    private var skeletonContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 88, height: 11)
                    Spacer()
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 22, height: 10)
                }
                .padding(.vertical, 1)

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 82, maximum: 112), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(0..<12, id: \.self) { _ in
                        AppGridSkeletonTile(
                            reduceMotion: reduceMotion,
                            isHostPaused: isHostPaused
                        )
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(NSLocalizedString("Indexing applications...", comment: "App picker loading state")))
    }

    private func runningSection(apps: [GridState.GridApp], topMatchID: String?) -> some View {
        appSection(
            title: NSLocalizedString("Running now", comment: "App picker section"),
            apps: apps,
            isRunning: true,
            topMatchID: topMatchID
        )
    }

    private func installedSection(apps: [GridState.GridApp], topMatchID: String?) -> some View {
        appSection(
            title: NSLocalizedString("All applications", comment: "App picker section"),
            apps: apps,
            isRunning: false,
            topMatchID: topMatchID
        )
    }

    private func appSection(title: String, apps: [GridState.GridApp], isRunning: Bool, topMatchID: String?) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(HaloFont.sectionTitle)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(apps.count)")
                    .font(HaloFont.monoCaption)
                    .foregroundStyle(.tertiary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 82, maximum: 112), spacing: 10)],
                spacing: 10
            ) {
                ForEach(apps, id: \.bundleID) { app in
                    let isTopMatch = app.bundleID == topMatchID
                    Button { completePick(app.bundleID) } label: {
                        AppGridTile(
                            bundleID: app.bundleID,
                            url: app.url,
                            name: app.name,
                            isRunning: isRunning,
                            isWindowActive: isWindowActive,
                            isHostPaused: isHostPaused
                        )
                    }
                    .buttonStyle(AppGridTileButtonStyle(isTopMatch: isTopMatch))
                    .disabled(didPick)
                    .accessibilityLabel(
                        Text(isRunning
                            ? "\(app.name), \(NSLocalizedString("Running", comment: "App picker status"))"
                            : app.name)
                    )
                    .accessibilityHint(
                        isTopMatch
                            ? Text(NSLocalizedString("Top search match. Press Return to select.", comment: "App picker VoiceOver hint for top match"))
                            : Text(verbatim: "")
                    )
                }
            }
        }
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search apps", text: $search)
                .textFieldStyle(.plain)
                .font(HaloFont.body)
                .focused($searchFocused)
                // Return commits the top visible match when searching — fast keyboard pin.
                .onSubmit {
                    if let topMatchID = rankedSearch.topMatchID {
                        completePick(topMatchID)
                    }
                }
            if !search.isEmpty {
                Button {
                    search = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(searchFocused ? nil : .cancelAction)
                .accessibilityLabel(Text(NSLocalizedString("Clear search", comment: "App picker clear search")))
            }
            Button("Cancel") { completePick(nil) }
                .compatGlassButtonStyle()
                .controlSize(.small)
                .keyboardShortcut(!searchFocused && search.isEmpty ? .cancelAction : nil)
                .disabled(didPick)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func completePick(_ bundleID: String?) {
        guard SettingsModalPresentationPolicy.canFinishSheet(
            isMatchingSheetActive: true,
            hasFinished: didPick
        ) else { return }
        didPick = true
        onPick(bundleID)
    }

    private var rankedSearch: AppPickerSearch.Result {
        AppPickerSearch.rank(
            apps: loader.apps,
            query: search,
            runningBundleIDs: loader.runningBundleIDs
        )
    }
}

private enum AppGridMetrics {
    /// Outer tile corner radius aligned to `SettingsRadius.secondaryCard`;
    /// inner icon clip steps down concentrically to `SettingsRadius.control`.
    static let tileCornerRadius: CGFloat = SettingsRadius.secondaryCard
    static let iconCornerRadius: CGFloat = SettingsRadius.control
    static let iconSize: CGFloat = 48
    static let tileMinHeight: CGFloat = 101
    static let verticalPadding: CGFloat = 9
    static let horizontalPadding: CGFloat = 5
}

/// Tactile hover lift + pressed scale feedback for `AppGridTile`.
private struct AppGridTileButtonStyle: ButtonStyle {
    var isTopMatch: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        TileSurface(configuration: configuration, isTopMatch: isTopMatch)
    }

    private struct TileSurface: View {
        let configuration: Configuration
        let isTopMatch: Bool
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorSchemeContrast) private var colorSchemeContrast
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @State private var isHovering = false

        var body: some View {
            let isPressed = configuration.isPressed
            let isDark = colorScheme == .dark
            let isIncreasedContrast = colorSchemeContrast == .increased
            let chrome = SettingsSecondaryChromePolicy.resolve(
                isDark: isDark,
                highContrast: isIncreasedContrast,
                reduceTransparency: reduceTransparency
            ).appTile
            let shape = RoundedRectangle(cornerRadius: AppGridMetrics.tileCornerRadius, style: .continuous)

            let fillOpacity: Double = isPressed
                ? chrome.pressedFillOpacity
                : (isHovering ? chrome.hoveredFillOpacity : chrome.normalFillOpacity)
            let topMatchFillOpacity: Double = isPressed
                ? chrome.topMatchPressedFillOpacity
                : (isHovering ? chrome.topMatchHoveredFillOpacity : chrome.topMatchNormalFillOpacity)
            let borderOpacity: Double = isPressed
                ? chrome.pressedBorderOpacity
                : (isHovering ? chrome.hoveredBorderOpacity : chrome.normalBorderOpacity)

            let borderColor: Color = if isTopMatch {
                Color.accentColor.opacity(chrome.topMatchBorderOpacity)
            } else if chrome.usesOpaqueBase {
                (isDark ? Color.white : Color.black).opacity(borderOpacity)
            } else if isIncreasedContrast {
                SettingsLayout.groupStroke
            } else {
                Color.primary.opacity(borderOpacity)
            }

            let borderWidth: CGFloat = if isTopMatch {
                chrome.topMatchBorderWidth
            } else {
                (isPressed || isHovering) ? chrome.activeBorderWidth : chrome.normalBorderWidth
            }

            configuration.label
                .background {
                    if chrome.usesOpaqueBase {
                        ZStack {
                            shape
                                .fill(Color(.sRGB, white: chrome.opaqueBaseWhite, opacity: 1.0))
                                .allowsHitTesting(false)
                            shape
                                .fill(
                                    isTopMatch
                                        ? Color.accentColor.opacity(topMatchFillOpacity)
                                        : Color.primary.opacity(fillOpacity)
                                )
                                .allowsHitTesting(false)
                        }
                    } else if isTopMatch {
                        shape.fill(Color.accentColor.opacity(topMatchFillOpacity))
                    } else if isIncreasedContrast {
                        shape.fill((isPressed || isHovering) ? SettingsLayout.controlHoverFill : SettingsLayout.controlFill)
                    } else {
                        shape.fill(Color.primary.opacity(fillOpacity))
                    }
                }
                .overlay(
                    shape
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                        .allowsHitTesting(false)
                )
                .contentShape(shape)
                .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1.0)
                .animation(.easeOut(duration: reduceMotion ? 0.05 : 0.12), value: isHovering)
                .animation(.easeOut(duration: reduceMotion ? 0.05 : 0.10), value: isPressed)
                .animation(.easeOut(duration: reduceMotion ? 0.05 : 0.12), value: isTopMatch)
                .onHover { hovering in
                    isHovering = hovering
                }
        }
    }
}

/// Calm placeholder tile matching `AppGridTile`'s exact 101pt geometry so
/// real tiles replace it with zero layout jump.
private struct AppGridSkeletonTile: View {
    let reduceMotion: Bool
    let isHostPaused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.controlActiveState) private var controlActiveState
    @State private var pulsing = false

    private var isWindowActive: Bool {
        controlActiveState != .inactive
    }

    private var shouldAnimate: Bool {
        AppPickerSearch.shouldAnimateSkeleton(
            reduceMotion: reduceMotion,
            isWindowActive: isWindowActive,
            isHostPaused: isHostPaused
        )
    }

    private var isIncreasedContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var chrome: SettingsSecondaryChromePolicy.AppTileChrome {
        SettingsSecondaryChromePolicy.resolve(
            isDark: colorScheme == .dark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        ).appTile
    }

    private var fillOpacity: Double {
        if !shouldAnimate { return chrome.skeletonPulseStaticOpacity }
        return pulsing ? chrome.skeletonPulseMaxOpacity : chrome.skeletonPulseMinOpacity
    }

    var body: some View {
        let animate = shouldAnimate
        let tileChrome = chrome
        let isDark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: AppGridMetrics.tileCornerRadius, style: .continuous)
        let borderColor: Color = if tileChrome.usesOpaqueBase {
            (isDark ? Color.white : Color.black).opacity(tileChrome.skeletonBorderOpacity)
        } else if isIncreasedContrast {
            SettingsLayout.groupStroke
        } else {
            Color.primary.opacity(tileChrome.skeletonBorderOpacity)
        }

        VStack(spacing: 7) {
            RoundedRectangle(cornerRadius: AppGridMetrics.iconCornerRadius, style: .continuous)
                .fill(Color.primary.opacity(fillOpacity))
                .frame(width: AppGridMetrics.iconSize, height: AppGridMetrics.iconSize)

            VStack(spacing: 4) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(fillOpacity))
                    .frame(width: 56, height: 10)
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .top)
        }
        .id(animate)
        .padding(.vertical, AppGridMetrics.verticalPadding)
        .padding(.horizontal, AppGridMetrics.horizontalPadding)
        .frame(maxWidth: .infinity, minHeight: AppGridMetrics.tileMinHeight)
        .background {
            if tileChrome.usesOpaqueBase {
                ZStack {
                    shape
                        .fill(Color(.sRGB, white: tileChrome.opaqueBaseWhite, opacity: 1.0))
                        .allowsHitTesting(false)
                    shape
                        .fill(Color.primary.opacity(tileChrome.skeletonFillOpacity))
                        .allowsHitTesting(false)
                }
            } else {
                shape.fill(isIncreasedContrast ? SettingsLayout.controlFill : Color.primary.opacity(tileChrome.skeletonFillOpacity))
            }
        }
        .overlay(
            shape
                .strokeBorder(borderColor, lineWidth: tileChrome.skeletonBorderWidth)
                .allowsHitTesting(false)
        )
        .onAppear {
            syncPulse(shouldAnimate: animate)
        }
        .compatOnChange(of: animate) { newValue in
            syncPulse(shouldAnimate: newValue)
        }
    }

    private func syncPulse(shouldAnimate: Bool) {
        if !shouldAnimate {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                pulsing = false
            }
        } else {
            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
    }
}

/// One Finder-minimal tile: app icon + name. Prefetched icons hit the shared
/// `AppIconResolver` cache synchronously with zero placeholder flash, while
/// cold icons beyond the warm-up window load off-main via `Task.detached` so
/// scrolling never blocks `@MainActor`.
private struct AppGridTile: View {
    let bundleID: String
    let url: URL
    let name: String
    let isRunning: Bool
    let isWindowActive: Bool
    let isHostPaused: Bool
    @State private var icon: NSImage?
    @State private var loadedBundleID: String?

    private struct IconLoadKey: Equatable {
        let bundleID: String
        let isWindowActive: Bool
        let isHostPaused: Bool
    }

    var body: some View {
        let displayedIcon = (loadedBundleID == bundleID ? icon : nil)
            ?? AppIconResolver.cachedIcon(for: bundleID)

        VStack(spacing: 7) {
            Group {
                if let displayedIcon {
                    Image(nsImage: displayedIcon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    RoundedRectangle(cornerRadius: AppGridMetrics.iconCornerRadius, style: .continuous)
                        .fill(Color.secondary.opacity(0.12))
                }
            }
            .frame(width: AppGridMetrics.iconSize, height: AppGridMetrics.iconSize)
            .clipShape(RoundedRectangle(cornerRadius: AppGridMetrics.iconCornerRadius, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if isRunning {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 10, height: 10)
                        .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHidden(true)
            Text(name)
                .font(HaloFont.captionMedium)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .top)
        }
        .padding(.vertical, AppGridMetrics.verticalPadding)
        .padding(.horizontal, AppGridMetrics.horizontalPadding)
        .frame(maxWidth: .infinity, minHeight: AppGridMetrics.tileMinHeight)
        .task(id: IconLoadKey(bundleID: bundleID, isWindowActive: isWindowActive, isHostPaused: isHostPaused)) {
            if let cached = AppIconResolver.cachedIcon(for: bundleID) {
                icon = cached
                loadedBundleID = bundleID
                return
            }
            if loadedBundleID != bundleID {
                icon = nil
                loadedBundleID = nil
            }
            guard AppPickerSearch.shouldRunCatalogWork(
                isWindowActive: isWindowActive,
                isHostPaused: isHostPaused
            ) else {
                return
            }
            let targetID = bundleID
            let targetURL = url
            let fetchTask = Task.detached(priority: .userInitiated) {
                guard !Task.isCancelled else { return }
                AppIconResolver.prefetchIcon(bundleID: targetID, url: targetURL)
            }
            await withTaskCancellationHandler {
                await fetchTask.value
            } onCancel: {
                fetchTask.cancel()
            }
            guard !Task.isCancelled,
                  bundleID == targetID,
                  AppPickerSearch.shouldRunCatalogWork(
                      isWindowActive: isWindowActive,
                      isHostPaused: isHostPaused
                  ) else { return }
            icon = AppIconResolver.cachedIcon(for: targetID)
            loadedBundleID = targetID
        }
    }
}
