import AppKit
import SwiftUI
import HaloCore
import HaloUI

/// Native Settings → Apps card for managing which apps automatically switch
/// Halo to the active profile when they gain focus.
struct AutoSwitchRulesCard: View {
    @ObservedObject var prefs: AppPreferences

    @State private var showingPicker = false
    @State private var reassignedNotice: String?

    private var triggerBundleIDs: [String] {
        prefs.triggerBundleIDs(for: prefs.activeProfileID)
    }

    private var profileColor: Color {
        prefs.activeProfile.tint?.swiftUIColor ?? Color.accentColor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerRow
            contentArea
            if let notice = reassignedNotice {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                    Text(notice)
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
            } else if !prefs.autoSwitchProfileEnabled && !triggerBundleIDs.isEmpty {
                Text("Auto-switch is currently turned off for all profiles.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(NSColor.windowBackgroundColor).opacity(0.5))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .sheet(isPresented: $showingPicker) {
            AppPickerSheet { picked in
                showingPicker = false
                guard let bundleID = picked else { return }
                let previousOwner = prefs.profiles.first {
                    $0.id != prefs.activeProfileID && $0.triggerBundleIDs.contains(bundleID)
                }?.name
                prefs.addTriggerApp(bundleID, to: prefs.activeProfileID)
                if let previousOwner {
                    let appName = ProfileTransferUI.displayName(for: bundleID)
                    reassignedNotice = String(
                        format: NSLocalizedString(
                            "Reassigned %@ from \"%@\" to this profile.",
                            comment: "Auto-switch trigger reassignment notice"
                        ),
                        appName,
                        previousOwner
                    )
                } else {
                    reassignedNotice = nil
                }
            }
        }
        .compatOnChange(of: prefs.activeProfileID) { _ in
            reassignedNotice = nil
        }
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(prefs.autoSwitchProfileEnabled ? profileColor : Color.secondary)
            Text("Auto-switch on app focus")
                .font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 8)
            Toggle(
                isOn: Binding(
                    get: { prefs.autoSwitchProfileEnabled },
                    set: { prefs.autoSwitchProfileEnabled = $0 }
                )
            ) {
                EmptyView()
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("Enable automatic profile switching when bound apps gain focus")
            .accessibilityLabel(Text("Enable automatic profile switching when bound apps gain focus"))

            Button {
                showingPicker = true
            } label: {
                Label("Add app", systemImage: "plus")
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var contentArea: some View {
        if triggerBundleIDs.isEmpty {
            Text("Automatically switch to this profile when any chosen app becomes active. Manual Tab switches stay sticky until you switch apps.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(triggerBundleIDs, id: \.self) { bundleID in
                    TriggerAppChip(
                        bundleID: bundleID,
                        isDimmed: !prefs.autoSwitchProfileEnabled,
                        onRemove: {
                            reassignedNotice = nil
                            prefs.removeTriggerApp(bundleID, from: prefs.activeProfileID)
                        }
                    )
                }
            }
        }
    }
}

/// Compact chip representing a single bound trigger app with its icon,
/// display name, and an inline remove button.
private struct TriggerAppChip: View {
    let bundleID: String
    let isDimmed: Bool
    let onRemove: () -> Void

    @State private var icon: NSImage?

    private var displayName: String {
        ProfileTransferUI.displayName(for: bundleID)
    }

    private var removeLabel: String {
        String(
            format: NSLocalizedString(
                "Remove %@ from auto-switch",
                comment: "Remove auto-switch trigger app"
            ),
            displayName
        )
    }

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "app.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 16, height: 16)
            .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))

            Text(displayName)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(removeLabel)
            .accessibilityLabel(Text(removeLabel))
        }
        .padding(.leading, 8)
        .padding(.trailing, 5)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
        )
        .opacity(isDimmed ? 0.55 : 1)
        .task(id: bundleID) {
            icon = AppIconResolver.icon(for: bundleID)
        }
    }
}
