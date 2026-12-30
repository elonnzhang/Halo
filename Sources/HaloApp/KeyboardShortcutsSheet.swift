import SwiftUI
import HaloCore
import HaloUI

/// Native Golden Gate quick-reference sheet listing Halo's keyboard shortcuts
/// across Wheel, Action Arc, ALL Launchpad, and Settings & Practice.
struct KeyboardShortcutsSheet: View {
    @ObservedObject var prefs: AppPreferences
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private struct ShortcutSection: Identifiable {
        let id: String
        let title: LocalizedStringKey
        let systemImage: String
        let items: [ShortcutItem]
    }

    private struct ShortcutItem: Identifiable {
        let id: String
        let keyCaps: [String]
        let action: LocalizedStringKey
        var usesLiveKeyCap: Bool = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HaloSheetHeader(
                "Keyboard Shortcuts",
                subtitle: NSLocalizedString(
                    "Quick reference for Halo's wheel, actions, and search.",
                    comment: "Subtitle for the Keyboard Shortcuts reference sheet"
                )
            ) {
                Image(systemName: "keyboard")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(sections) { section in
                        sectionView(section)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }

            Divider()

            HaloSheetFooter {
                Text("Customize the summon hotkey in Controls.")
                    .font(HaloFont.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } trailing: {
                Button("Done") { dismiss() }
                    .compatGlassProminentButtonStyle()
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 540, height: 520)
        .background {
            // Register a real AppKit `.cancelAction` key equivalent on a 1×1
            // transparent leaf so Esc always dismisses across macOS 13–26 even
            // when Full Keyboard Access is off, while keeping the visible Done
            // button bound to Return (`.defaultAction`).
            Button(action: { dismiss() }) {
                Color.clear.frame(width: 1, height: 1)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onExitCommand { dismiss() }
    }

    // MARK: - Sections

    private var summonHotkeyLabel: String {
        let summonHotkey = prefs.summonHotkey
        let modifiers = summonHotkey.modifiers.symbols
        let key = KeyName.label(for: summonHotkey.keyCode)
        return modifiers.isEmpty ? key : "\(modifiers) \(key)"
    }

    private var sections: [ShortcutSection] {
        [
            ShortcutSection(
                id: "wheel",
                title: "Wheel",
                systemImage: "circle.hexagongrid",
                items: [
                    ShortcutItem(
                        id: "wheel.summon",
                        keyCaps: [summonHotkeyLabel],
                        action: "Summon & release to switch",
                        usesLiveKeyCap: true
                    ),
                    ShortcutItem(
                        id: "wheel.profiles",
                        keyCaps: ["Tab", "⇧Tab"],
                        action: "Switch profiles & enter ALL"
                    ),
                    ShortcutItem(
                        id: "wheel.digits",
                        keyCaps: ["1–9, 0, -, ="],
                        action: "Jump directly to slot"
                    ),
                    ShortcutItem(
                        id: "wheel.action-arc",
                        keyCaps: ["⇧"],
                        action: "Open Action Arc"
                    ),
                    ShortcutItem(
                        id: "wheel.pin",
                        keyCaps: ["⌘P"],
                        action: "Pin or unpin hovered app"
                    ),
                    ShortcutItem(
                        id: "wheel.cancel",
                        keyCaps: ["Esc"],
                        action: "Cancel without switching"
                    ),
                ]
            ),
            ShortcutSection(
                id: "action-arc",
                title: "Action Arc",
                systemImage: "sparkles",
                items: [
                    ShortcutItem(
                        id: "arc.chips",
                        keyCaps: ["1–6"],
                        action: "Run built-in or custom chip"
                    ),
                    ShortcutItem(
                        id: "arc.windows",
                        keyCaps: ["↑", "↓"],
                        action: "Select open window capsule"
                    ),
                    ShortcutItem(
                        id: "arc.raise",
                        keyCaps: ["Return"],
                        action: "Raise selected window"
                    ),
                ]
            ),
            ShortcutSection(
                id: "all-launchpad",
                title: "ALL Launchpad",
                systemImage: "square.grid.2x2",
                items: [
                    ShortcutItem(
                        id: "all.pin",
                        keyCaps: ["⌘P"],
                        action: "Pin or unpin app in active profile"
                    ),
                    ShortcutItem(
                        id: "all.running",
                        keyCaps: ["⌘L"],
                        action: "Toggle running apps only"
                    ),
                    ShortcutItem(
                        id: "all.reveal",
                        keyCaps: ["⌘R"],
                        action: "Reveal selected app in Finder"
                    ),
                    ShortcutItem(
                        id: "all.quit",
                        keyCaps: ["⌘Q"],
                        action: "Quit running selected app"
                    ),
                    ShortcutItem(
                        id: "all.zoom",
                        keyCaps: ["⌘+", "⌘-", "⌘0"],
                        action: "Zoom grid in, out, or reset"
                    ),
                    ShortcutItem(
                        id: "all.clear",
                        keyCaps: ["⌘⌫"],
                        action: "Clear search query"
                    ),
                    ShortcutItem(
                        id: "all.escape",
                        keyCaps: ["Esc"],
                        action: "Clear search, or close ALL"
                    ),
                ]
            ),
            ShortcutSection(
                id: "settings-practice",
                title: "Settings & Practice",
                systemImage: "gearshape",
                items: [
                    ShortcutItem(
                        id: "settings.tabs",
                        keyCaps: ["⌘1–⌘7"],
                        action: "Jump between Settings tabs"
                    ),
                    ShortcutItem(
                        id: "settings.shortcuts",
                        keyCaps: ["⌘/"],
                        action: "Show keyboard shortcuts"
                    ),
                    ShortcutItem(
                        id: "diagnostics.find",
                        keyCaps: ["⌘F"],
                        action: "Focus log filter in Diagnostics"
                    ),
                    ShortcutItem(
                        id: "diagnostics.pin",
                        keyCaps: ["⌘P"],
                        action: "Pin or unpin selected Constellation app"
                    ),
                    ShortcutItem(
                        id: "studio.petals",
                        keyCaps: ["⌘[", "⌘]"],
                        action: "Previous or next app petal in Studio"
                    ),
                    ShortcutItem(
                        id: "practice.modes",
                        keyCaps: ["⌘1–⌘3"],
                        action: "Switch Practice mode"
                    ),
                    ShortcutItem(
                        id: "practice.profiles",
                        keyCaps: ["⌘[", "⌘]"],
                        action: "Switch practiced profile in Practice Arena"
                    ),
                    ShortcutItem(
                        id: "practice.actions",
                        keyCaps: ["⌘R", "⌘C"],
                        action: "Restart drill or copy Practice summary"
                    ),
                ]
            ),
        ]
    }

    // MARK: - Section & Row Views

    private func sectionView(_ section: ShortcutSection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, alignment: .center)
                    .accessibilityHidden(true)
                Text(section.title)
                    .font(HaloFont.sectionTitle)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            SettingsGroupedCard {
                ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                    shortcutRow(item)
                    if index < section.items.count - 1 {
                        SettingsRowDivider()
                    }
                }
            }
        }
    }

    private func shortcutRow(_ item: ShortcutItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(item.action)
                .font(HaloFont.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 12)

            HStack(spacing: 4) {
                ForEach(Array(item.keyCaps.enumerated()), id: \.offset) { index, cap in
                    if index > 0 {
                        Text(verbatim: "/")
                            .font(HaloFont.caption)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    keyCapPill(cap, live: item.usesLiveKeyCap)
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, SettingsLayout.cardHorizontalPadding)
        .padding(.vertical, 9)
        .frame(minHeight: 38)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func keyCapPill(_ label: String, live: Bool) -> some View {
        if live {
            Text(verbatim: label)
                .font(HaloFont.monoCaption)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .modifier(KeyCapChip(active: false))
        } else {
            let isIncreasedContrast = colorSchemeContrast == .increased
            let isDark = colorScheme == .dark
            let style = SettingsStaticKeycapStyle.resolve(
                isDark: isDark,
                highContrast: isIncreasedContrast,
                reduceTransparency: reduceTransparency
            )
            let shape = RoundedRectangle(cornerRadius: SettingsRadius.badge, style: .continuous)
            let borderColor: Color = (style.usesOpaqueBase || isIncreasedContrast)
                ? (isDark ? Color.white.opacity(style.borderOpacity) : Color.black.opacity(style.borderOpacity))
                : SettingsLayout.groupStroke
            Text(verbatim: label)
                .font(HaloFont.monoCaption)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background {
                    if style.usesOpaqueBase {
                        shape
                            .fill(Color(.sRGB, white: style.opaqueFillWhite, opacity: style.opaqueFillOpacity))
                            .allowsHitTesting(false)
                    } else if isIncreasedContrast {
                        shape.fill(isDark ? Color.black.opacity(0.76) : Color.white.opacity(0.94))
                    } else {
                        shape.fill(SettingsLayout.controlFill)
                    }
                }
                .overlay(
                    shape
                        .strokeBorder(borderColor, lineWidth: style.borderWidth)
                        .allowsHitTesting(false)
                )
                .shadow(color: SettingsLayout.cardShadow, radius: 1, y: 0.5)
        }
    }
}
