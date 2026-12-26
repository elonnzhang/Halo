import AppKit
import SwiftUI
import HaloCore
import HaloUI

/// Manages the frontmost apps where Halo's chord + double-tap triggers are suppressed.
/// Orthogonal to Apps tab pins — `AppPreferences.whitelistedBundleIDs`
/// has its own storage key.
struct WhitelistTab: View {
    @ObservedObject var prefs: AppPreferences
    @ObservedObject private var suppression = SuppressionMonitor.shared

    private struct CachedAppInfo {
        let displayName: String
        let url: URL?
    }

    @State private var selectedBundleID: String?
    @State private var pickerVisible = false
    @State private var confirmingRecommended = false
    @State private var pendingRecommended: [String]?
    // Cache for Launch Services app metadata — `NSWorkspace.urlForApplication`
    // is a Launch Services hop that's free per-call but running it per row per
    // SwiftUI redraw adds up on a 20-row whitelist that re-renders on every
    // selection change.
    @State private var appInfoCache: [String: CachedAppInfo] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(
                .whitelist,
                subtitle: "Halo won't summon while these apps are frontmost."
            ) {
                Button { pickerVisible = true } label: {
                    Label("Add app…", systemImage: "plus")
                }
                .compatGlassProminentButtonStyle()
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
            prepopulateAppInfoCache(for: prefs.whitelistedBundleIDs)
        }
        .compatOnChange(of: prefs.whitelistedBundleIDs) { newList in
            prepopulateAppInfoCache(for: newList)
            if let selectedBundleID, !newList.contains(selectedBundleID) {
                self.selectedBundleID = nil
            }
        }
        .compatOnChange(of: confirmingRecommended) { isPresented in
            if !isPresented {
                pendingRecommended = nil
            }
        }
    }

    private var recommendedButton: some View {
        Button("Apply recommended") {
            let recommended = WhitelistSuggestions.installedSubset()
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
        .compatGlassButtonStyle()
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
        List(prefs.whitelistedBundleIDs, id: \.self, selection: $selectedBundleID) { id in
            let info = appInfo(for: id)
            HStack(spacing: 10) {
                if let icon = AppIconResolver.icon(for: id) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "app.dashed")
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
                    Text(String.localizedStringWithFormat(
                        NSLocalizedString("%d suppressed", comment: "Excluded app row: summons suppressed this session"),
                        suppressed
                    ))
                    .font(HaloFont.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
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
                        if let liveURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                            if liveURL != cachedURL {
                                let name = (liveURL.lastPathComponent as NSString).deletingPathExtension
                                appInfoCache[id] = CachedAppInfo(displayName: name, url: liveURL)
                            }
                            NSWorkspace.shared.activateFileViewerSelecting([liveURL])
                        } else if FileManager.default.fileExists(atPath: cachedURL.path) {
                            NSWorkspace.shared.activateFileViewerSelecting([cachedURL])
                        } else {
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

    private func removeBundleID(_ id: String) {
        prefs.whitelistedBundleIDs = prefs.whitelistedBundleIDs.filter { $0 != id }
        suppression.clear(bundleID: id)
        if selectedBundleID == id { selectedBundleID = nil }
    }

    private func displayName(for bundleID: String) -> String {
        appInfo(for: bundleID).displayName
    }

    private func resolveAppInfo(for bundleID: String) -> CachedAppInfo {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let name = url.map { ($0.lastPathComponent as NSString).deletingPathExtension } ?? bundleID
        return CachedAppInfo(displayName: name, url: url)
    }

    private func prepopulateAppInfoCache(for bundleIDs: [String]) {
        for bundleID in bundleIDs where appInfoCache[bundleID] == nil {
            appInfoCache[bundleID] = resolveAppInfo(for: bundleID)
        }
    }

    private func appInfo(for bundleID: String) -> CachedAppInfo {
        appInfoCache[bundleID] ?? resolveAppInfo(for: bundleID)
    }
}
