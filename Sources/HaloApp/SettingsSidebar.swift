import SwiftUI
import HaloCore

/// Each destination is reachable directly from the sidebar, including
/// the app-specific editor opened from the Action Arc.
enum SettingsSection: String, CaseIterable, Identifiable {
    case controls, appearance, apps
    case actions, whitelist
    case system, about

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .controls:   NSLocalizedString("Controls", comment: "Settings sidebar label")
        case .appearance: NSLocalizedString("Appearance", comment: "Settings sidebar label")
        case .apps:       NSLocalizedString("Apps & Profiles", comment: "Settings sidebar label")
        case .actions:    NSLocalizedString("Actions", comment: "Settings sidebar label")
        case .whitelist:  NSLocalizedString("Excluded Apps", comment: "Settings sidebar label")
        case .system:     NSLocalizedString("System Settings", comment: "Settings sidebar label")
        case .about:      NSLocalizedString("About", comment: "Settings sidebar label")
        }
    }

    var systemImage: String {
        switch self {
        case .controls:   "command"
        case .appearance: "circle.lefthalf.filled"
        case .apps:       "square.grid.2x2.fill"
        case .actions:    "bolt.fill"
        case .whitelist:  "shield.fill"
        case .system:     "gearshape.fill"
        case .about:      "info.circle.fill"
        }
    }

    var hint: LocalizedStringKey {
        switch self {
        case .controls:   "Hotkey, double-tap and navigation"
        case .appearance: "Theme, wheel layout, ALL grid and sound"
        case .apps:       "Profiles, slots, and app bindings"
        case .actions:    "Customize Action Arc chips"
        case .whitelist:  "Keep Halo out of selected apps"
        case .system:     "Startup, language and diagnostics"
        case .about:      "Version, diagnostics, and links"
        }
    }

    var iconColor: Color {
        switch self {
        case .controls:   .blue
        case .appearance: .indigo
        case .apps:       .purple
        case .actions:    .orange
        case .whitelist:  .green
        case .system:     .gray
        case .about:      .secondary
        }
    }
}

struct SettingsSidebar: View {
    @Binding var selection: SettingsSection

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Halo").font(.title3.bold())
                    Text(verbatim: "v" + Halo.version)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)

            List(selection: Binding<SettingsSection?>(
                get: { selection },
                set: { if let section = $0 { selection = section } }
            )) {
                Section {
                    row(.controls)
                    row(.appearance)
                    row(.apps)
                }
                Section {
                    row(.actions)
                    row(.whitelist)
                }
                Section {
                    row(.system)
                    row(.about)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
        // Leave the traffic lights and their drag region clear.
        .padding(.top, 40)
        .background(.regularMaterial)
    }

    private func row(_ section: SettingsSection) -> some View {
        HStack(spacing: 9) {
            Image(systemName: section.systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(
                    section.iconColor.gradient,
                    in: RoundedRectangle(cornerRadius: SettingsRadius.badge, style: .continuous)
                )
                .accessibilityHidden(true)
            Text(section.localizedTitle)
                .lineLimit(1)
        }
        .padding(.vertical, 5)
        .listRowSeparator(.hidden)
        .tag(section)
        .accessibilityHint(Text(section.hint))
    }
}

/// Shared alignment for the page heading and its primary actions.
struct SettingsPageHeader<Actions: View>: View {
    let section: SettingsSection
    let actions: Actions

    init(_ section: SettingsSection, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.section = section
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(section.localizedTitle)
                .font(.system(size: 22, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            actions
        }
        .frame(minHeight: 30)
        .padding(.horizontal, 24)
        .padding(.top, 22)
        .padding(.bottom, 8)
    }
}
