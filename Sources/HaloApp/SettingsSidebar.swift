import AppKit
import SwiftUI
import HaloCore
import HaloUI

/// Each destination is reachable directly from the sidebar, including
/// the app-specific editor opened from the Action Arc.
enum SettingsSection: String, CaseIterable, Identifiable {
    case controls, appearance, apps
    case actions, whitelist
    case system, about

    var id: String { rawValue }

    /// 1-based digit (`1`…`7`) matching `allCases` order for native `⌘1`–`⌘7` navigation.
    var shortcutDigit: Character? {
        guard let index = Self.allCases.firstIndex(of: self),
              index < 9 else { return nil }
        return Character("\(index + 1)")
    }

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

    /// Clean, lightweight monochrome SF Symbols matching macOS 27 Golden Gate.
    var systemImage: String {
        switch self {
        case .controls:   "slider.horizontal.3"
        case .appearance: "circle.lefthalf.filled"
        case .apps:       "square.grid.2x2"
        case .actions:    "sparkles"
        case .whitelist:  "nosign"
        case .system:     "gearshape"
        case .about:      "info.circle"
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
}

struct SettingsSidebar: View {
    @Binding var selection: SettingsSection
    /// macOS 26+: the sidebar column of a `NavigationSplitView`, which
    /// supplies the native system sidebar surface, traffic-light inset, and
    /// selection highlight. Otherwise a hand-laid full-height material column.
    var systemColumn = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        Group {
            if systemColumn {
                sectionList
                    .listStyle(.sidebar)
                    .frame(minWidth: 200)
                    .safeAreaInset(edge: .top, spacing: 6) {
                        brand.frame(maxWidth: .infinity, alignment: .leading)
                    }
            } else {
                let surfaceStyle = SettingsSidebarSurfaceStyle.resolve(
                    isDark: colorScheme == .dark,
                    highContrast: colorSchemeContrast == .increased,
                    reduceTransparency: reduceTransparency
                )
                VStack(alignment: .leading, spacing: 10) {
                    brand
                    sectionList
                        .listStyle(.inset)
                        .scrollContentBackground(.hidden)
                }
                // Leave the traffic lights and their drag region clear.
                .padding(.top, 40)
                .background(
                    surfaceStyle.usesTranslucentMaterial
                        ? AnyShapeStyle(.regularMaterial)
                        : AnyShapeStyle(
                            Color(
                                .sRGB,
                                white: surfaceStyle.opaqueBackgroundWhite,
                                opacity: surfaceStyle.opaqueBackgroundOpacity
                            )
                        )
                )
                .overlay(alignment: .trailing) {
                    if !surfaceStyle.usesTranslucentMaterial && surfaceStyle.trailingDividerOpacity > 0 {
                        Rectangle()
                            .fill(
                                (colorScheme == .dark ? Color.white : Color.black)
                                    .opacity(surfaceStyle.trailingDividerOpacity)
                            )
                            .frame(width: surfaceStyle.trailingDividerWidth)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
    }

    private var brand: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Halo")
                    .font(.system(size: 18, weight: .bold))
                Text(verbatim: "v" + Halo.version)
                    .font(HaloFont.micro)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 4)
    }

    private var sectionList: some View {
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
    }

    private func row(_ section: SettingsSection) -> some View {
        let isSelected = selection == section
        return HStack(spacing: 9) {
            SettingsSectionBadge(section: section, isSelected: isSelected)
            Text(section.localizedTitle)
                .font(isSelected ? HaloFont.bodyMedium : HaloFont.body)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
        .listRowSeparator(.hidden)
        .tag(section)
        .help(rowHelp(for: section))
        .accessibilityHint(Text(section.hint))
    }

    private func rowHelp(for section: SettingsSection) -> Text {
        if let digit = section.shortcutDigit {
            return Text(verbatim: "\(section.localizedTitle) (⌘\(digit))")
        }
        return Text(verbatim: section.localizedTitle)
    }
}

/// Golden Gate page header: authoritative title + concise subtitle on the left,
/// refined action controls on the right, aligned cleanly to the grouped-section
/// inset. On scrolling pages it pins as a scroll-edge bar (`compatScrollEdgeBar`).
struct SettingsPageHeader<Actions: View>: View {
    let section: SettingsSection
    let subtitle: LocalizedStringKey?
    let actions: Actions

    init(
        _ section: SettingsSection,
        subtitle: LocalizedStringKey? = nil,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.section = section
        self.subtitle = subtitle
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(section.localizedTitle)
                    .font(HaloFont.pageTitle)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle ?? section.hint)
                    .font(HaloFont.pageSubtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                actions
            }
            .compatGlassEffectContainer(spacing: 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SettingsLayout.pageInset)
        .padding(.top, 22)
        .padding(.bottom, 8)
    }
}
