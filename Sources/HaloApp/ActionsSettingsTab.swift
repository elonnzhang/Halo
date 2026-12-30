import SwiftUI
import AppKit
import HaloCore
import HaloUI

/// Settings → Actions: bind up to `HaloAction.maxCustomChipsPerApp` custom
/// Action Arc chips per app.
///
/// The arc always shows 3 fixed builtins (quit / fullscreen / hide), then
/// the app's custom chips in stored order (or a `+ Add` chip when it has
/// none). Older profiles may store more than 3; the arc shows the first 3
/// and this tab lists them all so extras can still be edited or removed.
struct ActionsTab: View {
    @ObservedObject var prefs: AppPreferences
    @Binding var focusBundleID: String?
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var actionsChromeStyle: ActionsChromePolicy.Style {
        ActionsChromePolicy.style(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
    }

    @State private var selectedBundleID: String?
    @State private var draftBundleID: String?
    @State private var sheet: Destination?
    @State private var pendingEditorBundleID: String?
    @State private var appNameCache: [String: String] = [:]
    @State private var missingNameBundleIDs: Set<String> = []
    @State private var missingIconBundleIDs: Set<String> = []
    @State private var iconCacheVersion: UInt64 = 0
    @State private var revealTask: Task<Void, Never>?
    @State private var revealRequestID = UUID()
    @State private var revealingBundleID: String?
    @State private var isHostInteractive = true

    private var canDeliverInteractiveTasks: Bool {
        SettingsWindowVisibilityPolicy.shouldDeliverInteractiveTabTaskResult(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private struct MetadataKey: Equatable {
        let isWindowOpen: Bool
        let isWindowMiniaturized: Bool
        let isSystemSuspended: Bool
        let bundleIDs: [String]
    }

    private struct RevealResult: Sendable {
        let url: URL
        let displayName: String?
        let prefetchedIcon: Bool
    }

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
        let apps = sortedBundleIDs
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(
                .actions,
                subtitle: "Press Shift on the wheel to open the Action Arc for the highlighted app."
            ) {
                Button { openPicker() } label: {
                    Label("Add app…", systemImage: "plus")
                }
                .compatGlassProminentButtonStyle()
                .disabled(sheet != nil || pendingEditorBundleID != nil)
            }
            Group {
                if apps.isEmpty {
                    VStack(spacing: 16) {
                        SettingsEmptyState(
                            systemImage: "bolt.circle",
                            title: "Choose an app to set up its custom action."
                        )
                        chipExplainer
                        Button {
                            openPicker()
                        } label: {
                            Label("Add app…", systemImage: "plus")
                        }
                        .compatGlassButtonStyle()
                        .disabled(sheet != nil || pendingEditorBundleID != nil)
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
            isHostInteractive = canDeliverInteractiveTasks
            let refreshedApps = sortedBundleIDs
            if let id = focusBundleID {
                applyFocusBundleID(id)
            } else if let selectedBundleID, refreshedApps.contains(selectedBundleID) {
                return
            } else {
                selectedBundleID = refreshedApps.first
            }
        }
        .task(id: metadataKey) {
            await loadAppMetadata(for: metadataKey)
        }
        .compatOnChange(of: focusBundleID) { id in
            guard let id else { return }
            applyFocusBundleID(id)
        }
        .compatOnChange(of: apps) { newIDs in
            if let selectedBundleID, !newIDs.contains(selectedBundleID) {
                self.selectedBundleID = newIDs.first
            } else if selectedBundleID == nil {
                self.selectedBundleID = newIDs.first
            }
        }
        .compatOnChange(of: selectedBundleID) { newSelection in
            if let draftBundleID, newSelection != draftBundleID {
                self.draftBundleID = nil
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
                cancelRevealTask()
            }
        }
        .onDisappear {
            isHostInteractive = false
            teardownTransientState()
        }
        .sheet(item: $sheet, onDismiss: {
            guard let bundleID = pendingEditorBundleID else { return }
            pendingEditorBundleID = nil
            presentPendingEditor(for: bundleID)
        }) { destination in
            switch destination {
            case .picker:
                AppPickerSheet { picked in
                    let isMatchingSheetActive: Bool
                    if case .picker = sheet {
                        isMatchingSheetActive = true
                    } else {
                        isMatchingSheetActive = false
                    }
                    guard SettingsModalPresentationPolicy.canFinishSheet(
                        isMatchingSheetActive: isMatchingSheetActive,
                        hasFinished: false
                    ) else { return }
                    guard let picked else {
                        pendingEditorBundleID = nil
                        sheet = nil
                        return
                    }
                    editAction(for: picked)
                }
            case .editor(let target):
                ActionEditorSheet(
                    target: target,
                    existingActions: prefs.actions(forBundleID: target.bundleID),
                    appDisplayName: SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                        candidate: appNameCache[target.bundleID],
                        forBundleID: target.bundleID
                    ),
                    isWindowOpen: isWindowOpen,
                    isWindowMiniaturized: isWindowMiniaturized,
                    isSystemSuspended: isSystemSuspended
                ) { saved in
                    let isMatchingSheetActive: Bool
                    if case .editor(let activeTarget) = sheet, activeTarget.id == target.id {
                        isMatchingSheetActive = true
                    } else {
                        isMatchingSheetActive = false
                    }
                    guard SettingsModalPresentationPolicy.canFinishSheet(
                        isMatchingSheetActive: isMatchingSheetActive,
                        hasFinished: false
                    ) else { return }
                    sheet = nil
                    guard let saved else { return }
                    let didSave: Bool
                    if target.existing != nil {
                        didSave = prefs.updateAction(saved, forBundleID: target.bundleID)
                    } else {
                        didSave = prefs.appendAction(saved, forBundleID: target.bundleID)
                    }
                    if draftBundleID == target.bundleID {
                        draftBundleID = nil
                    }
                    if didSave || sortedBundleIDs.contains(target.bundleID) {
                        selectedBundleID = target.bundleID
                    }
                }
            }
        }
    }

    private func teardownTransientState() {
        pendingEditorBundleID = nil
        draftBundleID = nil
        sheet = nil
        missingNameBundleIDs = []
        missingIconBundleIDs = []
        cancelRevealTask()
    }

    private func cancelRevealTask() {
        revealRequestID = UUID()
        revealTask?.cancel()
        revealTask = nil
        revealingBundleID = nil
    }

    private func applyFocusBundleID(_ id: String) {
        let decision = ActionsFocusTransitionPolicy.resolve(
            hasActiveSheet: sheet != nil,
            hasPendingEditor: pendingEditorBundleID != nil,
            hasActiveRevealTask: revealTask != nil,
            revealingBundleID: revealingBundleID,
            targetBundleID: id
        )
        // Clear pending handoff before dismissing the sheet so `.sheet`'s
        // `onDismiss` never opens a stale app's editor over the focused target.
        if decision.shouldClearPendingEditor {
            pendingEditorBundleID = nil
        }
        if decision.shouldDismissSheet {
            sheet = nil
        }
        if decision.shouldCancelRevealTask {
            cancelRevealTask()
        }
        draftBundleID = prefs.actions(forBundleID: id).isEmpty ? id : nil
        selectedBundleID = id
        focusBundleID = nil
    }

    private func openPicker() {
        guard sheet == nil,
              pendingEditorBundleID == nil,
              ProfileTransferUI.canPresentSettingsModal
        else { return }
        sheet = .picker
    }

    /// Picker / empty-chip entry: add a new action while below the cap,
    /// otherwise just select the app so its list is shown. When invoked while
    /// `.picker` is presented, defer `.editor(...)` until `.picker` finishes
    /// dismissing so macOS 13–15 SwiftUI never races a non-nil sheet swap.
    private func editAction(for id: String) {
        let count = prefs.actions(forBundleID: id).count
        if count > 0 {
            selectedBundleID = id
        }
        guard count < HaloAction.maxCustomChipsPerApp else {
            pendingEditorBundleID = nil
            sheet = nil
            return
        }
        if case .picker = sheet {
            pendingEditorBundleID = id
            sheet = nil
        } else {
            addAction(for: id)
        }
    }

    /// Runs from `.sheet(item:onDismiss:)` after `.picker` finishes dismissing.
    /// Does not call `ProfileTransferUI.canPresentSettingsModal` because AppKit
    /// may still report the closing picker sheet in `window.attachedSheet` /
    /// `window.sheets` during `onDismiss`.
    private func presentPendingEditor(for bundleID: String) {
        let count = prefs.actions(forBundleID: bundleID).count
        if count > 0 {
            selectedBundleID = bundleID
        }
        guard ModalAlertPresentationPolicy.canPresentDeferredSheet(
                  isWindowOpen: isWindowOpen,
                  isHostVisible: SettingsToastCenter.shared.isHostVisible,
                  isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
                  isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended,
                  hasActiveModalWindow: NSApp?.modalWindow != nil
              ),
              sheet == nil,
              pendingEditorBundleID == nil,
              count < HaloAction.maxCustomChipsPerApp
        else { return }
        sheet = .editor(ActionEditorTarget(bundleID: bundleID, existing: nil))
    }

    private func addAction(for id: String) {
        guard sheet == nil,
              pendingEditorBundleID == nil,
              ProfileTransferUI.canPresentSettingsModal
        else { return }
        sheet = .editor(ActionEditorTarget(bundleID: id, existing: nil))
    }

    private func editAction(at index: Int, for id: String) {
        guard sheet == nil,
              pendingEditorBundleID == nil,
              ProfileTransferUI.canPresentSettingsModal
        else { return }
        let current = prefs.actions(forBundleID: id)
        guard current.indices.contains(index) else { return }
        sheet = .editor(ActionEditorTarget(bundleID: id, existing: current[index]))
    }

    private func duplicateAction(at index: Int, for id: String) {
        prefs.duplicateAction(
            at: index,
            forBundleID: id,
            copyLabel: {
                String(
                    format: NSLocalizedString("%@ Copy", comment: "Duplicated custom action label"),
                    $0
                )
            }
        )
    }

    private func removeAction(at index: Int, for id: String) {
        let previous = prefs.actions(forBundleID: id)
        guard previous.indices.contains(index) else { return }
        let removedAction = previous[index]
        prefs.removeAction(at: index, forBundleID: id)
        if previous.count == 1 {
            if draftBundleID == id {
                draftBundleID = nil
            }
            if revealingBundleID == id {
                cancelRevealTask()
            }
            if selectedBundleID == id {
                selectedBundleID = sortedBundleIDs.first { $0 != id }
            }
        }
        let message = String(
            format: NSLocalizedString(
                "Removed custom action %@",
                comment: "Toast message shown after removing one custom action; %@ is its label"
            ),
            removedAction.label
        )
        let capacity = max(HaloAction.maxCustomChipsPerApp, previous.count)
        SettingsToastCenter.shared.show(
            message,
            systemImage: "trash",
            tone: .neutral,
            duration: 5.0,
            actionTitle: NSLocalizedString("Undo", comment: "Undo action button title")
        ) {
            guard prefs.restoreAction(removedAction, at: index, forBundleID: id, capacity: capacity) else {
                return
            }
            selectedBundleID = id
            SettingsFocusCoordinator.shared.requestFocus(.actions, bundleID: id)
        }
    }

    private func removeAllActions(for id: String) {
        let removed = prefs.actions(forBundleID: id)
        guard !removed.isEmpty else { return }
        let appName = cachedDisplayName(for: id)
        if draftBundleID == id {
            draftBundleID = nil
        }
        if revealingBundleID == id {
            cancelRevealTask()
        }
        prefs.setActions([], forBundleID: id)
        if selectedBundleID == id {
            selectedBundleID = sortedBundleIDs.first { $0 != id }
        }
        let message = String(
            format: NSLocalizedString(
                "Removed custom actions for %@",
                comment: "Toast message shown after removing all of an app's custom actions"
            ),
            appName
        )
        let capacity = max(HaloAction.maxCustomChipsPerApp, removed.count)
        SettingsToastCenter.shared.show(
            message,
            systemImage: "trash",
            tone: .neutral,
            duration: 5.0,
            actionTitle: NSLocalizedString("Undo", comment: "Undo action button title")
        ) {
            guard prefs.restoreActions(removed, forBundleID: id, capacity: capacity) else {
                return
            }
            selectedBundleID = id
            SettingsFocusCoordinator.shared.requestFocus(.actions, bundleID: id)
        }
    }

    private func revealInFinder(bundleID id: String) {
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
            let worker = Task.detached(priority: .userInitiated) { () -> RevealResult? in
                guard !Task.isCancelled else { return nil }
                guard let url = AppIconResolver.liveApplicationURL(for: id) else {
                    return nil
                }
                guard !Task.isCancelled else { return nil }
                AppIconResolver.invalidateMissing(for: id)
                let displayName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                    candidate: AppIconResolver.localizedAppName(for: url),
                    forBundleID: id
                )
                var prefetchedIcon = false
                if AppIconResolver.cachedIcon(for: id) == nil {
                    AppIconResolver.prefetchIcon(bundleID: id, url: url)
                    prefetchedIcon = true
                }
                return RevealResult(url: url, displayName: displayName, prefetchedIcon: prefetchedIcon)
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled,
                  isHostInteractive,
                  SettingsToastCenter.shared.isHostVisible,
                  revealRequestID == requestID,
                  allRelevantBundleIDs.contains(id)
            else { return }

            if let result {
                if let validName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                    candidate: result.displayName,
                    forBundleID: id
                ) {
                    if appNameCache[id] != validName {
                        appNameCache[id] = validName
                    }
                    missingNameBundleIDs.remove(id)
                }
                let clearedMissing = missingIconBundleIDs.remove(id) != nil
                if result.prefetchedIcon || clearedMissing {
                    iconCacheVersion &+= 1
                }
                NSWorkspace.shared.activateFileViewerSelecting([result.url])
            } else {
                SettingsToastCenter.shared.show(
                    NSLocalizedString(
                        "This app is no longer installed on this Mac.",
                        comment: "Toast when revealing an uninstalled app in Finder"
                    ),
                    systemImage: "info.circle",
                    tone: .neutral,
                    duration: 3.5
                )
            }
        }
    }

    private func appList(_ apps: [String]) -> some View {
        let _ = iconCacheVersion
        return List(apps, id: \.self, selection: $selectedBundleID) { id in
            let _ = iconCacheVersion
            let actionCount = prefs.actions(forBundleID: id).count
            HStack(spacing: 8) {
                if let icon = AppIconResolver.cachedIcon(for: id) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "app.dashed")
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                }
                Text(cachedDisplayName(for: id)).lineLimit(1)
                Spacer(minLength: 4)
                Text(verbatim: "\(actionCount)")
                    .font(HaloFont.monoCaption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .help(id)
            .contextMenu {
                if actionCount < HaloAction.maxCustomChipsPerApp {
                    Button {
                        addAction(for: id)
                    } label: {
                        Label("Add custom action…", systemImage: "plus")
                    }
                }
                Button {
                    revealInFinder(bundleID: id)
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(id, forType: .string)
                } label: {
                    Label("Copy Bundle ID", systemImage: "doc.on.doc")
                }
                if actionCount > 0 {
                    Divider()
                    Button(role: .destructive) {
                        removeAllActions(for: id)
                    } label: {
                        Label("Remove all custom actions for this app", systemImage: "trash")
                    }
                }
            }
            .tag(id)
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .onDeleteCommand(perform: selectedBundleID.flatMap { id in
            prefs.actions(forBundleID: id).isEmpty ? nil : { removeAllActions(for: id) }
        })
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
                        customActionsSection(for: id)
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
        let _ = iconCacheVersion
        return HStack(spacing: 10) {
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
            VStack(alignment: .leading, spacing: 1) {
                Text(cachedDisplayName(for: id))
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
                    removeAllActions(for: id)
                } label: {
                    Label("Remove all custom actions for this app", systemImage: "trash")
                        .labelStyle(.iconOnly)
                }
                .help("Remove all custom actions for this app")
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// Show the arc layout so the user knows where the custom chips sit.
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
            Text("Three system chips are fixed across every app. Add up to 3 of your own after them; press 1–6 on an open arc to pick a chip.")
                .multilineTextAlignment(.center)
                .font(HaloFont.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
        .background(rowBackground)
        .overlay(rowStroke)
    }

    private func chipPreview(
        symbol: String,
        color: Color,
        label: LocalizedStringKey,
        builtin: Bool,
        isCustomSlot: Bool = false
    ) -> some View {
        let chrome = actionsChromeStyle
        let isStandardChrome = colorSchemeContrast != .increased && !reduceTransparency
        let ringWidth: CGFloat = isStandardChrome
            ? (isCustomSlot ? 1.4 : 0.8)
            : (isCustomSlot ? max(1.4, chrome.chipPreviewRingWidth) : chrome.chipPreviewRingWidth)
        return VStack(spacing: 5) {
            ZStack {
                Circle()
                    .fill(Color(red: 0.14, green: 0.16, blue: 0.19))
                    .overlay(
                        Circle().strokeBorder(
                            isCustomSlot ? color : color.opacity(chrome.chipPreviewRingOpacity),
                            lineWidth: ringWidth
                        )
                    )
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

    private func customActionsSection(for id: String) -> some View {
        let actions = prefs.actions(forBundleID: id)
        let atLimit = actions.count >= HaloAction.maxCustomChipsPerApp
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Your custom chips")
                    .font(HaloFont.microSemibold)
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                Text(verbatim: "\(min(actions.count, HaloAction.maxCustomChipsPerApp))/\(HaloAction.maxCustomChipsPerApp)")
                    .font(HaloFont.monoCaption)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                customActionRow(action, index: index, count: actions.count, bundleID: id)
            }
            Button {
                addAction(for: id)
            } label: {
                Label("Add custom action…", systemImage: "plus.circle.fill")
                    .font(HaloFont.bodyMedium)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .disabled(atLimit || sheet != nil || pendingEditorBundleID != nil)
            .background(rowBackground)
            .overlay(rowStroke)
            if atLimit {
                Text("Up to 3 custom chips per app. Remove one to add another.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Up / down chevrons that reorder chips; the first three rows map to
    /// Action Arc keys 4 / 5 / 6, so the badge updates as rows move.
    private func reorderButtons(index: Int, count: Int, bundleID id: String) -> some View {
        HStack(spacing: 2) {
            Button {
                prefs.moveAction(from: index, to: index - 1, forBundleID: id)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 20)
            }
            .disabled(index == 0)
            .help("Move up")
            .accessibilityLabel(Text("Move up"))
            Button {
                prefs.moveAction(from: index, to: index + 1, forBundleID: id)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 20)
            }
            .disabled(index >= count - 1)
            .help("Move down")
            .accessibilityLabel(Text("Move down"))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
    }

    private func customActionRow(_ action: HaloAction, index: Int, count: Int, bundleID id: String) -> some View {
        let shownOnArc = index < HaloAction.maxCustomChipsPerApp
        let atLimit = count >= HaloAction.maxCustomChipsPerApp
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Text(verbatim: shownOnArc ? "\(index + 4)" : "–")
                    .font(HaloFont.monoCaption)
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                    .help(shownOnArc ? "Number key on the open Action Arc" : "Not shown on the Action Arc")
                Image(systemName: ActionArcView.resolvedCustomSymbolName(for: action))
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
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { editAction(at: index, for: id) }
            reorderButtons(index: index, count: count, bundleID: id)
            Button("Edit") { editAction(at: index, for: id) }
                .compatGlassButtonStyle()
                .disabled(sheet != nil || pendingEditorBundleID != nil)
            Button {
                duplicateAction(at: index, for: id)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .disabled(atLimit)
            .help("Duplicate")
            .accessibilityLabel(Text("Duplicate"))
            Button(role: .destructive) {
                removeAction(at: index, for: id)
            } label: {
                Label("Delete", systemImage: "trash")
                    .labelStyle(.iconOnly)
            }
            .help("Delete")
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background(rowBackground)
        .overlay(rowStroke)
        .contextMenu {
            Button("Edit") { editAction(at: index, for: id) }
            Button("Duplicate") { duplicateAction(at: index, for: id) }
                .disabled(atLimit)
            Divider()
            Button("Move up") {
                prefs.moveAction(from: index, to: index - 1, forBundleID: id)
            }
            .disabled(index == 0)
            Button("Move down") {
                prefs.moveAction(from: index, to: index + 1, forBundleID: id)
            }
            .disabled(index >= count - 1)
            Divider()
            Button("Delete", role: .destructive) {
                removeAction(at: index, for: id)
            }
        }
    }

    @ViewBuilder
    private var rowBackground: some View {
        let chrome = actionsChromeStyle
        if chrome.cardUsesOpaqueSurface {
            RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                .fill(Color(.sRGB, white: chrome.opaqueBaseWhite, opacity: 1.0))
        } else {
            RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                .fill(SettingsLayout.controlFill)
        }
    }

    private var rowStroke: some View {
        let chrome = actionsChromeStyle
        let strokeColor: Color = chrome.cardUsesOpaqueSurface
            ? (colorScheme == .dark ? Color.white : Color.black).opacity(chrome.cardBorderOpacity)
            : SettingsLayout.groupStroke
        return RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
            .strokeBorder(strokeColor, lineWidth: chrome.cardBorderWidth)
    }

    private var allRelevantBundleIDs: [String] {
        var ids = prefs.actionBoundBundleIDs
        if let draftBundleID {
            ids.append(draftBundleID)
        }
        return SettingsAppMetadataPolicy.normalizedMetadataBundleIDs(ids)
    }

    private var metadataKey: MetadataKey {
        MetadataKey(
            isWindowOpen: isWindowOpen,
            isWindowMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            bundleIDs: allRelevantBundleIDs
        )
    }

    private func loadAppMetadata(for key: MetadataKey) async {
        guard SettingsWindowVisibilityPolicy.shouldRunWarmup(
            isWindowOpen: key.isWindowOpen,
            isMiniaturized: key.isWindowMiniaturized,
            isSystemSuspended: key.isSystemSuspended
        ) else { return }
        let uniqueIDs = SettingsAppMetadataPolicy.normalizedMetadataBundleIDs(key.bundleIDs)
        let activeSet = Set(uniqueIDs)
        guard !uniqueIDs.isEmpty else {
            if !appNameCache.isEmpty {
                appNameCache = [:]
            }
            if !missingNameBundleIDs.isEmpty {
                missingNameBundleIDs = []
            }
            if !missingIconBundleIDs.isEmpty {
                missingIconBundleIDs = []
            }
            return
        }

        let pendingNameIDs = Set(
            SettingsAppMetadataPolicy.pendingNameProbeBundleIDs(
                activeIDs: uniqueIDs,
                cachedNames: appNameCache,
                probedMissingIDs: missingNameBundleIDs
            )
        )
        let existingMissingIcons = missingIconBundleIDs
        let pending = uniqueIDs.compactMap { id -> (id: String, needsName: Bool, needsIcon: Bool)? in
            let needsName = pendingNameIDs.contains(id)
            let needsIcon = AppIconResolver.cachedIcon(for: id) == nil && !existingMissingIcons.contains(id)
            guard needsName || needsIcon else { return nil }
            return (id, needsName, needsIcon)
        }

        guard !pending.isEmpty else {
            var prunedNames = appNameCache
            var prunedMissingNames = missingNameBundleIDs
            SettingsAppMetadataPolicy.applyResolvedNames(
                [:],
                probedIDs: [],
                activeSet: activeSet,
                into: &prunedNames,
                probedMissingIDs: &prunedMissingNames
            )
            if prunedNames != appNameCache {
                appNameCache = prunedNames
            }
            if prunedMissingNames != missingNameBundleIDs {
                missingNameBundleIDs = prunedMissingNames
            }
            let prunedMissingIcons = missingIconBundleIDs.intersection(activeSet)
            if prunedMissingIcons != missingIconBundleIDs {
                missingIconBundleIDs = prunedMissingIcons
            }
            return
        }

        let worker = Task.detached(priority: .userInitiated) { () -> (names: [String: String], probedNameIDs: Set<String>, missingIDs: Set<String>, foundIDs: Set<String>, prefetchedIcon: Bool) in
            var resolvedNames: [String: String] = [:]
            var probedNameIDs: Set<String> = []
            var missingIDs: Set<String> = []
            var foundIDs: Set<String> = []
            var prefetchedIcon = false
            for item in pending {
                if Task.isCancelled { return ([:], [], [], [], false) }
                if let url = AppIconResolver.applicationURL(for: item.id) {
                    foundIDs.insert(item.id)
                    if item.needsName {
                        let localized = AppIconResolver.localizedAppName(for: url)
                        if let validName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                            candidate: localized,
                            forBundleID: item.id
                        ) {
                            resolvedNames[item.id] = validName
                        }
                        probedNameIDs.insert(item.id)
                    }
                    if item.needsIcon {
                        AppIconResolver.prefetchIcon(bundleID: item.id, url: url)
                        prefetchedIcon = true
                    }
                } else {
                    missingIDs.insert(item.id)
                    if item.needsName {
                        probedNameIDs.insert(item.id)
                    }
                }
            }
            return (resolvedNames, probedNameIDs, missingIDs, foundIDs, prefetchedIcon)
        }
        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled,
              key == metadataKey,
              SettingsWindowVisibilityPolicy.shouldRunWarmup(
                  isWindowOpen: isWindowOpen,
                  isMiniaturized: isWindowMiniaturized,
                  isSystemSuspended: isSystemSuspended
              ) else { return }

        var updatedNames = appNameCache
        var updatedMissingNames = missingNameBundleIDs
        SettingsAppMetadataPolicy.applyResolvedNames(
            result.names,
            probedIDs: result.probedNameIDs,
            activeSet: activeSet,
            into: &updatedNames,
            probedMissingIDs: &updatedMissingNames
        )
        if updatedNames != appNameCache {
            appNameCache = updatedNames
        }
        if updatedMissingNames != missingNameBundleIDs {
            missingNameBundleIDs = updatedMissingNames
        }
        var updatedMissingIcons = missingIconBundleIDs.intersection(activeSet)
        updatedMissingIcons.subtract(result.foundIDs)
        updatedMissingIcons.formUnion(result.missingIDs)
        if updatedMissingIcons != missingIconBundleIDs {
            missingIconBundleIDs = updatedMissingIcons
        }
        if result.prefetchedIcon {
            iconCacheVersion &+= 1
        }
    }

    private func cachedDisplayName(for bundleID: String) -> String {
        SettingsAppMetadataPolicy.normalizedEditorDisplayName(
            candidate: appNameCache[bundleID],
            forBundleID: bundleID
        ) ?? bundleID
    }

    /// A deep link from an empty Arc slot selects an app before its first save.
    private var sortedBundleIDs: [String] {
        SettingsAppMetadataPolicy.sortedActionBundleIDs(
            allRelevantBundleIDs,
            cachedNames: appNameCache
        )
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
        case .openFolder, .openURL:
            return action.payload
        }
    }
}

/// Identifies which custom chip the editor is targeting. `existing: nil`
/// means "append new".
struct ActionEditorTarget: Identifiable {
    let id = UUID()
    let bundleID: String
    let existing: HaloAction?
}

/// One-click starting points offered in the editor.
private struct ActionTemplate: Identifiable {
    let id: String
    let label: String
    let kind: HaloActionKind
    let payload: String
    let sfSymbol: String?

    init(
        id: String,
        label: String,
        kind: HaloActionKind,
        payload: String,
        sfSymbol: String? = nil
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        self.payload = payload
        self.sfSymbol = sfSymbol
    }

    var displaySFSymbol: String {
        sfSymbol ?? kind.defaultSFSymbol
    }

    static let all: [ActionTemplate] = [
        ActionTemplate(
            id: "downloads",
            label: NSLocalizedString("Downloads", comment: "Action template: Downloads folder"),
            kind: .openFolder,
            payload: "~/Downloads"
        ),
        ActionTemplate(
            id: "documents",
            label: NSLocalizedString("Documents", comment: "Action template: Documents folder"),
            kind: .openFolder,
            payload: "~/Documents",
            sfSymbol: "doc.text.fill"
        ),
        ActionTemplate(
            id: "desktop",
            label: NSLocalizedString("Desktop", comment: "Action template: Desktop folder"),
            kind: .openFolder,
            payload: "~/Desktop"
        ),
        ActionTemplate(
            id: "new-window",
            label: NSLocalizedString("New Window", comment: "Action template: send Command-N"),
            kind: .keyboardShortcut,
            payload: "cmd+n"
        ),
    ]
}

/// Add / edit one custom chip for an app.
struct ActionEditorSheet: View {
    private struct MetadataWarmupKey: Equatable {
        let bundleID: String
        let canRun: Bool
    }

    let target: ActionEditorTarget
    let existingActions: [HaloAction]
    let initialAppDisplayName: String?
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    let onFinish: (HaloAction?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var actionsChromeStyle: ActionsChromePolicy.Style {
        ActionsChromePolicy.style(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
    }
    @State private var resolvedAppDisplayName: String?
    @State private var hydratedBundleID: String?
    @State private var canRunMetadataWarmup = true
    @State private var isHostCanRunTest = true
    @State private var iconCacheVersion: UInt64 = 0
    @State private var label: String
    @State private var kind: HaloActionKind
    @State private var payload: String
    @State private var symbol: String
    @State private var isCustomSymbolInvalid = false
    @State private var isSheetVisible = false
    @State private var testFeedback: TestFeedback?
    @State private var testFeedbackGeneration: UInt64 = 0
    @State private var testFeedbackResetTask: Task<Void, Never>?
    @State private var testRunTask: Task<Void, Never>?
    @State private var testRunID = UUID()
    @State private var isTesting = false
    @State private var isChoosingFolder = false
    @State private var didFinish = false
    private enum FocusField: Hashable {
        case label
        case payload
        case symbol
        case script
    }

    @FocusState private var focusedField: FocusField?

    private struct QuickPickSymbol: Identifiable {
        let name: String
        let labelKey: LocalizedStringKey
        var id: String { name }
    }

    private static let quickPickSymbols: [QuickPickSymbol] = [
        QuickPickSymbol(name: "bolt.fill", labelKey: "Lightning bolt"),
        QuickPickSymbol(name: "terminal.fill", labelKey: "Terminal"),
        QuickPickSymbol(name: "folder.fill", labelKey: "Folder"),
        QuickPickSymbol(name: "link", labelKey: "Link"),
        QuickPickSymbol(name: "sparkles", labelKey: "Sparkles"),
        QuickPickSymbol(name: "command", labelKey: "Command"),
        QuickPickSymbol(name: "doc.text.fill", labelKey: "Document"),
        QuickPickSymbol(name: "magnifyingglass", labelKey: "Search"),
    ]

    private enum TestFeedback: Equatable {
        case succeeded
        case failed
        case needsAccessibility

        var title: LocalizedStringKey {
            switch self {
            case .succeeded: "Succeeded"
            case .failed: "Failed"
            case .needsAccessibility: "Needs Accessibility permission"
            }
        }

        var symbol: String {
            switch self {
            case .succeeded: "checkmark.circle.fill"
            case .failed: "exclamationmark.triangle.fill"
            case .needsAccessibility: "lock.fill"
            }
        }

        /// WCAG-AA calibrated adaptive foreground ink across Light, Dark, and
        /// Increased Contrast appearances (matching `PracticePalette` and
        /// `SettingsLayout.warningInk`).
        func tint(colorScheme: ColorScheme, contrast: ColorSchemeContrast) -> Color {
            let isDark = colorScheme == .dark
            let isHighContrast = contrast == .increased
            return switch self {
            case .succeeded:
                switch (isDark, isHighContrast) {
                case (false, false): Color(red: 0.05, green: 0.45, blue: 0.20)
                case (false, true):  Color(red: 0.03, green: 0.36, blue: 0.15)
                case (true, false):  Color(red: 0.22, green: 0.82, blue: 0.46)
                case (true, true):   Color(red: 0.34, green: 0.90, blue: 0.55)
                }
            case .failed:
                switch (isDark, isHighContrast) {
                case (false, false): Color(red: 0.73, green: 0.13, blue: 0.13)
                case (false, true):  Color(red: 0.60, green: 0.07, blue: 0.07)
                case (true, false):  Color(red: 1.00, green: 0.50, blue: 0.45)
                case (true, true):   Color(red: 1.00, green: 0.62, blue: 0.58)
                }
            case .needsAccessibility:
                if !isDark && isHighContrast {
                    Color(red: 0.45, green: 0.25, blue: 0.00)
                } else {
                    SettingsLayout.warningInk
                }
            }
        }
    }

    init(
        target: ActionEditorTarget,
        existingActions: [HaloAction] = [],
        appDisplayName: String? = nil,
        isWindowOpen: Bool = true,
        isWindowMiniaturized: Bool = false,
        isSystemSuspended: Bool = false,
        onFinish: @escaping (HaloAction?) -> Void
    ) {
        self.target = target
        self.existingActions = existingActions
        self.initialAppDisplayName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
            candidate: appDisplayName,
            forBundleID: target.bundleID
        )
        self.isWindowOpen = isWindowOpen
        self.isWindowMiniaturized = isWindowMiniaturized
        self.isSystemSuspended = isSystemSuspended
        self.onFinish = onFinish
        let existing = target.existing
        _label = State(initialValue: existing?.label ?? "")
        _kind = State(initialValue: existing?.kind ?? .openFolder)
        _payload = State(initialValue: existing?.payload ?? "")
        _symbol = State(initialValue: existing?.sfSymbol ?? "")
    }

    private var effectiveCanRunMetadataWarmup: Bool {
        SettingsWindowVisibilityPolicy.shouldRunActionEditorMetadataWarmup(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            hasHydratedCurrentTarget: hydratedBundleID == target.bundleID
        )
    }

    private var metadataWarmupKey: MetadataWarmupKey {
        MetadataWarmupKey(bundleID: target.bundleID, canRun: effectiveCanRunMetadataWarmup)
    }

    private var canRunLiveTest: Bool {
        SettingsWindowVisibilityPolicy.canRunActionEditorTest(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private var isLiveTestHostAvailable: Bool {
        isHostCanRunTest
            && SettingsWindowVisibilityPolicy.canRunActionEditorTest(
                isWindowOpen: SettingsToastCenter.shared.isHostVisible,
                isMiniaturized: SettingsToastCenter.shared.isHostMiniaturized,
                isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended
            )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HaloSheetHeader(
                target.existing == nil
                    ? LocalizedStringKey("Add custom action")
                    : LocalizedStringKey("Edit custom action"),
                subtitle: resolvedAppDisplayName ?? initialAppDisplayName ?? target.bundleID
            ) {
                let _ = iconCacheVersion
                if let icon = AppIconResolver.cachedIcon(for: target.bundleID) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 32, height: 32)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "app.dashed")
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .accessibilityHidden(true)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                templatesRow

                VStack(alignment: .leading, spacing: 6) {
                    Text("Label").font(HaloFont.sectionTitle)
                    TextField("Label", text: $label, prompt: Text("Name shown on the Action Arc"))
                        .labelsHidden()
                        .focused($focusedField, equals: .label)
                        .disabled(!canEditDraftControls)
                        .onSubmit(submitIfValid)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Picker("Kind", selection: $kind) {
                        Text("Open Folder").tag(HaloActionKind.openFolder)
                        Text("Open URL").tag(HaloActionKind.openURL)
                        Text("Keyboard shortcut").tag(HaloActionKind.keyboardShortcut)
                        Text("Run Shortcut").tag(HaloActionKind.runShortcut)
                        Text("AppleScript").tag(HaloActionKind.appleScript)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .disabled(!canEditDraftControls)
                    payloadEditor
                }

                sfSymbolSection
            }
            .textFieldStyle(.roundedBorder)
            .padding(18)

            Divider()

            HaloSheetFooter {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            runTest()
                        } label: {
                            Label("Test", systemImage: "play.fill")
                        }
                        .compatGlassButtonStyle()
                        .disabled(
                            !canTest
                                || !canRunLiveTest
                                || !ModalAlertPresentationPolicy.canRunSheetAction(
                                    hasFinished: didFinish,
                                    isBusy: isTesting,
                                    isPresentingModalPanel: isChoosingFolder
                                )
                        )

                        if !isTesting, testFeedback == .needsAccessibility {
                            Button("Grant…") {
                                requestAccessibilityFromEditor()
                            }
                            .compatGlassButtonStyle()
                            .controlSize(.small)
                            .fixedSize()
                            .disabled(!canGrantAccessibility)
                        }
                    }
                    .compatGlassEffectContainer(spacing: 8)

                    if isTesting {
                        ProgressView()
                            .controlSize(.small)
                    } else if let testFeedback {
                        testStatusPill(testFeedback)
                    }
                }
            } trailing: {
                HStack(spacing: 8) {
                    Button("Cancel") { cancelEditor() }
                        .compatGlassButtonStyle()
                        .keyboardShortcut((canCancel && focusedField == nil) ? .cancelAction : nil)
                        .disabled(!canCancel)
                    Button(target.existing == nil
                           ? LocalizedStringKey("Add")
                           : LocalizedStringKey("Save")) {
                        submitIfValid()
                    }
                    .compatGlassProminentButtonStyle()
                    .keyboardShortcut(
                        canSubmit
                            ? (focusedField == .script
                                ? SwiftUI.KeyboardShortcut(.return, modifiers: .command)
                                : (focusedField == nil ? .defaultAction : nil))
                            : nil
                    )
                    .disabled(!canSubmit)
                }
                .compatGlassEffectContainer(spacing: 8)
            }
        }
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .interactiveDismissDisabled(isChoosingFolder || isTesting)
        .onAppear {
            isSheetVisible = true
            canRunMetadataWarmup = effectiveCanRunMetadataWarmup
            isHostCanRunTest = canRunLiveTest
            if resolvedAppDisplayName == nil,
               let validInitialName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                   candidate: initialAppDisplayName,
                   forBundleID: target.bundleID
               ) {
                resolvedAppDisplayName = validInitialName
            }
            updateSymbolValidity()
            DispatchQueue.main.async {
                guard ModalAlertPresentationPolicy.shouldApplyDeferredInitialFocus(
                    isSheetVisible: isSheetVisible,
                    hasFinished: didFinish,
                    isPresentingModalPanel: isChoosingFolder,
                    hasCurrentFocus: focusedField != nil
                ) else { return }
                focusedField = .label
            }
        }
        .onExitCommand {
            guard canCancel else { return }
            if focusedField != nil {
                focusedField = nil
            } else {
                cancelEditor()
            }
        }
        .compatOnChange(of: effectiveCanRunMetadataWarmup) { canRun in
            canRunMetadataWarmup = canRun
        }
        .compatOnChange(of: canRunLiveTest) { canRun in
            isHostCanRunTest = canRun
            if !canRun {
                clearTestFeedback()
            }
        }
        .task(id: metadataWarmupKey) {
            await loadTargetAppMetadata(for: metadataWarmupKey)
        }
        .compatOnChange(of: symbol) { _ in updateSymbolValidity() }
        .compatOnChange(of: payload) { _ in clearTestFeedback() }
        .compatOnChange(of: kind) { newKind in
            if (focusedField == .script && newKind != .appleScript)
                || (focusedField == .payload && newKind == .appleScript) {
                focusedField = nil
            }
            clearTestFeedback()
        }
        .onDisappear {
            isSheetVisible = false
            canRunMetadataWarmup = false
            isHostCanRunTest = false
            isChoosingFolder = false
            clearTestFeedback()
        }
    }

    private func loadTargetAppMetadata(for key: MetadataWarmupKey) async {
        guard key.canRun else {
            canRunMetadataWarmup = false
            return
        }
        guard !Task.isCancelled,
              !didFinish,
              SettingsWindowVisibilityPolicy.shouldRunActionEditorMetadataWarmup(
                  isWindowOpen: SettingsToastCenter.shared.isHostVisible,
                  isMiniaturized: SettingsToastCenter.shared.isHostMiniaturized,
                  isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended,
                  hasHydratedCurrentTarget: hydratedBundleID == key.bundleID
              )
        else { return }
        canRunMetadataWarmup = true

        let bundleID = key.bundleID
        let normalizedExistingName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
            candidate: resolvedAppDisplayName ?? initialAppDisplayName,
            forBundleID: bundleID
        )
        let needsName = normalizedExistingName == nil
        let needsIcon = AppIconResolver.cachedIcon(for: bundleID) == nil
        guard needsName || needsIcon else {
            hydratedBundleID = bundleID
            return
        }

        let worker = Task.detached(priority: .userInitiated) { () -> (displayName: String?, prefetchedIcon: Bool) in
            if Task.isCancelled { return (nil, false) }
            guard let url = AppIconResolver.applicationURL(for: bundleID) else {
                return (nil, false)
            }
            if Task.isCancelled { return (nil, false) }
            let displayName = needsName
                ? SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                    candidate: AppIconResolver.localizedAppName(for: url),
                    forBundleID: bundleID
                )
                : nil
            var prefetchedIcon = false
            if needsIcon, !Task.isCancelled {
                AppIconResolver.prefetchIcon(bundleID: bundleID, url: url)
                prefetchedIcon = true
            }
            return (displayName, prefetchedIcon)
        }
        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled,
              !didFinish,
              canRunMetadataWarmup,
              SettingsWindowVisibilityPolicy.shouldRunActionEditorMetadataWarmup(
                  isWindowOpen: SettingsToastCenter.shared.isHostVisible,
                  isMiniaturized: SettingsToastCenter.shared.isHostMiniaturized,
                  isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended,
                  hasHydratedCurrentTarget: hydratedBundleID == bundleID
              )
        else { return }
        if let displayName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
            candidate: result.displayName,
            forBundleID: bundleID
        ), resolvedAppDisplayName == nil {
            resolvedAppDisplayName = displayName
        }
        if result.prefetchedIcon {
            iconCacheVersion &+= 1
        }
        hydratedBundleID = bundleID
    }

    private func testStatusPill(_ feedback: TestFeedback) -> some View {
        let chrome = actionsChromeStyle
        let tint = feedback.tint(colorScheme: colorScheme, contrast: colorSchemeContrast)
        let borderWidth: CGFloat = chrome.testStatusPillBorderWidth > 0
            ? chrome.testStatusPillBorderWidth
            : 0.75
        let borderOpacity: Double = chrome.testStatusPillBorderWidth > 0
            ? chrome.testStatusPillBorderOpacity
            : 0.28
        return HStack(spacing: 4) {
            Image(systemName: feedback.symbol)
                .font(.system(size: 11, weight: .semibold))
                .accessibilityHidden(true)
            Text(feedback.title)
                .font(HaloFont.captionMedium)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background {
            if chrome.testStatusPillUsesOpaqueBase {
                ZStack {
                    Capsule(style: .continuous)
                        .fill(Color(.sRGB, white: chrome.opaqueBaseWhite, opacity: 1.0))
                    Capsule(style: .continuous)
                        .fill(tint.opacity(chrome.testStatusPillOverlayOpacity))
                }
            } else {
                Capsule(style: .continuous)
                    .fill(tint.opacity(chrome.testStatusPillOverlayOpacity))
            }
        }
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    tint.opacity(borderOpacity),
                    lineWidth: borderWidth
                )
        )
        .accessibilityElement(children: .combine)
        .help(feedback.title)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
    }

    private func runTest() {
        guard canRunLiveTest,
              isLiveTestHostAvailable,
              ModalAlertPresentationPolicy.canRunSheetAction(
                  hasFinished: didFinish,
                  isBusy: isTesting,
                  isPresentingModalPanel: isChoosingFolder
              )
        else { return }
        let draft = buildAction()
        guard ActionExecutor.validate(draft).isValid else {
            showTestFeedback(.failed)
            return
        }
        if draft.kind.requiresAX && !AXPermissionGate.isTrusted {
            showTestFeedback(.needsAccessibility)
            return
        }
        if draft.kind == .appleScript {
            // `NSWorkspaceActionRuntime.runAppleScript` returns optimistically
            // before compilation/execution completes. Serialize compilation &
            // execution through `NSWorkspaceActionRuntime.executeAppleScriptAsync`
            // so OSA access stays strictly serialized off-main and Test reports
            // genuine syntax/runtime failures honestly.
            testFeedbackGeneration &+= 1
            testFeedbackResetTask?.cancel()
            testFeedbackResetTask = nil
            testFeedback = nil
            let runID = UUID()
            testRunID = runID
            isTesting = true
            let source = draft.payload
            testRunTask = Task { @MainActor in
                defer {
                    if testRunID == runID {
                        isTesting = false
                        testRunTask = nil
                    }
                }
                let succeeded = await NSWorkspaceActionRuntime.executeAppleScriptAsync(source)
                guard !Task.isCancelled,
                      testRunID == runID,
                      !didFinish,
                      isLiveTestHostAvailable
                else { return }
                showTestFeedback(succeeded ? .succeeded : .failed)
            }
            return
        }
        let outcome = ActionExecutor.live().execute(draft, forBundleID: target.bundleID)
        showTestFeedback(outcome == .executed ? .succeeded : .failed)
    }

    private func showTestFeedback(_ feedback: TestFeedback) {
        guard isLiveTestHostAvailable,
              ModalAlertPresentationPolicy.shouldApplyModalPickerResult(
                  isSheetVisible: isSheetVisible,
                  hasFinished: didFinish
              )
        else { return }
        testFeedbackGeneration &+= 1
        let generation = testFeedbackGeneration
        testFeedbackResetTask?.cancel()
        testFeedbackResetTask = nil
        if reduceMotion {
            testFeedback = feedback
        } else {
            withAnimation(.easeOut(duration: 0.16)) {
                testFeedback = feedback
            }
        }
        let delaySeconds: UInt64 = feedback == .needsAccessibility ? 8 : 3
        testFeedbackResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delaySeconds * 1_000_000_000)
            guard !Task.isCancelled, testFeedbackGeneration == generation else { return }
            testFeedbackResetTask = nil
            guard !didFinish,
                  isLiveTestHostAvailable,
                  ModalAlertPresentationPolicy.shouldApplyModalPickerResult(
                      isSheetVisible: isSheetVisible,
                      hasFinished: didFinish
                  )
            else { return }
            if reduceMotion {
                testFeedback = nil
            } else {
                withAnimation(.easeOut(duration: 0.2)) {
                    testFeedback = nil
                }
            }
        }
    }

    private func clearTestFeedback() {
        testRunID = UUID()
        isTesting = false
        testRunTask?.cancel()
        testRunTask = nil
        testFeedbackGeneration &+= 1
        testFeedbackResetTask?.cancel()
        testFeedbackResetTask = nil
        if testFeedback != nil {
            testFeedback = nil
        }
    }

    private var templatesRow: some View {
        let canApplyTemplate = ModalAlertPresentationPolicy.canRunSheetAction(
            hasFinished: didFinish,
            isBusy: isTesting,
            isPresentingModalPanel: isChoosingFolder
        )
        return HStack(alignment: .top, spacing: 8) {
            Text("Templates")
                .font(HaloFont.body)
                .foregroundStyle(.secondary)
                .padding(.top, 3)
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(ActionTemplate.all) { template in
                    Button {
                        apply(template)
                    } label: {
                        Label(template.label, systemImage: template.displaySFSymbol)
                    }
                    .compatGlassButtonStyle()
                    .controlSize(.small)
                    .disabled(!canApplyTemplate)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .compatGlassEffectContainer(spacing: 6)
        }
    }

    private var sfSymbolSection: some View {
        let trimmed = trimmedSymbol
        let invalid = isCustomSymbolInvalid
        let previewName = (trimmed.isEmpty || invalid) ? kind.defaultSFSymbol : trimmed
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("SF Symbol (optional)")
                    .font(HaloFont.body)
                TextField("SF Symbol (optional)", text: $symbol, prompt: Text(verbatim: kind.defaultSFSymbol))
                    .labelsHidden()
                    .focused($focusedField, equals: .symbol)
                    .disabled(!canEditDraftControls)
                    .onSubmit(submitIfValid)
                Image(systemName: previewName)
                    .frame(width: 24)
                    .foregroundStyle(invalid ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                    .accessibilityHidden(true)
            }

            if invalid {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(SettingsLayout.warningInk)
                        .accessibilityHidden(true)
                    Text("Symbol not found — default icon will be used.")
                        .font(.caption)
                        .foregroundStyle(SettingsLayout.warningInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }

            let chrome = actionsChromeStyle
            let isStandardChrome = colorSchemeContrast != .increased && !reduceTransparency
            HStack(spacing: 6) {
                ForEach(Self.quickPickSymbols) { pick in
                    let isSelected = trimmedSymbol == pick.name
                    let borderWidth: CGFloat = isStandardChrome
                        ? (isSelected ? 1.0 : 0.6)
                        : (isSelected ? chrome.symbolTileSelectedBorderWidth : chrome.symbolTileBorderWidth)
                    Button {
                        guard canEditDraftControls else { return }
                        symbol = isSelected ? "" : pick.name
                    } label: {
                        Image(systemName: pick.name)
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 26, height: 24)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            .background {
                                if chrome.symbolTileUsesOpaqueBase {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(Color(.sRGB, white: chrome.opaqueBaseWhite, opacity: 1.0))
                                        if isSelected {
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(Color.accentColor.opacity(chrome.symbolTileSelectedOverlayOpacity))
                                        }
                                    }
                                } else {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(
                                            isSelected
                                                ? Color.accentColor.opacity(chrome.symbolTileSelectedOverlayOpacity)
                                                : SettingsLayout.controlFill
                                        )
                                }
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(
                                        isSelected
                                            ? Color.accentColor.opacity(chrome.symbolTileSelectedBorderOpacity)
                                            : (chrome.symbolTileUsesOpaqueBase
                                                ? (colorScheme == .dark ? Color.white : Color.black)
                                                    .opacity(chrome.symbolTileBorderOpacity)
                                                : SettingsLayout.groupStroke),
                                        lineWidth: borderWidth
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canEditDraftControls)
                    .help(pick.labelKey)
                    .accessibilityLabel(pick.labelKey)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func apply(_ template: ActionTemplate) {
        guard ModalAlertPresentationPolicy.canRunSheetAction(
            hasFinished: didFinish,
            isBusy: isTesting,
            isPresentingModalPanel: isChoosingFolder
        ) else { return }
        label = template.label
        kind = template.kind
        payload = template.payload
        symbol = template.sfSymbol ?? ""
        clearTestFeedback()
    }

    private func requestAccessibilityFromEditor() {
        guard canGrantAccessibility,
              ActionEditorInteractionPolicy.canGrantAccessibility(
                  isWindowOpen: isWindowOpen && SettingsToastCenter.shared.isHostVisible,
                  isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
                  isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended,
                  hasFinished: didFinish,
                  isTesting: isTesting,
                  isChoosingFolder: isChoosingFolder
              ),
              NSApp?.modalWindow == nil
        else { return }
        (NSApp.delegate as? AppDelegate)?.requestAccessibility()
    }

    /// Directory-only picker for Open Folder; stores the path with `~`
    /// abbreviated so it stays portable across profile exports.
    private func chooseFolder() {
        guard canChooseFolder,
              ActionEditorInteractionPolicy.canChooseFolder(
                  isWindowOpen: isWindowOpen && SettingsToastCenter.shared.isHostVisible,
                  isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
                  isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended,
                  hasFinished: didFinish,
                  isTesting: isTesting,
                  isChoosingFolder: isChoosingFolder
              ),
              ModalAlertPresentationPolicy.canPresentSavePanel(
                  isPresentingSavePanel: isChoosingFolder,
                  hasActiveModalWindow: NSApp?.modalWindow != nil,
                  isSheetVisible: isSheetVisible,
                  isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
                  isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended
              )
        else { return }
        isChoosingFolder = true
        defer { isChoosingFolder = false }

        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = NSLocalizedString("Choose", comment: "Open Folder picker confirm button")
        if let folderURL = ActionExecutor.folderURL(from: payload) {
            panel.directoryURL = folderURL
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard ModalAlertPresentationPolicy.shouldApplyModalPickerResult(
            isSheetVisible: isSheetVisible,
            hasFinished: didFinish
        ) else { return }
        guard NSWorkspaceActionRuntime.isPlainDirectory(at: url) else {
            NSSound.beep()
            showTestFeedback(.failed)
            return
        }
        payload = (url.path as NSString).abbreviatingWithTildeInPath
        if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            label = FileManager.default.displayName(atPath: url.path)
        }
    }

    /// Payload editor branches on kind: path field + folder picker, URL
    /// field, single TextField for the shortcut name + keyboard combo,
    /// multi-line TextEditor for AppleScript source.
    @ViewBuilder
    private var payloadEditor: some View {
        let trimmedPayload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        let inlineErrorColor = TestFeedback.failed.tint(colorScheme: colorScheme, contrast: colorSchemeContrast)
        switch kind {
        case .openFolder:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    TextField("Folder path", text: $payload, prompt: Text(verbatim: "~/Downloads"))
                        .labelsHidden()
                        .focused($focusedField, equals: .payload)
                        .disabled(!canEditDraftControls)
                        .onSubmit(submitIfValid)
                    Button("Choose…") { chooseFolder() }
                        .compatGlassButtonStyle()
                        .disabled(!canChooseFolder)
                }
                if !trimmedPayload.isEmpty, ActionExecutor.validate(kind: .openFolder, payload: payload) != .valid {
                    Text("Enter a folder path starting with ~/ or /.")
                        .font(.caption)
                        .foregroundStyle(inlineErrorColor)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Opens the folder in Finder. No Accessibility permission needed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .openURL:
            VStack(alignment: .leading, spacing: 4) {
                TextField("URL", text: $payload, prompt: Text(verbatim: "https://…  vscode://…  obsidian://…"))
                    .labelsHidden()
                    .focused($focusedField, equals: .payload)
                    .disabled(!canEditDraftControls)
                    .onSubmit(submitIfValid)
                if !trimmedPayload.isEmpty, ActionExecutor.validate(kind: .openURL, payload: payload) != .valid {
                    if ActionExecutor.hasBlockedURLScheme(payload) {
                        Text("This URL scheme isn't allowed for security reasons.")
                            .font(.caption)
                            .foregroundStyle(inlineErrorColor)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Include a scheme, e.g. https:// or obsidian://.")
                            .font(.caption)
                            .foregroundStyle(inlineErrorColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("Opens the link or app deep link. No Accessibility permission needed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .keyboardShortcut:
            VStack(alignment: .leading, spacing: 4) {
                TextField("Keyboard shortcut", text: $payload, prompt: Text("e.g. cmd+n  or  ⌃⌥F"))
                    .labelsHidden()
                    .focused($focusedField, equals: .payload)
                    .disabled(!canEditDraftControls)
                    .onSubmit(submitIfValid)
                if !trimmedPayload.isEmpty, let parsed = KeyboardShortcut.parse(payload) {
                    Text("Sends \(parsed.displaySymbols) to the target app. Needs Accessibility permission.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !trimmedPayload.isEmpty {
                    Text("Couldn't parse. Use `cmd+n` style; modifiers: cmd / opt / ctrl / shift.")
                        .font(.caption)
                        .foregroundStyle(inlineErrorColor)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Combo sent to the bound app on commit. Needs Accessibility permission.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let duplicateName = duplicateConflictName {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(SettingsLayout.warningInk)
                            .accessibilityHidden(true)
                        Text(String(
                            format: NSLocalizedString(
                                "Already used by \"%@\".",
                                comment: "Action editor warning when another shortcut action on the same app uses the same key combo; %@ is the conflicting action label"
                            ),
                            duplicateName
                        ))
                        .font(.caption)
                        .foregroundStyle(SettingsLayout.warningInk)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        case .runShortcut:
            VStack(alignment: .leading, spacing: 4) {
                TextField("Run Shortcut", text: $payload, prompt: Text("Shortcut name (e.g. Daily Plan)"))
                    .labelsHidden()
                    .focused($focusedField, equals: .payload)
                    .disabled(!canEditDraftControls)
                    .onSubmit(submitIfValid)
                Text("Matches by exact name in the Shortcuts app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .appleScript:
            let chrome = actionsChromeStyle
            VStack(alignment: .leading, spacing: 4) {
                Text("AppleScript source")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $payload)
                    .font(.system(.body, design: .monospaced))
                    .frame(height: 120)
                    .focused($focusedField, equals: .script)
                    .disabled(!canEditDraftControls)
                    .accessibilityLabel(Text("AppleScript source"))
                    .padding(6)
                    .background {
                        if chrome.scriptEditorUsesOpaqueBackground {
                            RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                                .fill(Color(nsColor: .textBackgroundColor))
                        } else {
                            RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                                .fill(Color.secondary.opacity(0.10))
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                            .strokeBorder(
                                chrome.scriptEditorUsesOpaqueBackground
                                    ? (colorScheme == .dark ? Color.white : Color.black)
                                        .opacity(chrome.scriptEditorBorderOpacity)
                                    : SettingsLayout.groupStroke,
                                lineWidth: chrome.scriptEditorBorderWidth
                            )
                            .allowsHitTesting(false)
                    )
                Text("Halo executes the script as-is. Each app it touches will prompt for Apple Events permission on first run.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var duplicateConflictName: String? {
        guard kind == .keyboardShortcut else { return nil }
        return KeyboardShortcut.duplicateActionName(
            forShortcutPayload: payload,
            excluding: target.existing?.id,
            in: existingActions
        )
    }

    private var trimmedSymbol: String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isSymbolValid(_ trimmedName: String) -> Bool {
        guard !trimmedName.isEmpty else { return true }
        return NSImage(systemSymbolName: trimmedName, accessibilityDescription: nil) != nil
    }

    private func updateSymbolValidity() {
        isCustomSymbolInvalid = !Self.isSymbolValid(trimmedSymbol)
    }

    private var canTest: Bool {
        ActionExecutor.validate(kind: kind, payload: payload).isValid
    }

    private var isValid: Bool {
        !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && canTest
    }

    private var canEditDraftControls: Bool {
        ActionEditorInteractionPolicy.canEditDraftControls(
            hasFinished: didFinish,
            isTesting: isTesting,
            isChoosingFolder: isChoosingFolder
        )
    }

    private var canChooseFolder: Bool {
        ActionEditorInteractionPolicy.canChooseFolder(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            hasFinished: didFinish,
            isTesting: isTesting,
            isChoosingFolder: isChoosingFolder
        )
    }

    private var canGrantAccessibility: Bool {
        ActionEditorInteractionPolicy.canGrantAccessibility(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            hasFinished: didFinish,
            isTesting: isTesting,
            isChoosingFolder: isChoosingFolder
        )
    }

    private var canSubmit: Bool {
        SettingsModalPresentationPolicy.canSubmitSheet(
            isMatchingSheetActive: true,
            hasSubmitted: didFinish,
            isValid: ActionEditorInteractionPolicy.canSubmitSheet(
                hasFinished: didFinish,
                isValid: isValid,
                isTesting: isTesting,
                isChoosingFolder: isChoosingFolder
            )
        )
    }

    private var canCancel: Bool {
        SettingsModalPresentationPolicy.canFinishSheet(
            isMatchingSheetActive: true,
            hasFinished: didFinish
        ) && ActionEditorInteractionPolicy.canDismissSheet(
            hasFinished: didFinish,
            isTesting: isTesting,
            isChoosingFolder: isChoosingFolder
        )
    }

    private func submitIfValid() {
        guard canSubmit else { return }
        didFinish = true
        onFinish(buildAction())
    }

    private func cancelEditor() {
        guard canCancel else { return }
        didFinish = true
        onFinish(nil)
    }

    private func buildAction() -> HaloAction {
        let trimmed = trimmedSymbol
        let resolvedSymbol = (!trimmed.isEmpty && Self.isSymbolValid(trimmed)) ? trimmed : nil
        return HaloAction(
            id: target.existing?.id ?? UUID(),
            label: label.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            payload: payload.trimmingCharacters(in: .whitespacesAndNewlines),
            sfSymbol: resolvedSymbol
        )
    }
}
