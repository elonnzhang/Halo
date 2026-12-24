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
            SettingsPageHeader(.whitelist) {
                Button { pickerVisible = true } label: {
                    Label("Add app…", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            Text("Halo won't summon while these apps are frontmost.")
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)

            GroupBox {
                if prefs.whitelistedBundleIDs.isEmpty {
                    emptyState
                } else {
                    appList
                    Divider()
                    footerBar
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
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
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "shield")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No excluded apps.").font(.headline)
            Text("Add apps that use the same shortcuts as Halo, such as games or editors.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            recommendedButton
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var appList: some View {
        List(prefs.whitelistedBundleIDs, id: \.self, selection: $selectedBundleID) { id in
            HStack(spacing: 10) {
                if let icon = AppIconResolver.icon(for: id) {
                    Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                } else {
                    Image(systemName: "app.dashed").frame(width: 28, height: 28)
                }
                Text(displayName(for: id))
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer()
                Text(id)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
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
            .buttonStyle(.bordered)
            .disabled(selectedBundleID == nil)
            Text(String.localizedStringWithFormat(
                NSLocalizedString("%d apps", comment: "Whitelist app count"),
                prefs.whitelistedBundleIDs.count
            ))
            .font(.callout)
            .foregroundStyle(.secondary)
            Spacer()
            recommendedButton
        }
        .padding(10)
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
