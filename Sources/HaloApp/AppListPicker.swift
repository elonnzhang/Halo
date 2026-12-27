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

    nonisolated(unsafe) private var loadTask: Task<Void, Never>?
    nonisolated(unsafe) private var prefetchTask: Task<Void, Never>?

    deinit {
        loadTask?.cancel()
        prefetchTask?.cancel()
    }

    func load() {
        guard isLoading, loadTask == nil else { return }   // one scan per picker instance
        loadTask = Task.detached(priority: .userInitiated) { [weak self] in
            // Reuse the ALL grid's scanner: /Applications, /System/Applications,
            // ~/Applications with depth-2 recursion (Utilities surface), deduped
            // by bundleID, alphabetically sorted — coverage parity for free.
            let scanned = GridState.scanInstalledApps()
            guard !Task.isCancelled else { return }
            let runningIDs = Set(
                NSWorkspace.shared.runningApplications
                    .filter { !$0.isTerminated && $0.activationPolicy == .regular }
                    .compactMap(\.bundleIdentifier)
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, !Task.isCancelled else { return }
                self.apps = scanned
                self.runningBundleIDs = runningIDs
                self.isLoading = false
                self.loadTask = nil

                // Warm the NSImage cache off-main (running apps first, then
                // installed apps) without rasterizing 160×160 CGImage bitmaps.
                let runningEntries = scanned
                    .filter { runningIDs.contains($0.bundleID) }
                    .map { (bundleID: $0.bundleID, url: $0.url) }
                let installedEntries = scanned
                    .filter { !runningIDs.contains($0.bundleID) }
                    .map { (bundleID: $0.bundleID, url: $0.url) }
                let prefetchEntries = Array((runningEntries + installedEntries).prefix(80))

                self.prefetchTask?.cancel()
                self.prefetchTask = Task.detached(priority: .utility) {
                    for entry in prefetchEntries {
                        if Task.isCancelled { return }
                        AppIconResolver.prefetchIcon(bundleID: entry.bundleID, url: entry.url)
                    }
                }
            }
        }
    }

    func cancelTasks() {
        loadTask?.cancel()
        loadTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil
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
    let onPick: (String?) -> Void

    @StateObject private var loader = AppCatalogLoader()
    @State private var search = ""
    @State private var showSkeleton = false
    @State private var didPick = false
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            searchRow
            Divider()
            content
        }
        .onAppear {
            loader.load()
            DispatchQueue.main.async {
                searchFocused = true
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
        .task(id: loader.isLoading) {
            guard loader.isLoading else {
                showSkeleton = false
                return
            }
            // Tip 017: delay loading visuals by 250ms so fast scans never flash.
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, loader.isLoading else { return }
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
                        AppGridSkeletonTile(reduceMotion: reduceMotion)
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
                            isRunning: isRunning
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
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorSchemeContrast) private var colorSchemeContrast
        @State private var isHovering = false

        var body: some View {
            let isPressed = configuration.isPressed
            let isIncreasedContrast = colorSchemeContrast == .increased
            let shape = RoundedRectangle(cornerRadius: AppGridMetrics.tileCornerRadius, style: .continuous)
            let fillOpacity: Double = isPressed ? 0.11 : (isHovering ? 0.085 : 0.045)
            let borderOpacity: Double = isPressed ? 0.18 : (isHovering ? 0.15 : 0.07)

            let backgroundFill: Color = if isTopMatch {
                Color.accentColor.opacity(
                    isIncreasedContrast
                        ? (isPressed ? 0.26 : (isHovering ? 0.20 : 0.16))
                        : (isPressed ? 0.16 : 0.10)
                )
            } else if isIncreasedContrast {
                (isPressed || isHovering) ? SettingsLayout.controlHoverFill : SettingsLayout.controlFill
            } else {
                Color.primary.opacity(fillOpacity)
            }

            let borderColor: Color = if isTopMatch {
                Color.accentColor.opacity(isIncreasedContrast ? 0.95 : 0.75)
            } else if isIncreasedContrast {
                SettingsLayout.groupStroke
            } else {
                Color.primary.opacity(borderOpacity)
            }

            let borderWidth: CGFloat = if isTopMatch {
                1.5
            } else if isIncreasedContrast {
                (isPressed || isHovering) ? 1.5 : 1.25
            } else {
                0.6
            }

            configuration.label
                .background(shape.fill(backgroundFill))
                .overlay(shape.strokeBorder(borderColor, lineWidth: borderWidth))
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
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var pulsing = false

    private var isIncreasedContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var fillOpacity: Double {
        if isIncreasedContrast {
            if reduceMotion { return 0.16 }
            return pulsing ? 0.22 : 0.12
        }
        if reduceMotion { return 0.09 }
        return pulsing ? 0.14 : 0.07
    }

    var body: some View {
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
        .id(reduceMotion)
        .padding(.vertical, AppGridMetrics.verticalPadding)
        .padding(.horizontal, AppGridMetrics.horizontalPadding)
        .frame(maxWidth: .infinity, minHeight: AppGridMetrics.tileMinHeight)
        .background(
            RoundedRectangle(cornerRadius: AppGridMetrics.tileCornerRadius, style: .continuous)
                .fill(isIncreasedContrast ? SettingsLayout.controlFill : Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppGridMetrics.tileCornerRadius, style: .continuous)
                .strokeBorder(
                    isIncreasedContrast ? SettingsLayout.groupStroke : Color.primary.opacity(0.055),
                    lineWidth: isIncreasedContrast ? 1.25 : 0.6
                )
        )
        .onAppear {
            syncPulse(reduceMotion: reduceMotion)
        }
        .compatOnChange(of: reduceMotion) { newValue in
            syncPulse(reduceMotion: newValue)
        }
    }

    private func syncPulse(reduceMotion: Bool) {
        if reduceMotion {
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
    @State private var icon: NSImage?
    @State private var loadedBundleID: String?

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
        .task(id: bundleID) {
            if let cached = AppIconResolver.cachedIcon(for: bundleID) {
                icon = cached
                loadedBundleID = bundleID
                return
            }
            if loadedBundleID != bundleID {
                icon = nil
                loadedBundleID = nil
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
            guard !Task.isCancelled, bundleID == targetID else { return }
            icon = AppIconResolver.cachedIcon(for: targetID)
            loadedBundleID = targetID
        }
    }
}
