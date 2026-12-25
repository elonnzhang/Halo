import SwiftUI
import AppKit
import HaloCore
import HaloUI

/// Settings → Actions: bind ONE custom Action Arc chip per app.
///
/// The arc is built into Halo as 3 fixed builtins (close / fullscreen / hide)
/// plus a 4th user-bound custom. This tab manages that 4th chip per app.
/// `AppPreferences.actions(forBundleID:)` still stores `[HaloAction]` but
/// the arc renderer reads only `.first`; users can only have one here.
struct ActionsTab: View {
    @ObservedObject var prefs: AppPreferences
    @Binding var focusBundleID: String?

    @State private var selectedBundleID: String?
    @State private var sheet: Destination?

    private enum Destination: Identifiable {
        case picker
        case editor(ActionEditorTarget)

        var id: String {
            switch self {
            case .picker: "picker"
            case .editor(let target): target.id.uuidString
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(
                .actions,
                subtitle: "Press Shift on the wheel to open the Action Arc for the highlighted app."
            ) {
                Button { sheet = .picker } label: {
                    Label("Add app…", systemImage: "plus")
                }
                .compatGlassProminentButtonStyle()
            }
            Group {
                let apps = sortedBundleIDs
                if apps.isEmpty {
                    VStack(spacing: 16) {
                        SettingsEmptyState(
                            systemImage: "bolt.circle",
                            title: "Choose an app to set up its custom action."
                        )
                        chipExplainer
                        Button {
                            sheet = .picker
                        } label: {
                            Label("Add app…", systemImage: "plus")
                        }
                        .compatGlassButtonStyle()
                    }
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 0) {
                        appList(apps)
                            .frame(width: 194)
                        Divider()
                        actionDetail
                            .frame(maxWidth: .infinity)
                    }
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
        .onAppear {
            selectedBundleID = focusBundleID ?? sortedBundleIDs.first
            focusBundleID = nil
        }
        .compatOnChange(of: focusBundleID) { id in
            guard let id else { return }
            selectedBundleID = id
            focusBundleID = nil
        }
        .sheet(item: $sheet) { destination in
            switch destination {
            case .picker:
                AppPickerSheet { picked in
                    guard let picked else {
                        sheet = nil
                        return
                    }
                    editAction(for: picked)
                }
            case .editor(let target):
                ActionEditorSheet(target: target) { saved in
                    sheet = nil
                    guard let saved else { return }
                    if target.existing != nil {
                        // The Arc uses the first action. Older profiles can store more.
                        prefs.updateAction(saved, at: 0, forBundleID: target.bundleID)
                    } else {
                        prefs.setActions([saved], forBundleID: target.bundleID)
                    }
                    selectedBundleID = target.bundleID
                }
            }
        }
    }

    private func editAction(for id: String) {
        let current = prefs.actions(forBundleID: id).first
        sheet = .editor(ActionEditorTarget(bundleID: id, existing: current))
    }

    private func appList(_ apps: [String]) -> some View {
        List(apps, id: \.self, selection: $selectedBundleID) { id in
            HStack(spacing: 8) {
                if let icon = AppIconResolver.icon(for: id) {
                    Image(nsImage: icon).resizable().frame(width: 24, height: 24)
                }
                Text(ProfileTransferUI.displayName(for: id)).lineLimit(1)
            }
            .padding(.vertical, 5)
            .help(id)
            .tag(id)
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .accessibilityLabel(Text("Apps"))
    }

    private var actionDetail: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let id = selectedBundleID {
                detailHeader(for: id)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        chipExplainer
                        currentCustomRow(for: id)
                    }
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
                }
            } else {
                SettingsEmptyState(
                    systemImage: "bolt.circle",
                    title: "Pick an app on the left, or add one"
                )
                .frame(maxHeight: .infinity)
            }
        }
    }

    private func detailHeader(for id: String) -> some View {
        HStack(spacing: 10) {
            if let icon = AppIconResolver.icon(for: id) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 28, height: 28)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(ProfileTransferUI.displayName(for: id))
                    .lineLimit(1)
                    .font(.headline)
                Text(id)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !prefs.actions(forBundleID: id).isEmpty {
                Button(role: .destructive) {
                    let removed = prefs.actions(forBundleID: id)
                    let appName = ProfileTransferUI.displayName(for: id)
                    prefs.setActions([], forBundleID: id)
                    selectedBundleID = sortedBundleIDs.first { $0 != id }
                    let message = String(
                        format: NSLocalizedString(
                            "Removed custom action for %@",
                            comment: "Toast message shown after removing an app's custom action"
                        ),
                        appName
                    )
                    SettingsToastCenter.shared.show(
                        message,
                        systemImage: "trash",
                        tone: .neutral,
                        duration: 5.0,
                        actionTitle: NSLocalizedString("Undo", comment: "Undo action button title")
                    ) {
                        prefs.setActions(removed, forBundleID: id)
                        selectedBundleID = id
                        SettingsFocusCoordinator.shared.requestFocus(.actions, bundleID: id)
                    }
                } label: {
                    Label("Remove this app's custom action", systemImage: "trash")
                        .labelStyle(.iconOnly)
                }
                .help("Remove this app's custom action")
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// Show the arc layout so the user knows where the custom chip sits.
    private var chipExplainer: some View {
        VStack(spacing: 12) {
            Text("Arc chips")
                .font(HaloFont.microSemibold)
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            HStack(spacing: 24) {
                chipPreview(symbol: "power", color: Color(red: 1, green: 0.27, blue: 0.23), label: "Quit", builtin: true)
                chipPreview(symbol: "arrow.up.left.and.arrow.down.right", color: Color(red: 0.97, green: 0.71, blue: 0), label: "Fullscreen", builtin: true)
                chipPreview(symbol: "moon", color: Color(red: 0.23, green: 0.51, blue: 0.96), label: "Hide", builtin: true)
                chipPreview(symbol: "wand.and.stars", color: Color(red: 0.11, green: 0.73, blue: 0.33), label: "Custom", builtin: false, isCustomSlot: true)
            }
            Text("Three system chips are fixed across every app. The fourth is yours.")
                .multilineTextAlignment(.center)
                .font(HaloFont.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                .fill(SettingsLayout.controlFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                .strokeBorder(SettingsLayout.groupStroke, lineWidth: 0.75)
        )
    }

    private func chipPreview(
        symbol: String,
        color: Color,
        label: LocalizedStringKey,
        builtin: Bool,
        isCustomSlot: Bool = false
    ) -> some View {
        VStack(spacing: 5) {
            ZStack {
                Circle()
                    .fill(Color(red: 0.14, green: 0.16, blue: 0.19))
                    .overlay(Circle().strokeBorder(isCustomSlot ? color : color.opacity(0.35), lineWidth: isCustomSlot ? 1.4 : 0.8))
                    .frame(width: 36, height: 36)
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(color)
            }
            Text(label)
                .font(HaloFont.microSemibold)
                .foregroundStyle(builtin ? .secondary : .primary)
        }
    }

    private func currentCustomRow(for id: String) -> some View {
        let current = prefs.actions(forBundleID: id).first
        return VStack(alignment: .leading, spacing: 8) {
            Text("Your custom chip")
                .font(HaloFont.microSemibold)
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            if let action = current {
                HStack(spacing: 10) {
                    Image(systemName: action.effectiveSFSymbol)
                        .frame(width: 22, height: 22)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(action.label)
                            .font(HaloFont.sectionTitle)
                            .lineLimit(1)
                        Text(payloadPreview(action))
                            .font(HaloFont.monoCaption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Button("Edit") { editAction(for: id) }
                        .compatGlassButtonStyle()
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                        .fill(SettingsLayout.controlFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                        .strokeBorder(SettingsLayout.groupStroke, lineWidth: 0.75)
                )
            } else {
                Button {
                    editAction(for: id)
                } label: {
                    Label("Add custom action…", systemImage: "plus.circle.fill")
                        .font(HaloFont.bodyMedium)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .background(
                    RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                        .fill(SettingsLayout.controlFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                        .strokeBorder(SettingsLayout.groupStroke, lineWidth: 0.75)
                )
            }
        }
    }

    /// A deep link from an empty Arc slot selects an app before its first save.
    private var sortedBundleIDs: [String] {
        var ids = prefs.actionBoundBundleIDs
        if let selectedBundleID, !ids.contains(selectedBundleID) {
            ids.append(selectedBundleID)
        }
        // Resolve each app name once per sort instead of during every comparison.
        let names = ids.map { (id: $0, name: ProfileTransferUI.displayName(for: $0)) }
        return names.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map(\.id)
    }

    private func payloadPreview(_ action: HaloAction) -> String {
        switch action.kind {
        case .keyboardShortcut:
            if let parsed = KeyboardShortcut.parse(action.payload) {
                return parsed.displaySymbols
            }
            return action.payload
        case .runShortcut:
            return String(
                format: NSLocalizedString("Shortcut · %@", comment: "Run Shortcut action preview"),
                action.payload
            )
        case .appleScript:
            return action.payload.split(separator: "\n").first.map(String.init)
                ?? NSLocalizedString("(empty)", comment: "Empty AppleScript preview")
        }
    }
}

/// Identifies which custom-chip the editor is targeting. `existing: nil`
/// means "add new".
struct ActionEditorTarget: Identifiable {
    let id = UUID()
    let bundleID: String
    let existing: HaloAction?
}

/// Add / edit the single user-custom chip for an app.
struct ActionEditorSheet: View {
    let target: ActionEditorTarget
    let onFinish: (HaloAction?) -> Void

    @State private var label: String
    @State private var kind: HaloActionKind
    @State private var payload: String
    @State private var symbol: String

    init(target: ActionEditorTarget, onFinish: @escaping (HaloAction?) -> Void) {
        self.target = target
        self.onFinish = onFinish
        let existing = target.existing
        _label = State(initialValue: existing?.label ?? "")
        _kind = State(initialValue: existing?.kind ?? .keyboardShortcut)
        _payload = State(initialValue: existing?.payload ?? "")
        _symbol = State(initialValue: existing?.sfSymbol ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HaloSheetHeader(
                target.existing == nil
                    ? LocalizedStringKey("Add custom action")
                    : LocalizedStringKey("Edit custom action"),
                subtitle: ProfileTransferUI.displayName(for: target.bundleID)
            ) {
                if let icon = AppIconResolver.icon(for: target.bundleID) {
                    Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Label").font(HaloFont.sectionTitle)
                    TextField("Label", text: $label, prompt: Text("Name shown on the Action Arc"))
                        .labelsHidden()
                }

                VStack(alignment: .leading, spacing: 10) {
                    Picker("Kind", selection: $kind) {
                        Text("Keyboard shortcut").tag(HaloActionKind.keyboardShortcut)
                        Text("Run Shortcut").tag(HaloActionKind.runShortcut)
                        Text("AppleScript").tag(HaloActionKind.appleScript)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    payloadEditor
                }

                HStack(spacing: 10) {
                    Text("SF Symbol (optional)")
                        .font(HaloFont.body)
                    TextField("SF Symbol (optional)", text: $symbol, prompt: Text(verbatim: kind.defaultSFSymbol))
                        .labelsHidden()
                    Image(systemName: trimmedSymbol.isEmpty ? kind.defaultSFSymbol : trimmedSymbol)
                        .frame(width: 24)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .textFieldStyle(.roundedBorder)
            .padding(18)

            Divider()

            HaloSheetFooter {
                Button("Cancel") { onFinish(nil) }
                    .keyboardShortcut(.cancelAction)
                Button(target.existing == nil
                       ? LocalizedStringKey("Add")
                       : LocalizedStringKey("Save")) {
                    onFinish(buildAction())
                }
                .compatGlassProminentButtonStyle()
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Payload editor branches on kind: single TextField for the
    /// shortcut name + keyboard combo, multi-line TextEditor for
    /// AppleScript source.
    @ViewBuilder
    private var payloadEditor: some View {
        switch kind {
        case .keyboardShortcut:
            VStack(alignment: .leading, spacing: 4) {
                TextField("Keyboard shortcut", text: $payload, prompt: Text("e.g. cmd+n  or  ⌃⌥F"))
                    .labelsHidden()
                if let parsed = KeyboardShortcut.parse(payload), !payload.isEmpty {
                    Text("Sends \(parsed.displaySymbols) to the target app. Needs Accessibility permission.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !payload.isEmpty {
                    Text("Couldn't parse. Use `cmd+n` style; modifiers: cmd / opt / ctrl / shift.")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("Combo sent to the bound app on commit. Needs Accessibility permission.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .runShortcut:
            VStack(alignment: .leading, spacing: 4) {
                TextField("Run Shortcut", text: $payload, prompt: Text("Shortcut name (e.g. Daily Plan)"))
                    .labelsHidden()
                Text("Matches by exact name in the Shortcuts app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .appleScript:
            VStack(alignment: .leading, spacing: 4) {
                Text("AppleScript source")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $payload)
                    .font(.system(.body, design: .monospaced))
                    .frame(height: 120)
                    .accessibilityLabel(Text("AppleScript source"))
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                            .fill(Color.secondary.opacity(0.10))
                    )
                Text("Halo executes the script as-is. Each app it touches will prompt for Apple Events permission on first run.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var trimmedSymbol: String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isValid: Bool {
        !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (kind != .keyboardShortcut || KeyboardShortcut.parse(payload) != nil)
    }

    private func buildAction() -> HaloAction {
        HaloAction(
            id: target.existing?.id ?? UUID(),
            label: label.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            payload: payload.trimmingCharacters(in: .whitespacesAndNewlines),
            sfSymbol: trimmedSymbol.isEmpty ? nil : trimmedSymbol
        )
    }
}
