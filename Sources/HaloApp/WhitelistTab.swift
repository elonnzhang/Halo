import AppKit
import SwiftUI
import HaloCore
import HaloUI

/// Manages the frontmost apps where Halo's chord + double-tap triggers are suppressed.
/// Orthogonal to Apps tab pins — `AppPreferences.whitelistedBundleIDs`
/// has its own storage key.
struct WhitelistTab: View {
    @ObservedObject var prefs: AppPreferences
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    @ObservedObject private var suppression = SuppressionMonitor.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private struct CachedAppInfo: Sendable {
        let displayName: String
        let url: URL?
    }

    private enum RevealResolution: Sendable {
        case live(url: URL, displayName: String, prefetchedIcon: Bool)
        case cached(url: URL)
        case missing
    }

    private struct MetadataKey: Equatable {
        let isWindowOpen: Bool
        let isWindowMiniaturized: Bool
        let isSystemSuspended: Bool
        let whitelistedBundleIDs: [String]
        let recentSuppressedBundleID: String?
    }

    @State private var selectedBundleID: String?
    @State private var pickerVisible = false
    @State private var confirmingRecommended = false
    @State private var pendingRecommended: [String]?
    @State private var recommendedScanTask: Task<Void, Never>?
    @State private var recommendedScanID = UUID()
    @State private var isScanningRecommended = false
    @State private var revealTask: Task<Void, Never>?
    @State private var revealRequestID = UUID()
    @State private var revealingBundleID: String?
    @State private var isHostInteractive = true
    // Off-main cache for Launch Services app metadata and icon warmup trigger.
    @State private var appInfoCache: [String: CachedAppInfo] = [:]
    @State private var iconCacheVersion: UInt64 = 0

    private var hasActiveModal: Bool {
        pickerVisible || confirmingRecommended
    }

    private var canDeliverInteractiveTasks: Bool {
        SettingsWindowVisibilityPolicy.shouldDeliverInteractiveTabTaskResult(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private var whitelistMetadataKey: MetadataKey {
        MetadataKey(
            isWindowOpen: isWindowOpen,
            isWindowMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            whitelistedBundleIDs: prefs.whitelistedBundleIDs,
            recentSuppressedBundleID: suppression.tracker.mostRecent?.bundleID
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(
                .whitelist,
                subtitle: "Halo won't summon while these apps are frontmost."
            ) {
                Button {
                    guard SettingsModalPresentationPolicy.canPresentLocalModal(
                        hasLocalModal: hasActiveModal,
                        isBusy: false,
                        canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
                    ) else { return }
                    cancelRecommendedScan()
                    pickerVisible = true
                } label: {
                    Label("Add app…", systemImage: "plus")
                }
                .compatGlassProminentButtonStyle()
                .disabled(hasActiveModal)
            }

            if let recent = suppression.tracker.mostRecent,
               prefs.whitelistedBundleIDs.contains(recent.bundleID) {
                suppressionBanner(recent)
                    .padding(.horizontal, SettingsLayout.pageInset)
                    .padding(.top, 16)
            }

            VStack(spacing: 0) {
                if prefs.whitelistedBundleIDs.isEmpty {
                    emptyState
                } else {
                    appList
                    Divider()
                    footerBar
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: SettingsRadius.secondaryCard, style: .continuous))
            .settingsCardSurface()
            .padding(.horizontal, SettingsLayout.pageInset)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: SettingsLayout.pageMaxWidth)
        .sheet(isPresented: $pickerVisible) {
            AppPickerSheet { picked in
                guard SettingsModalPresentationPolicy.canFinishSheet(
                    isMatchingSheetActive: pickerVisible,
                    hasFinished: false
                ) else { return }
                pickerVisible = false
                guard let bid = picked else { return }
                var updated = prefs.whitelistedBundleIDs
                if updated.contains(bid) {
                    selectedBundleID = bid
                    let format = NSLocalizedString(
                        "%@ is already excluded.",
                        comment: "Toast when picking an app that is already in the excluded list"
                    )
                    SettingsToastCenter.shared.show(
                        String(format: format, displayName(for: bid)),
                        systemImage: "info.circle",
                        tone: .neutral,
                        duration: 3.5
                    )
                } else {
                    updated.append(bid)
                    prefs.whitelistedBundleIDs = updated
                    selectedBundleID = bid
                }
            }
        }
        .alert(
            "Apply recommended apps?",
            isPresented: $confirmingRecommended,
            presenting: pendingRecommended
        ) { recommended in
            if prefs.whitelistedBundleIDs.isEmpty {
                Button("Apply") {
                    pendingRecommended = nil
                    prefs.whitelistedBundleIDs = recommended
                    selectedBundleID = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingRecommended = nil
                }
            } else {
                Button("Add missing") {
                    pendingRecommended = nil
                    let before = prefs.whitelistedBundleIDs
                    let merged = WhitelistSuggestions.merging(recommended, into: before)
                    let added = merged.count - before.count
                    if added > 0 {
                        prefs.whitelistedBundleIDs = merged
                        let format = NSLocalizedString(
                            added == 1 ? "Added %d recommended app." : "Added %d recommended apps.",
                            comment: "Toast after merging recommended excluded apps"
                        )
                        SettingsToastCenter.shared.show(
                            String(format: format, added),
                            systemImage: "checkmark.circle.fill",
                            tone: .success,
                            duration: 3.5
                        )
                    } else {
                        SettingsToastCenter.shared.show(
                            NSLocalizedString(
                                "All installed recommended apps are already excluded.",
                                comment: "Toast when no new recommended excluded apps were added"
                            ),
                            systemImage: "checkmark.circle",
                            tone: .neutral,
                            duration: 3.5
                        )
                    }
                }
                Button("Replace", role: .destructive) {
                    pendingRecommended = nil
                    let previous = prefs.whitelistedBundleIDs
                    let kept = Set(recommended)
                    for id in previous where !kept.contains(id) {
                        suppression.clear(bundleID: id)
                    }
                    prefs.whitelistedBundleIDs = recommended
                    selectedBundleID = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingRecommended = nil
                }
            }
        } message: { _ in
            if prefs.whitelistedBundleIDs.isEmpty {
                Text("Add installed apps from Halo's recommended set (IDEs, design tools, 3D engines, remote desktop) to your excluded apps.")
            } else {
                Text("Add missing keeps your current excluded apps and appends installed apps from Halo's recommended set. Replace overwrites your current list.")
            }
        }
        .onAppear {
            isHostInteractive = canDeliverInteractiveTasks
        }
        .task(id: whitelistMetadataKey) {
            await loadAppMetadata(for: whitelistMetadataKey)
        }
        .compatOnChange(of: prefs.whitelistedBundleIDs) { newList in
            if let selectedBundleID, !newList.contains(selectedBundleID) {
                self.selectedBundleID = nil
            }
        }
        .compatOnChange(of: confirmingRecommended) { isPresented in
            if !isPresented {
                pendingRecommended = nil
            }
        }
        .compatOnChange(of: isWindowOpen) { open in
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                isHostInteractive = false
                teardownTransientState()
            }
        }
        .compatOnChange(of: canDeliverInteractiveTasks) { interactive in
            isHostInteractive = interactive
            if !interactive {
                cancelRecommendedScan()
                cancelRevealTask()
            }
        }
        .onDisappear {
            isHostInteractive = false
            teardownTransientState()
        }
    }

    private func teardownTransientState() {
        cancelRecommendedScan()
        pickerVisible = false
        confirmingRecommended = false
        pendingRecommended = nil
        cancelRevealTask()
    }

    private func cancelRevealTask() {
        revealRequestID = UUID()
        revealTask?.cancel()
        revealTask = nil
        revealingBundleID = nil
    }

    private func cancelRecommendedScan() {
        recommendedScanID = UUID()
        recommendedScanTask?.cancel()
        recommendedScanTask = nil
        isScanningRecommended = false
    }

    private var recommendedButton: some View {
        Button("Apply recommended") {
            guard canDeliverInteractiveTasks,
                  isHostInteractive,
                  SettingsToastCenter.shared.isHostVisible,
                  SettingsModalPresentationPolicy.canPresentLocalModal(
                      hasLocalModal: hasActiveModal,
                      isBusy: isScanningRecommended,
                      canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
                  ) else { return }
            let scanID = UUID()
            recommendedScanID = scanID
            isScanningRecommended = true
            recommendedScanTask?.cancel()
            recommendedScanTask = Task { @MainActor in
                defer {
                    if recommendedScanID == scanID {
                        isScanningRecommended = false
                        recommendedScanTask = nil
                    }
                }
                let worker = Task.detached(priority: .userInitiated) { () -> [String] in
                    WhitelistSuggestions.filtered { bundleID in
                        guard !Task.isCancelled else { return false }
                        return AppIconResolver.liveApplicationURL(for: bundleID) != nil
                    }
                }
                let recommended = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled,
                      isHostInteractive,
                      SettingsToastCenter.shared.isHostVisible,
                      recommendedScanID == scanID,
                      SettingsModalPresentationPolicy.canPresentLocalModal(
                          hasLocalModal: hasActiveModal,
                          isBusy: false,
                          canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
                      ) else { return }
                guard !recommended.isEmpty else {
                    SettingsToastCenter.shared.show(
                        NSLocalizedString(
                            "No recommended apps are installed on this Mac.",
                            comment: "Toast when no curated recommended apps are installed"
                        ),
                        systemImage: "info.circle",
                        tone: .neutral,
                        duration: 3.5
                    )
                    return
                }
                pendingRecommended = recommended
                confirmingRecommended = true
            }
        }
        .compatGlassButtonStyle()
        .disabled(isScanningRecommended || hasActiveModal)
    }

    private var emptyState: some View {
        SettingsEmptyState(
            systemImage: "shield",
            title: "No excluded apps.",
            message: "Add apps that use the same shortcuts as Halo, such as games or editors."
        ) {
            recommendedButton
        }
    }

    private var appList: some View {
        let _ = iconCacheVersion
        return List(prefs.whitelistedBundleIDs, id: \.self, selection: $selectedBundleID) { id in
            let _ = iconCacheVersion
            let info = appInfo(for: id)
            HStack(spacing: 10) {
                if let icon = AppIconResolver.cachedIcon(for: id) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "app.dashed")
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.displayName)
                        .font(HaloFont.bodyMedium)
                        .lineLimit(1)
                    Text(id)
                        .font(HaloFont.monoCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                let suppressed = suppression.tracker.count(forBundleID: id)
                if suppressed > 0 {
                    let isDark = colorScheme == .dark
                    let pill = SettingsSecondaryChromePolicy.resolve(
                        isDark: isDark,
                        highContrast: colorSchemeContrast == .increased,
                        reduceTransparency: reduceTransparency
                    ).compactPill
                    let capsule = Capsule()
                    Text(String.localizedStringWithFormat(
                        NSLocalizedString("%d suppressed", comment: "Excluded app row: summons suppressed this session"),
                        suppressed
                    ))
                    .font(HaloFont.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background {
                        if pill.usesOpaqueBase {
                            ZStack {
                                capsule
                                    .fill(Color(.sRGB, white: pill.opaqueBaseWhite, opacity: 1.0))
                                    .allowsHitTesting(false)
                                capsule
                                    .fill(Color.primary.opacity(pill.neutralFillOpacity))
                                    .allowsHitTesting(false)
                            }
                        } else {
                            capsule.fill(Color.primary.opacity(pill.neutralFillOpacity))
                        }
                    }
                    .overlay {
                        if pill.badgeBorderWidth > 0 {
                            capsule
                                .strokeBorder(
                                    (isDark ? Color.white : Color.black).opacity(pill.badgeBorderOpacity),
                                    lineWidth: pill.badgeBorderWidth
                                )
                                .allowsHitTesting(false)
                        }
                    }
                    .fixedSize()
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .help(id)
            .contextMenu {
                if let cachedURL = info.url {
                    Button {
                        revealInFinder(bundleID: id, cachedURL: cachedURL)
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                    }
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(id, forType: .string)
                } label: {
                    Label("Copy Bundle ID", systemImage: "doc.on.doc")
                }
                Divider()
                Button(role: .destructive) {
                    removeBundleID(id)
                } label: {
                    Label("Remove", systemImage: "trash")
                }
            }
            .tag(id)
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .onDeleteCommand(perform: selectedBundleID.map { id in { removeBundleID(id) } })
        .accessibilityLabel(Text("Excluded Apps"))
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            Button {
                guard let id = selectedBundleID else { return }
                removeBundleID(id)
            } label: {
                Label("Remove selected", systemImage: "minus")
            }
            .compatGlassButtonStyle()
            .disabled(selectedBundleID == nil)
            Text(String.localizedStringWithFormat(
                prefs.whitelistedBundleIDs.count == 1
                    ? NSLocalizedString("%d app", comment: "Whitelist app count (singular)")
                    : NSLocalizedString("%d apps", comment: "Whitelist app count (plural)"),
                prefs.whitelistedBundleIDs.count
            ))
            .font(HaloFont.caption)
            .foregroundStyle(.secondary)
            Spacer()
            recommendedButton
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// "Why didn't Halo appear?" — the app that most recently swallowed a
    /// summon this session, with a one-click resume.
    private func suppressionBanner(_ recent: SuppressionEvent) -> some View {
        let count = suppression.tracker.count(forBundleID: recent.bundleID)
        let detailFormat: String
        switch recent.trigger {
        case .hotkey:
            detailFormat = NSLocalizedString(
                "Blocked %d× this session · last by shortcut",
                comment: "Excluded apps banner detail; %d = suppressed summons")
        case .doubleTap:
            detailFormat = NSLocalizedString(
                "Blocked %d× this session · last by double-tap",
                comment: "Excluded apps banner detail; %d = suppressed summons")
        }
        return HStack(spacing: 10) {
            Image(systemName: recent.trigger == .hotkey ? "keyboard" : "hand.tap")
                .font(HaloFont.bodyMedium)
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(String.localizedStringWithFormat(
                    NSLocalizedString("Halo didn't appear in %@", comment: "Excluded apps banner title; %@ = app name"),
                    displayName(for: recent.bundleID)
                ))
                .font(HaloFont.bodyMedium)
                .lineLimit(1)
                Text(String.localizedStringWithFormat(detailFormat, count))
                    .font(HaloFont.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Resume Halo") {
                removeBundleID(recent.bundleID)
            }
            .compatGlassButtonStyle()
            Button {
                suppression.clearAll()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help(Text("Dismiss"))
            .accessibilityLabel(Text("Dismiss"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .clipShape(RoundedRectangle(cornerRadius: SettingsRadius.secondaryCard, style: .continuous))
        .settingsCardSurface()
    }

    private func revealInFinder(bundleID id: String, cachedURL: URL) {
        guard canDeliverInteractiveTasks,
              isHostInteractive,
              SettingsToastCenter.shared.isHostVisible
        else { return }
        if revealTask != nil && revealingBundleID == id { return }
        let requestID = UUID()
        revealRequestID = requestID
        revealingBundleID = id
        revealTask?.cancel()
        revealTask = Task { @MainActor in
            defer {
                if revealRequestID == requestID {
                    revealTask = nil
                    revealingBundleID = nil
                }
            }
            let worker = Task.detached(priority: .userInitiated) { () -> RevealResolution? in
                guard !Task.isCancelled else { return nil }
                if let liveURL = AppIconResolver.liveApplicationURL(for: id) {
                    guard !Task.isCancelled else { return nil }
                    AppIconResolver.invalidateMissing(for: id)
                    let name = AppIconResolver.localizedAppName(for: liveURL)
                    var prefetchedIcon = false
                    if AppIconResolver.cachedIcon(for: id) == nil {
                        AppIconResolver.prefetchIcon(bundleID: id, url: liveURL)
                        prefetchedIcon = true
                    }
                    return .live(url: liveURL, displayName: name, prefetchedIcon: prefetchedIcon)
                }
                if FileManager.default.fileExists(atPath: cachedURL.path) {
                    return .cached(url: cachedURL)
                }
                return .missing
            }
            let outcome = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled,
                  isHostInteractive,
                  SettingsToastCenter.shared.isHostVisible,
                  revealRequestID == requestID,
                  prefs.whitelistedBundleIDs.contains(id),
                  let outcome
            else { return }

            switch outcome {
            case .live(let liveURL, let displayName, let prefetchedIcon):
                let previous = appInfoCache[id]
                if previous?.url != liveURL || previous?.displayName != displayName {
                    appInfoCache[id] = CachedAppInfo(displayName: displayName, url: liveURL)
                }
                if prefetchedIcon || previous?.url != liveURL {
                    iconCacheVersion &+= 1
                }
                NSWorkspace.shared.activateFileViewerSelecting([liveURL])
            case .cached(let url):
                NSWorkspace.shared.activateFileViewerSelecting([url])
            case .missing:
                appInfoCache[id] = CachedAppInfo(displayName: id, url: nil)
                SettingsToastCenter.shared.show(
                    NSLocalizedString(
                        "This app is no longer installed on this Mac.",
                        comment: "Toast when revealing an uninstalled excluded app in Finder"
                    ),
                    systemImage: "info.circle",
                    tone: .neutral,
                    duration: 3.5
                )
            }
        }
    }

    private func removeBundleID(_ id: String) {
        if revealingBundleID == id {
            cancelRevealTask()
        }
        prefs.whitelistedBundleIDs = prefs.whitelistedBundleIDs.filter { $0 != id }
        suppression.clear(bundleID: id)
        if selectedBundleID == id { selectedBundleID = nil }
    }

    private func displayName(for bundleID: String) -> String {
        appInfo(for: bundleID).displayName
    }

    private func appInfo(for bundleID: String) -> CachedAppInfo {
        appInfoCache[bundleID] ?? CachedAppInfo(displayName: bundleID, url: nil)
    }

    private func loadAppMetadata(for key: MetadataKey) async {
        guard SettingsWindowVisibilityPolicy.shouldRunWarmup(
            isWindowOpen: key.isWindowOpen,
            isMiniaturized: key.isWindowMiniaturized,
            isSystemSuspended: key.isSystemSuspended
        ) else { return }
        var seen = Set<String>()
        var uniqueIDs: [String] = []
        uniqueIDs.reserveCapacity(key.whitelistedBundleIDs.count + 1)
        for id in key.whitelistedBundleIDs where seen.insert(id).inserted {
            uniqueIDs.append(id)
        }
        if let recentID = key.recentSuppressedBundleID, seen.insert(recentID).inserted {
            uniqueIDs.append(recentID)
        }

        let activeSet = Set(uniqueIDs)
        guard !uniqueIDs.isEmpty else {
            if !appInfoCache.isEmpty {
                appInfoCache = [:]
            }
            return
        }

        let existing = appInfoCache
        let toResolve = uniqueIDs.filter { id in
            guard let cached = existing[id] else { return true }
            return cached.url != nil && AppIconResolver.cachedIcon(for: id) == nil
        }

        guard !toResolve.isEmpty else {
            if appInfoCache.keys.contains(where: { !activeSet.contains($0) }) {
                appInfoCache = appInfoCache.filter { activeSet.contains($0.key) }
            }
            return
        }

        let worker = Task.detached(priority: .userInitiated) { () -> (info: [String: CachedAppInfo], prefetchedIcon: Bool) in
            var resolved: [String: CachedAppInfo] = [:]
            resolved.reserveCapacity(toResolve.count)
            var prefetchedIcon = false
            for id in toResolve {
                if Task.isCancelled { return ([:], false) }
                let url = AppIconResolver.applicationURL(for: id)
                let name: String
                if let url {
                    name = AppIconResolver.localizedAppName(for: url)
                    AppIconResolver.prefetchIcon(bundleID: id, url: url)
                    prefetchedIcon = true
                } else {
                    name = id
                }
                resolved[id] = CachedAppInfo(displayName: name, url: url)
            }
            return (resolved, prefetchedIcon)
        }
        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled,
              key == whitelistMetadataKey,
              SettingsWindowVisibilityPolicy.shouldRunWarmup(
                  isWindowOpen: isWindowOpen,
                  isMiniaturized: isWindowMiniaturized,
                  isSystemSuspended: isSystemSuspended
              ) else { return }

        var updated = appInfoCache.filter { activeSet.contains($0.key) }
        for (id, info) in result.info {
            updated[id] = info
        }
        appInfoCache = updated
        if result.prefetchedIcon {
            iconCacheVersion &+= 1
        }
    }
}
