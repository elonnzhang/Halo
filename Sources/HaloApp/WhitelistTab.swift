import AppKit
import SwiftUI
import HaloCore
import HaloUI

/// Manages the frontmost apps where Halo's chord + double-tap triggers are suppressed.
/// Orthogonal to Apps tab pins — `AppPreferences.whitelistedBundleIDs`
/// has its own storage key.
struct WhitelistTab: View {
    @ObservedObject var prefs: AppPreferences

    @State private var selectedBundleID: String?
    @State private var pickerVisible = false
    @State private var confirmingRecommendedReplace = false
    // Cache for `displayName(for:)` — `NSWorkspace.urlForApplication` is
    // a Launch Services hop that's free per-call but the previous impl
    // ran it per row per SwiftUI redraw, which adds up on a 20-row
    // whitelist that re-renders on every selection change.
    @State private var nameCache: [String: String] = [:]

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
                if !updated.contains(bid) { updated.append(bid) }
                prefs.whitelistedBundleIDs = updated
                selectedBundleID = bid
            }
        }
        .alert("Replace excluded apps with recommended apps?", isPresented: $confirmingRecommendedReplace) {
            Button("Cancel", role: .cancel) {}
            Button("Replace", role: .destructive) {
                prefs.whitelistedBundleIDs = WhitelistSuggestions.installedSubset()
                selectedBundleID = nil
            }
        } message: {
            Text("Your current list will be replaced with installed apps from Halo's recommended set (IDEs, design tools, 3D engines, remote desktop).")
        }
    }

    private var recommendedButton: some View {
        Button("Apply recommended") { confirmingRecommendedReplace = true }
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
            HStack(spacing: 10) {
                if let icon = AppIconResolver.icon(for: id) {
                    Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                } else {
                    Image(systemName: "app.dashed").frame(width: 28, height: 28)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName(for: id))
                        .font(HaloFont.bodyMedium)
                        .lineLimit(1)
                    Text(id)
                        .font(HaloFont.monoCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .help(id)
            .tag(id)
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .accessibilityLabel(Text("Excluded Apps"))
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            Button {
                guard let id = selectedBundleID else { return }
                prefs.whitelistedBundleIDs = prefs.whitelistedBundleIDs.filter { $0 != id }
                selectedBundleID = nil
            } label: {
                Label("Remove selected", systemImage: "minus")
            }
            .compatGlassButtonStyle()
            .disabled(selectedBundleID == nil)
            Text(String.localizedStringWithFormat(
                NSLocalizedString("%d apps", comment: "Whitelist app count"),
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

    private func displayName(for bundleID: String) -> String {
        if let cached = nameCache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return bundleID }
        let name = (url.lastPathComponent as NSString).deletingPathExtension
        // @State writes inside view body trigger an immediate re-render
        // loop, so defer the cache update one runloop tick.
        DispatchQueue.main.async { nameCache[bundleID] = name }
        return name
    }
}
