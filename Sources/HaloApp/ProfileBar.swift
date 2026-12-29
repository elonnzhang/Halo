import SwiftUI
import AppKit
import UniformTypeIdentifiers
import HaloCore
import HaloUI

/// Fallback color palette used when a profile has no `tint` set.
/// Six OKLCH-tuned hues at perceptually-matched lightness/chroma —
/// distinguishable at 8pt without being garish. Indexed into by the
/// profile's row position so order is stable.
private enum ProfileDotPalette {
    static let fallback: [Color] = [
        IdentityColor(lightness: 0.62, chroma: 0.18, hue: 250).swiftUIColor,  // blue
        IdentityColor(lightness: 0.60, chroma: 0.18, hue: 290).swiftUIColor,  // violet
        IdentityColor(lightness: 0.74, chroma: 0.16, hue: 75).swiftUIColor,   // amber
        IdentityColor(lightness: 0.66, chroma: 0.17, hue: 345).swiftUIColor,  // pink
        IdentityColor(lightness: 0.68, chroma: 0.16, hue: 145).swiftUIColor,  // green
        IdentityColor(lightness: 0.68, chroma: 0.14, hue: 195).swiftUIColor,  // teal
    ]
}

/// Shared window-scoped coordinator for `ProfileBar` scene launches so a
/// confirmed launch survives switching Settings tabs (`Apps -> Controls`)
/// while keeping `isLaunching` live across tab remounts (preventing cross-tab
/// duplicate launches) and cancelling immediately when the Settings window
/// closes.
@MainActor
private final class ProfileSceneLaunchCoordinator: ObservableObject {
    static let shared = ProfileSceneLaunchCoordinator()

    @Published private(set) var isLaunching = false
    private var task: Task<Void, Never>?
    private var taskID = UUID()

    private init() {}

    func launch(
        bundleIDs: [String],
        profileName: String,
        isWindowOpen: Bool,
        isWindowMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) {
        let toast = SettingsToastCenter.shared
        guard SettingsWindowVisibilityPolicy.canInitiateSceneLaunch(
            isWindowOpen: isWindowOpen && toast.isHostVisible,
            isMiniaturized: isWindowMiniaturized || toast.isHostMiniaturized,
            isSystemSuspended: isSystemSuspended || toast.isHostSystemSuspended,
            isLaunching: isLaunching,
            hasLaunchableApps: !bundleIDs.isEmpty
        ) else { return }
        let startEpoch = toast.hostSessionEpoch
        toast.unregisterWindowScopedTask(id: taskID)
        task?.cancel()
        let currentID = UUID()
        taskID = currentID
        isLaunching = true
        let launchTask = Task { @MainActor [weak self] in
            defer {
                SettingsToastCenter.shared.unregisterWindowScopedTask(id: currentID)
                if let self, self.taskID == currentID {
                    self.isLaunching = false
                    self.task = nil
                }
            }
            guard let self,
                  SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                      isWindowOpen: SettingsToastCenter.shared.isHostVisible,
                      isTaskCancelled: Task.isCancelled,
                      isMatchingTaskID: self.taskID == currentID,
                      startEpoch: startEpoch,
                      currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
                  ) else { return }
            let summary = await Switcher.live().launchScene(bundleIDs: bundleIDs)
            guard SettingsWindowVisibilityPolicy.shouldDeliverSceneLaunchSummary(
                isWindowOpen: SettingsToastCenter.shared.isHostVisible,
                isTaskCancelled: Task.isCancelled,
                isMatchingTaskID: self.taskID == currentID,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
            ) else { return }
            Self.presentLaunchSummary(summary, profileName: profileName, startEpoch: startEpoch)
        }
        task = launchTask
        toast.registerWindowScopedTask(id: currentID) { [weak self] in
            launchTask.cancel()
            if let self, self.taskID == currentID {
                self.isLaunching = false
                self.task = nil
                self.taskID = UUID()
            }
        }
    }

    func cancel() {
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: taskID)
        task?.cancel()
        task = nil
        taskID = UUID()
        isLaunching = false
    }

    private static func presentLaunchSummary(
        _ summary: SceneLaunchSummary,
        profileName: String,
        startEpoch: UInt64
    ) {
        let toast = SettingsToastCenter.shared
        guard SettingsWindowVisibilityPolicy.shouldDeliverSceneLaunchSummary(
            isWindowOpen: toast.isHostVisible,
            isTaskCancelled: Task.isCancelled,
            isMatchingTaskID: true,
            startEpoch: startEpoch,
            currentEpoch: toast.hostSessionEpoch
        ) else { return }
        if summary.launched.isEmpty && summary.failed.isEmpty {
            guard !summary.alreadyRunning.isEmpty else { return }
            let message = String(
                format: NSLocalizedString(
                    "All apps in \"%@\" are already running.",
                    comment: "Scene launch toast when every pinned app is already running"
                ),
                profileName
            )
            toast.show(
                message,
                systemImage: "checkmark.circle.fill",
                tone: .neutral,
                duration: 3.5
            )
            return
        }

        var parts: [String] = []
        if !summary.launched.isEmpty {
            parts.append(
                String(
                    format: NSLocalizedString(
                        "Launched %d",
                        comment: "Scene launch count of newly launched apps"
                    ),
                    summary.launched.count
                )
            )
        }
        if !summary.alreadyRunning.isEmpty {
            parts.append(
                String(
                    format: NSLocalizedString(
                        "%d already running",
                        comment: "Scene launch count of already running apps"
                    ),
                    summary.alreadyRunning.count
                )
            )
        }
        if !summary.failed.isEmpty {
            parts.append(
                String(
                    format: NSLocalizedString(
                        "%d failed",
                        comment: "Scene launch count of failed app launches"
                    ),
                    summary.failed.count
                )
            )
        }

        let message = String(
            format: NSLocalizedString(
                "%@: %@",
                comment: "Scene launch toast summary format"
            ),
            profileName,
            parts.joined(separator: " · ")
        )
        let hasFailure = !summary.failed.isEmpty
        toast.show(
            message,
            systemImage: hasFailure ? "exclamationmark.triangle.fill" : "play.circle.fill",
            tone: hasFailure ? .warning : .success,
            duration: 4.0
        )
    }
}

/// Shared window-scoped coordinator for `ProfileBar` `.haloprofile` exports so
/// confirmed exports survive Settings tab switches while keeping `isExporting`
/// live across tab remounts and cancelling immediately when Settings closes.
@MainActor
private final class ProfileExportCoordinator: ObservableObject {
    static let shared = ProfileExportCoordinator()

    @Published private(set) var isExporting = false
    private var task: Task<Void, Never>?
    private var taskID = UUID()

    private init() {}

    func startExport(
        profiles: [BindingProfile],
        suggestedFileName: String,
        actions: [String: [HaloAction]],
        isWindowOpen: Bool
    ) {
        let toast = SettingsToastCenter.shared
        guard isWindowOpen, toast.isHostVisible, !isExporting, !ProfileTransferUI.isTransferBusy else { return }
        let startEpoch = toast.hostSessionEpoch
        toast.unregisterWindowScopedTask(id: taskID)
        task?.cancel()
        let currentID = UUID()
        taskID = currentID
        isExporting = true
        let exportTask = Task { @MainActor [weak self] in
            defer {
                SettingsToastCenter.shared.unregisterWindowScopedTask(id: currentID)
                if let self, self.taskID == currentID {
                    self.isExporting = false
                    self.task = nil
                }
            }
            guard let self,
                  SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                      isWindowOpen: SettingsToastCenter.shared.isHostVisible,
                      isTaskCancelled: Task.isCancelled,
                      isMatchingTaskID: self.taskID == currentID,
                      startEpoch: startEpoch,
                      currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
                  ) else { return }
            await ProfileTransferUI.exportProfiles(
                profiles,
                suggestedFileName: suggestedFileName,
                actions: actions,
                startEpoch: startEpoch
            )
        }
        task = exportTask
        toast.registerWindowScopedTask(id: currentID) { [weak self] in
            exportTask.cancel()
            if let self, self.taskID == currentID {
                self.isExporting = false
                self.task = nil
                self.taskID = UUID()
            }
        }
    }

    func cancel() {
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: taskID)
        task?.cancel()
        task = nil
        taskID = UUID()
        isExporting = false
    }
}

/// Scene switcher at the top of `AppsTab`, and that page's scroll container:
/// the page header is pinned as a scroll-edge bar with "Show ALL", "+ New",
/// and the manage menu, while the profile chips and `pageContent` scroll
/// beneath it.
struct ProfileBar<Page: View>: View {
    @ObservedObject var prefs: AppPreferences
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    /// The page's cards, laid out below the chips.
    @ViewBuilder let pageContent: () -> Page

    @State private var renamingID: UUID?
    @State private var renameDraft: String = ""
    @State private var didSelectRenameText = false
    @FocusState private var renameFieldFocused: Bool

    private enum ActiveSheet: Identifiable {
        case newProfile
        case importPreview(PendingProfileImport)
        case shareCard(BindingProfile)

        var id: String {
            switch self {
            case .newProfile: return "newProfile"
            case .importPreview(let pending): return "import-\(pending.id.uuidString)"
            case .shareCard(let profile): return "share-\(profile.id.uuidString)"
            }
        }
    }

    @State private var activeSheet: ActiveSheet?
    @State private var newName: String = ""
    @State private var newStart: NewProfileStart = .cloneActive
    @State private var deletingID: UUID?
    @State private var draggedID: UUID?
    @State private var dropTargetID: UUID?
    @State private var isPointerOutsideBarDuringDrag = false
    @State private var isImportingProfile = false
    @State private var importTask: Task<Void, Never>?
    @State private var importTaskID = UUID()
    @ObservedObject private var profileExporter = ProfileExportCoordinator.shared
    @ObservedObject private var sceneLauncher = ProfileSceneLaunchCoordinator.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var isWindowCurrentlyOpen: Bool {
        isWindowOpen && SettingsToastCenter.shared.isHostVisible
    }

    private var isTransferBusy: Bool {
        profileExporter.isExporting || isImportingProfile || ProfileTransferUI.isTransferBusy
    }

    private var isLaunchingScene: Bool {
        sceneLauncher.isLaunching
    }

    private var hasActiveModal: Bool {
        activeSheet != nil || deletingID != nil
    }

    private var shouldClearDragForLifecycle: Bool {
        WheelDragDropPolicy.shouldClearDragOnLifecycleChange(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private var shouldCancelImportScan: Bool {
        SettingsWindowVisibilityPolicy.shouldCancelImportScanOnLifecycleChange(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private var shouldWatchExternalDropRelease: Bool {
        WheelDragDropPolicy.shouldWatchExternalDropRelease(
            hasActiveDrag: draggedID != nil,
            isPointerOutsideWheel: isPointerOutsideBarDuringDrag,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private func cancelInFlightImport() {
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: importTaskID)
        importTask?.cancel()
        importTask = nil
        importTaskID = UUID()
        isImportingProfile = false
    }

    private func cancelInFlightExport() {
        profileExporter.cancel()
    }

    private func cancelInFlightSceneLaunch() {
        sceneLauncher.cancel()
    }

    private func teardownTransientState(cancelWindowScopedTasks: Bool) {
        commitActiveRenameIfNeeded()
        clearDragState()
        cancelInFlightImport()
        if cancelWindowScopedTasks {
            cancelInFlightExport()
            cancelInFlightSceneLaunch()
        }
        activeSheet = nil
        deletingID = nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                chips
                pageContent()
            }
            .padding(.top, 8)
            .padding(.bottom, 26)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .compatScrollEdgeBar { header }
        .onContinuousHover { _ in
            // If a chip drag was cancelled via Esc or dropped outside the bar,
            // AppKit never calls `performDrop`. Clear stale drag indicators as
            // soon as the pointer moves without the primary button held.
            if (draggedID != nil || dropTargetID != nil),
               WheelDragDropPolicy.shouldClearDragOnDropExit(
                   pressedMouseButtons: NSEvent.pressedMouseButtons
               ) {
                clearDragState()
            }
        }
        .task(id: shouldWatchExternalDropRelease) {
            guard shouldWatchExternalDropRelease else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, shouldWatchExternalDropRelease else { break }
                if WheelDragDropPolicy.shouldClearDragOnDropExit(
                    pressedMouseButtons: NSEvent.pressedMouseButtons
                ) {
                    clearDragState()
                    break
                }
            }
        }
        .compatOnChange(of: shouldClearDragForLifecycle) { shouldClear in
            if shouldClear {
                clearDragState()
            }
        }
        .compatOnChange(of: shouldCancelImportScan) { shouldCancel in
            if shouldCancel {
                cancelInFlightImport()
            }
        }
        .compatOnChange(of: controlActiveState) { state in
            if state == .inactive {
                clearDragState()
            }
        }
        .compatOnChange(of: prefs.profiles) { newProfiles in
            if let id = renamingID, !newProfiles.contains(where: { $0.id == id }) {
                cancelRename()
            }
            if let id = deletingID,
               !newProfiles.contains(where: { $0.id == id }) || newProfiles.count <= 1 {
                deletingID = nil
            }
            if case .shareCard(let profile) = activeSheet,
               !ProfileCardModel.shouldKeepSheetOpen(
                   profileID: profile.id,
                   in: newProfiles.map(\.id),
                   isWindowOpen: isWindowOpen
               ) {
                activeSheet = nil
            }
            if let id = draggedID, !newProfiles.contains(where: { $0.id == id }) {
                clearDragState()
            } else if let id = dropTargetID, !newProfiles.contains(where: { $0.id == id }) {
                dropTargetID = nil
            }
        }
        .onDisappear {
            teardownTransientState(
                cancelWindowScopedTasks: SettingsWindowVisibilityPolicy.shouldCancelWindowScopedTaskOnTabDisappear(
                    isWindowOpen: isWindowOpen,
                    isHostToastVisible: SettingsToastCenter.shared.isHostVisible
                )
            )
        }
        .compatOnChange(of: isWindowOpen) { open in
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                teardownTransientState(cancelWindowScopedTasks: true)
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .newProfile:
                newProfileSheet
            case .importPreview(let pending):
                ProfileImportPreviewSheet(
                    pending: pending,
                    isWindowOpen: isWindowOpen,
                    isWindowMiniaturized: isWindowMiniaturized,
                    isSystemSuspended: isSystemSuspended,
                    onCancel: { activeSheet = nil },
                    onImport: { skipMissing in
                        handleImport(pending, skipMissing: skipMissing)
                    }
                )
            case .shareCard(let profile):
                ProfileCardSheet(
                    profile: profile,
                    prefs: prefs,
                    isWindowOpen: isWindowOpen,
                    isWindowMiniaturized: isWindowMiniaturized,
                    isSystemSuspended: isSystemSuspended
                )
            }
        }
        .alert(
            "Delete profile?",
            isPresented: Binding(
                get: { deletingID != nil },
                set: { if !$0 { deletingID = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { deletingID = nil }
            Button("Delete", role: .destructive) {
                let targetID = deletingID
                deletingID = nil
                guard let targetID else { return }
                prefs.deleteProfile(targetID)
            }
        } message: {
            Text("This profile's pins and identity colours will be removed. Global settings are unaffected.")
        }
    }

    // MARK: - Header

    /// Pinned Golden Gate scroll-edge header with Show ALL pill, + New pill,
    /// and the circular profile manage menu.
    private var header: some View {
        SettingsPageHeader(.apps) {
            showAllPill
            newHeaderButton
            manageMenu
        }
    }

    private var chips: some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(Array(prefs.profiles.enumerated()), id: \.element.id) { index, profile in
                chip(profile, index: index)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .compatGlassEffectContainer(spacing: 8)
        .padding(.horizontal, SettingsLayout.pageInset)
        .contentShape(Rectangle())
        .onDrop(of: [UTType.plainText], delegate: ProfileBarContainerDropDelegate(
            canAcceptDrop: !shouldClearDragForLifecycle,
            draggedID: $draggedID,
            dropTargetID: $dropTargetID,
            isPointerOutsideBarDuringDrag: $isPointerOutsideBarDuringDrag
        ))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Profiles"))
    }

    /// Clean Golden Gate pill toggle for "Show ALL".
    private var showAllPill: some View {
        let isOn = prefs.showAllProfile
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let borderColor: Color = {
            if isOn {
                return isIncreasedContrast ? Color.accentColor : Color.accentColor.opacity(0.35)
            }
            if isIncreasedContrast {
                return isDark ? Color.white.opacity(0.58) : Color.black.opacity(0.46)
            }
            return SettingsLayout.groupStroke
        }()
        return Button {
            prefs.showAllProfile.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 12, weight: .medium))
                Text("Show ALL")
                    .font(HaloFont.bodyMedium)
            }
            .foregroundStyle((isOn && !isIncreasedContrast) ? Color.accentColor : Color.primary)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .modifier(ProfileCapsuleSurface(
                fallbackFill: isOn ? Color.accentColor.opacity(0.12) : SettingsLayout.controlFill,
                glassTint: isOn ? Color.accentColor.opacity(0.18) : nil,
                hcAccentTint: isOn ? Color.accentColor.opacity(isDark ? 0.28 : 0.16) : nil,
                borderColor: borderColor,
                borderWidth: isIncreasedContrast ? 1.5 : (isOn ? 1 : 0.75),
                isIncreasedContrast: isIncreasedContrast,
                isDark: isDark
            ))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Adds a built-in profile that opens a watchOS-style grid of every installed app. Tab to switch to it.")
        .accessibilityLabel(Text("Show ALL"))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    private var newHeaderButton: some View {
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let borderColor: Color = isIncreasedContrast
            ? (isDark ? Color.white.opacity(0.58) : Color.black.opacity(0.46))
            : SettingsLayout.groupStroke
        return Button(action: startNewProfile) {
            HStack(spacing: 5) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                Text("New")
                    .font(HaloFont.bodyMedium)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .modifier(ProfileCapsuleSurface(
                fallbackFill: SettingsLayout.controlFill,
                glassTint: nil,
                hcAccentTint: nil,
                borderColor: borderColor,
                borderWidth: isIncreasedContrast ? 1.5 : 0.75,
                isIncreasedContrast: isIncreasedContrast,
                isDark: isDark
            ))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(hasActiveModal || isTransferBusy)
        .help("New profile")
        .accessibilityLabel(Text("New profile"))
    }

    private var manageMenu: some View {
        Menu {
            pillMenu(prefs.activeProfile, isActive: true, includeExportAll: true)
        } label: {
            Label("Manage profile", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
        }
        .modifier(ManageMenuStyle())
        .fixedSize()
        .help("Manage profile")
    }

    // MARK: - Chips

    @ViewBuilder
    private func chip(_ profile: BindingProfile, index: Int) -> some View {
        if renamingID == profile.id {
            renameChip(profile)
        } else {
            let isActive = profile.id == prefs.activeProfileID
            let pinnedIDs = profile.launchablePinnedBundleIDs
            let canLaunchScene = SettingsWindowVisibilityPolicy.canInitiateSceneLaunch(
                isWindowOpen: isWindowOpen,
                isMiniaturized: isWindowMiniaturized,
                isSystemSuspended: isSystemSuspended,
                isLaunching: isLaunchingScene,
                hasLaunchableApps: !pinnedIDs.isEmpty
            )
            let canDelete = prefs.profiles.count > 1
            Button { select(profile) } label: {
                SceneChip(
                    name: profile.name,
                    dot: dotColor(for: profile, index: index),
                    accent: profile.tint?.swiftUIColor,
                    isActive: isActive,
                    insertion: insertionEdge(for: profile)
                )
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded { startRename(profile) })
            .contextMenu { pillMenu(profile, isActive: isActive) }
            .help(chipHelp(profile, isActive: isActive))
            .onDrag {
                guard !shouldClearDragForLifecycle else {
                    clearDragState()
                    return NSItemProvider()
                }
                isPointerOutsideBarDuringDrag = false
                draggedID = profile.id
                return NSItemProvider(object: profile.id.uuidString as NSString)
            }
            .onDrop(of: [UTType.plainText], delegate: ProfileChipDropDelegate(
                targetID: profile.id,
                prefs: prefs,
                reduceMotion: reduceMotion,
                canAcceptDrop: !shouldClearDragForLifecycle,
                draggedID: $draggedID,
                dropTargetID: $dropTargetID,
                isPointerOutsideBarDuringDrag: $isPointerOutsideBarDuringDrag
            ))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(profile.name))
            .accessibilityValue(Text(verbatim: chipSummary(for: profile)))
            .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select(profile) }
            .accessibilityActions {
                if canLaunchScene {
                    Button("Launch Scene") {
                        launchScene(for: profile, bundleIDs: pinnedIDs)
                    }
                }
                Button("Rename…") { startRename(profile) }
                Button("Duplicate") { duplicate(profile) }
                if index > 0 {
                    Button("Move Left") { moveProfile(profile.id, by: -1) }
                }
                if index < prefs.profiles.count - 1 {
                    Button("Move Right") { moveProfile(profile.id, by: 1) }
                }
                if canDelete {
                    Button("Delete") { requestDelete(profile) }
                }
            }
        }
    }

    private func dotColor(for profile: BindingProfile, index: Int) -> Color {
        if let tint = profile.tint { return tint.swiftUIColor }
        return ProfileDotPalette.fallback[index % ProfileDotPalette.fallback.count]
    }

    private func insertionEdge(for profile: BindingProfile) -> SceneChip.Insertion? {
        guard dropTargetID == profile.id,
              let dragged = draggedID, dragged != profile.id,
              let from = prefs.profiles.firstIndex(where: { $0.id == dragged }),
              let to = prefs.profiles.firstIndex(where: { $0.id == profile.id })
        else { return nil }
        return from > to ? .leading : .trailing
    }

    private func chipHelp(_ profile: BindingProfile, isActive: Bool) -> String {
        var lines: [String] = [profile.name]
        let summary = chipSummary(for: profile)
        if !summary.isEmpty {
            lines.append(summary)
        }
        let hint = isActive
            ? NSLocalizedString("Active profile · double-click to rename · drag to reorder", comment: "")
            : NSLocalizedString("Click to switch · double-click to rename · drag to reorder", comment: "")
        lines.append(hint)
        return lines.joined(separator: "\n")
    }

    private func chipSummary(for profile: BindingProfile) -> String {
        var parts: [String] = []
        if profile.slotSource == .runningDockApps {
            parts.append(NSLocalizedString("Open apps", comment: ""))
        } else if profile.isSpatialMemoryActive {
            parts.append(NSLocalizedString("Spatial memory mode", comment: ""))
        }
        switch profile.displayTrigger {
        case .any:
            break
        case .builtInOnly:
            parts.append(NSLocalizedString("Built-in display only", comment: ""))
        case .externalDisplay:
            parts.append(NSLocalizedString("External display connected", comment: ""))
        }
        return parts.joined(separator: " · ")
    }

    private func renameChip(_ profile: BindingProfile) -> some View {
        TextField("Name", text: $renameDraft)
            .textFieldStyle(.plain)
            .font(HaloFont.bodyMedium)
            .focused($renameFieldFocused)
            .padding(.horizontal, 12)
            .frame(width: 148, height: 28)
            .background(Capsule(style: .circular).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(Capsule(style: .circular).strokeBorder(Color.accentColor, lineWidth: 1.5))
            .onAppear {
                didSelectRenameText = false
                renameFieldFocused = true
            }
            .onSubmit { commitRename(for: profile.id) }
            .onExitCommand { cancelRename() }
            .compatOnChange(of: renameFieldFocused) { focused in
                if focused {
                    guard !didSelectRenameText else { return }
                    didSelectRenameText = true
                    DispatchQueue.main.async {
                        guard renameFieldFocused,
                              renamingID == profile.id,
                              NSApp.keyWindow?.firstResponder is NSTextView
                        else { return }
                        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    }
                } else if renamingID == profile.id {
                    commitRename(for: profile.id)
                }
            }
    }

    @ViewBuilder
    private func pillMenu(_ profile: BindingProfile, isActive: Bool, includeExportAll: Bool = false) -> some View {
        let pinnedIDs = profile.launchablePinnedBundleIDs
        if !isActive {
            Button("Switch to \(profile.name)") {
                select(profile)
            }
        }
        Button {
            launchScene(for: profile, bundleIDs: pinnedIDs)
        } label: {
            Label("Launch Scene", systemImage: "play.circle")
        }
        .disabled(!SettingsWindowVisibilityPolicy.canInitiateSceneLaunch(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isLaunching: isLaunchingScene,
            hasLaunchableApps: !pinnedIDs.isEmpty
        ))
        Divider()
        Button("Rename…") { startRename(profile) }
        Button("Duplicate") { duplicate(profile) }
        if prefs.profiles.count > 1,
           let index = prefs.profiles.firstIndex(where: { $0.id == profile.id }) {
            Button("Move Left") {
                moveProfile(profile.id, by: -1)
            }
            .disabled(index == 0)
            Button("Move Right") {
                moveProfile(profile.id, by: 1)
            }
            .disabled(index >= prefs.profiles.count - 1)
        }
        Divider()
        Button("Share Profile Card…") {
            guard SettingsModalPresentationPolicy.canPresentLocalModal(
                hasLocalModal: hasActiveModal,
                isBusy: isTransferBusy,
                canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
            ) else { return }
            cancelInFlightImport()
            commitActiveRenameIfNeeded()
            let liveProfile = prefs.profiles.first(where: { $0.id == profile.id }) ?? profile
            activeSheet = .shareCard(liveProfile)
        }
        .disabled(hasActiveModal || isTransferBusy)
        Button("Export Profile…") {
            startExportSingleProfile(profile)
        }
        .disabled(hasActiveModal || isTransferBusy)
        if includeExportAll && prefs.profiles.count > 1 {
            Button("Export All Profiles…") {
                startExportAllProfiles()
            }
            .disabled(hasActiveModal || isTransferBusy)
        }
        Button("Import Profile…") {
            startImportProfile()
        }
        .disabled(hasActiveModal || isTransferBusy)
        Divider()
        Button("Delete", role: .destructive) {
            requestDelete(profile)
        }
        .disabled(prefs.profiles.count <= 1 || hasActiveModal || isTransferBusy)
    }

    private func clearDragState() {
        draggedID = nil
        dropTargetID = nil
        isPointerOutsideBarDuringDrag = false
    }

    private func select(_ profile: BindingProfile) {
        clearDragState()
        if let id = renamingID, id != profile.id { commitRename(for: id) }
        guard profile.id != prefs.activeProfileID else { return }
        (NSApp?.delegate as? AppDelegate)?.noteManualProfileSwitch()
        prefs.switchToProfile(profile.id)
    }

    private func startRename(_ profile: BindingProfile) {
        if renamingID == profile.id {
            renameFieldFocused = true
            return
        }
        commitActiveRenameIfNeeded()
        let liveProfile = prefs.profiles.first(where: { $0.id == profile.id }) ?? profile
        didSelectRenameText = false
        renameDraft = liveProfile.name
        renamingID = liveProfile.id
    }

    private func commitActiveRenameIfNeeded() {
        if let id = renamingID {
            commitRename(for: id)
        }
    }

    private func commitRename(for id: UUID) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { prefs.renameProfile(id, to: trimmed) }
        renamingID = nil
        renameFieldFocused = false
        didSelectRenameText = false
    }

    private func cancelRename() {
        renamingID = nil
        renameFieldFocused = false
        didSelectRenameText = false
    }

    private func requestDelete(_ profile: BindingProfile) {
        guard SettingsModalPresentationPolicy.canPresentLocalModal(
            hasLocalModal: hasActiveModal,
            isBusy: isTransferBusy,
            canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
        ) else { return }
        guard prefs.profiles.count > 1,
              prefs.profiles.contains(where: { $0.id == profile.id }) else { return }
        cancelInFlightImport()
        if renamingID == profile.id {
            cancelRename()
        } else {
            commitActiveRenameIfNeeded()
        }
        deletingID = profile.id
    }

    private func duplicate(_ profile: BindingProfile) {
        commitActiveRenameIfNeeded()
        let liveProfile = prefs.profiles.first(where: { $0.id == profile.id }) ?? profile
        let copyBase = String(
            format: NSLocalizedString("%@ copy", comment: "Default name when duplicating a profile"),
            liveProfile.name
        )
        let name = ProfileTransfer.uniqueProfileName(
            base: copyBase,
            existingNames: prefs.profiles.map(\.name)
        )
        let copy = prefs.addProfile(name: name, cloning: liveProfile.id)
        (NSApp?.delegate as? AppDelegate)?.noteManualProfileSwitch()
        prefs.switchToProfile(copy.id)
    }

    private func moveProfile(_ id: UUID, by delta: Int) {
        commitActiveRenameIfNeeded()
        guard let currentIndex = prefs.profiles.firstIndex(where: { $0.id == id }) else { return }
        let targetIndex = currentIndex + delta
        guard targetIndex >= 0, targetIndex < prefs.profiles.count else { return }
        if reduceMotion {
            prefs.reorderProfile(id, to: targetIndex)
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                prefs.reorderProfile(id, to: targetIndex)
            }
        }
    }

    private func launchScene(for profile: BindingProfile, bundleIDs: [String]) {
        let toast = SettingsToastCenter.shared
        guard SettingsWindowVisibilityPolicy.canInitiateSceneLaunch(
            isWindowOpen: isWindowOpen && toast.isHostVisible,
            isMiniaturized: isWindowMiniaturized || toast.isHostMiniaturized,
            isSystemSuspended: isSystemSuspended || toast.isHostSystemSuspended,
            isLaunching: isLaunchingScene,
            hasLaunchableApps: !bundleIDs.isEmpty
        ) else { return }
        commitActiveRenameIfNeeded()
        let liveProfile = prefs.profiles.first(where: { $0.id == profile.id }) ?? profile
        sceneLauncher.launch(
            bundleIDs: bundleIDs,
            profileName: liveProfile.name,
            isWindowOpen: isWindowOpen,
            isWindowMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private func startExportSingleProfile(_ profile: BindingProfile) {
        guard SettingsModalPresentationPolicy.canPresentLocalModal(
            hasLocalModal: hasActiveModal,
            isBusy: isTransferBusy,
            canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
        ) else { return }
        commitActiveRenameIfNeeded()
        let liveProfile = prefs.profiles.first(where: { $0.id == profile.id }) ?? profile
        startExportProfiles([liveProfile], suggestedFileName: liveProfile.name)
    }

    private func startExportAllProfiles() {
        guard SettingsModalPresentationPolicy.canPresentLocalModal(
            hasLocalModal: hasActiveModal,
            isBusy: isTransferBusy,
            canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
        ) else { return }
        commitActiveRenameIfNeeded()
        startExportProfiles(prefs.profiles, suggestedFileName: "Halo-Profiles")
    }

    private func startExportProfiles(_ profiles: [BindingProfile], suggestedFileName: String) {
        guard isWindowCurrentlyOpen,
              SettingsModalPresentationPolicy.canPresentLocalModal(
                  hasLocalModal: hasActiveModal,
                  isBusy: isTransferBusy,
                  canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
              ) else { return }
        profileExporter.startExport(
            profiles: profiles,
            suggestedFileName: suggestedFileName,
            actions: prefs.allActionBindings,
            isWindowOpen: isWindowOpen
        )
    }

    private func startImportProfile() {
        let toast = SettingsToastCenter.shared
        guard isWindowCurrentlyOpen,
              !isWindowMiniaturized,
              !isSystemSuspended,
              !toast.isHostMiniaturized,
              !toast.isHostSystemSuspended,
              SettingsModalPresentationPolicy.canPresentLocalModal(
                  hasLocalModal: hasActiveModal,
                  isBusy: isTransferBusy,
                  canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
              ) else { return }
        commitActiveRenameIfNeeded()
        let startEpoch = toast.hostSessionEpoch
        toast.unregisterWindowScopedTask(id: importTaskID)
        importTask?.cancel()
        let currentID = UUID()
        importTaskID = currentID
        isImportingProfile = true
        let task = Task { @MainActor in
            defer {
                SettingsToastCenter.shared.unregisterWindowScopedTask(id: currentID)
                if importTaskID == currentID {
                    isImportingProfile = false
                    importTask = nil
                }
            }
            guard !shouldCancelImportScan,
                  !SettingsToastCenter.shared.isHostMiniaturized,
                  !SettingsToastCenter.shared.isHostSystemSuspended,
                  SettingsWindowVisibilityPolicy.shouldPresentImportPreview(
                      isWindowOpen: isWindowCurrentlyOpen,
                      isTaskCancelled: Task.isCancelled,
                      isMatchingTaskID: importTaskID == currentID,
                      canPresentLocalModal: SettingsModalPresentationPolicy.canPresentLocalModal(
                          hasLocalModal: hasActiveModal,
                          isBusy: profileExporter.isExporting || ProfileTransferUI.isTransferBusy,
                          canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
                      ),
                      startEpoch: startEpoch,
                      currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
                  ) else { return }
            let result = await ProfileTransferUI.chooseImportFileAsync(
                prefs: prefs,
                startEpoch: startEpoch
            )
            guard !shouldCancelImportScan,
                  !SettingsToastCenter.shared.isHostMiniaturized,
                  !SettingsToastCenter.shared.isHostSystemSuspended,
                  SettingsWindowVisibilityPolicy.shouldPresentImportPreview(
                      isWindowOpen: isWindowCurrentlyOpen,
                      isTaskCancelled: Task.isCancelled,
                      isMatchingTaskID: importTaskID == currentID,
                      canPresentLocalModal: SettingsModalPresentationPolicy.canPresentLocalModal(
                          hasLocalModal: hasActiveModal,
                          isBusy: profileExporter.isExporting || ProfileTransferUI.isTransferBusy,
                          canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
                      ),
                      startEpoch: startEpoch,
                      currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
                  ) else { return }
            if let result {
                activeSheet = .importPreview(result)
            }
        }
        importTask = task
        SettingsToastCenter.shared.registerWindowScopedTask(id: currentID) {
            task.cancel()
        }
    }

    private func handleImport(_ pending: PendingProfileImport, skipMissing: Bool) {
        let isMatchingSheetActive: Bool
        if case .importPreview(let active) = activeSheet, active.id == pending.id {
            isMatchingSheetActive = true
        } else {
            isMatchingSheetActive = false
        }
        guard SettingsModalPresentationPolicy.canSubmitSheet(
            isMatchingSheetActive: isMatchingSheetActive,
            hasSubmitted: false,
            isValid: true
        ) else { return }
        activeSheet = nil
        let imported = prefs.importProfiles(
            from: pending.preview.document,
            skipMissingApps: skipMissing ? { pending.isAppInstalled($0) } : nil
        )
        if !imported.isEmpty {
            (NSApp?.delegate as? AppDelegate)?.noteManualProfileSwitch()
        }
        if imported.count == 1 {
            let message = String(
                format: NSLocalizedString(
                    "Imported “%@”.",
                    comment: "Toast shown after importing a single profile"
                ),
                imported[0].name
            )
            SettingsToastCenter.shared.show(
                message,
                systemImage: "checkmark.circle.fill",
                tone: .success,
                duration: 3.5
            )
        } else if imported.count > 1 {
            let message = String(
                format: NSLocalizedString(
                    "Imported %d profiles.",
                    comment: "Toast shown after importing multiple profiles"
                ),
                imported.count
            )
            SettingsToastCenter.shared.show(
                message,
                systemImage: "checkmark.circle.fill",
                tone: .success,
                duration: 3.5
            )
        }
    }

    private func startNewProfile() {
        guard SettingsModalPresentationPolicy.canPresentLocalModal(
            hasLocalModal: hasActiveModal,
            isBusy: isTransferBusy,
            canPresentSettingsModal: ProfileTransferUI.canPresentSettingsModal
        ) else { return }
        cancelInFlightImport()
        commitActiveRenameIfNeeded()
        newName = defaultNewProfileName()
        newStart = .cloneActive
        activeSheet = .newProfile
    }

    // MARK: - New profile sheet

    private var newProfileSheet: some View {
        NewProfileSheet(
            name: $newName,
            start: $newStart,
            activeProfileName: prefs.activeProfile.name,
            canCreate: !trimmedNewName.isEmpty,
            onCancel: { activeSheet = nil },
            onCreate: createIfValid
        )
    }

    private var trimmedNewName: String {
        newName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func createIfValid() {
        let isMatchingSheetActive: Bool
        if case .newProfile = activeSheet {
            isMatchingSheetActive = true
        } else {
            isMatchingSheetActive = false
        }
        let name = trimmedNewName
        guard SettingsModalPresentationPolicy.canSubmitSheet(
            isMatchingSheetActive: isMatchingSheetActive,
            hasSubmitted: false,
            isValid: !name.isEmpty
        ) else { return }
        activeSheet = nil
        let created: BindingProfile
        switch newStart {
        case .openApps:
            created = prefs.addProfile(name: name, slotSource: .runningDockApps)
        case .blank:
            created = prefs.addProfile(name: name, cloning: nil, slotSource: .usageAndPins)
        case .cloneActive:
            created = prefs.addProfile(name: name, cloning: prefs.activeProfileID)
        }
        (NSApp?.delegate as? AppDelegate)?.noteManualProfileSwitch()
        prefs.switchToProfile(created.id)
    }

    private func defaultNewProfileName() -> String {
        ProfileTransfer.nextDefaultProfileName(existingNames: prefs.profiles.map(\.name)) { index in
            String(
                format: NSLocalizedString("Profile %d", comment: "Default name for a newly created profile"),
                index
            )
        }
    }
}

private enum NewProfileStart: Hashable {
    case openApps
    case blank
    case cloneActive
}

private struct NewProfileSheet: View {
    @Binding var name: String
    @Binding var start: NewProfileStart
    let activeProfileName: String
    let canCreate: Bool
    let onCancel: () -> Void
    let onCreate: () -> Void

    @FocusState private var nameFieldFocused: Bool
    @State private var didSelectInitialName = false
    @State private var didSubmit = false

    private var canSubmitNow: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return SettingsModalPresentationPolicy.canSubmitSheet(
            isMatchingSheetActive: true,
            hasSubmitted: didSubmit,
            isValid: canCreate && !trimmed.isEmpty
        )
    }

    private func submitIfAllowed() {
        guard canSubmitNow else { return }
        didSubmit = true
        onCreate()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HaloSheetHeader("New profile")
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFieldFocused)
                    .onAppear {
                        nameFieldFocused = true
                    }
                    .compatOnChange(of: nameFieldFocused) { focused in
                        guard focused, !didSelectInitialName else { return }
                        didSelectInitialName = true
                        DispatchQueue.main.async {
                            guard nameFieldFocused,
                                  NSApp.keyWindow?.firstResponder is NSTextView
                            else { return }
                            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                        }
                    }
                    .onSubmit {
                        submitIfAllowed()
                    }

                Picker("Start from", selection: $start) {
                    Text("Open apps").tag(NewProfileStart.openApps)
                    Text("Blank").tag(NewProfileStart.blank)
                    Text(String(format: NSLocalizedString("Clone of %@", comment: ""),
                                activeProfileName))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .tag(NewProfileStart.cloneActive)
                }
                .pickerStyle(.radioGroup)
            }
            .padding(18)
            Divider()
            HaloSheetFooter {
                HStack(spacing: 8) {
                    Button("Cancel", action: onCancel)
                        .compatGlassButtonStyle()
                        .keyboardShortcut(nameFieldFocused ? nil : .cancelAction)
                    Button("Create", action: submitIfAllowed)
                        .compatGlassProminentButtonStyle()
                        .keyboardShortcut(nameFieldFocused ? nil : .defaultAction)
                        .disabled(!canSubmitNow)
                }
                .compatGlassEffectContainer(spacing: 8)
            }
        }
        .frame(width: 400)
        .onExitCommand(perform: onCancel)
    }
}

/// Fallback drop delegate on the chip container so dropping or cancelling a
/// dragged profile chip outside an individual chip clears `draggedID` and
/// `dropTargetID` instead of leaving a stuck insertion indicator.
private struct ProfileBarContainerDropDelegate: DropDelegate {
    let canAcceptDrop: Bool
    @Binding var draggedID: UUID?
    @Binding var dropTargetID: UUID?
    @Binding var isPointerOutsideBarDuringDrag: Bool

    func validateDrop(info: DropInfo) -> Bool {
        canAcceptDrop && draggedID != nil
    }

    func dropEntered(info: DropInfo) {
        guard canAcceptDrop, draggedID != nil else { return }
        isPointerOutsideBarDuringDrag = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard canAcceptDrop, draggedID != nil else { return DropProposal(operation: .forbidden) }
        isPointerOutsideBarDuringDrag = false
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        dropTargetID = nil
        guard draggedID != nil else {
            isPointerOutsideBarDuringDrag = false
            return
        }
        if !canAcceptDrop || WheelDragDropPolicy.shouldClearDragOnDropExit(
            pressedMouseButtons: NSEvent.pressedMouseButtons
        ) {
            draggedID = nil
            dropTargetID = nil
            isPointerOutsideBarDuringDrag = false
        } else {
            isPointerOutsideBarDuringDrag = true
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedID = nil
        dropTargetID = nil
        isPointerOutsideBarDuringDrag = false
        return false
    }
}

/// Drop delegate for one chip.
private struct ProfileChipDropDelegate: DropDelegate {
    let targetID: UUID
    let prefs: AppPreferences
    let reduceMotion: Bool
    let canAcceptDrop: Bool
    @Binding var draggedID: UUID?
    @Binding var dropTargetID: UUID?
    @Binding var isPointerOutsideBarDuringDrag: Bool

    func validateDrop(info: DropInfo) -> Bool {
        canAcceptDrop && draggedID != nil
    }

    func dropEntered(info: DropInfo) {
        guard canAcceptDrop, draggedID != nil else { return }
        isPointerOutsideBarDuringDrag = false
        dropTargetID = targetID
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard canAcceptDrop, draggedID != nil else { return DropProposal(operation: .forbidden) }
        isPointerOutsideBarDuringDrag = false
        if dropTargetID != targetID {
            dropTargetID = targetID
        }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTargetID == targetID { dropTargetID = nil }
        guard draggedID != nil else {
            isPointerOutsideBarDuringDrag = false
            return
        }
        if !canAcceptDrop || WheelDragDropPolicy.shouldClearDragOnDropExit(
            pressedMouseButtons: NSEvent.pressedMouseButtons
        ) {
            draggedID = nil
            dropTargetID = nil
            isPointerOutsideBarDuringDrag = false
        } else {
            isPointerOutsideBarDuringDrag = true
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            draggedID = nil
            dropTargetID = nil
            isPointerOutsideBarDuringDrag = false
        }
        guard canAcceptDrop,
              let dragged = draggedID, dragged != targetID,
              let targetIndex = prefs.profiles.firstIndex(where: { $0.id == targetID })
        else { return false }
        if reduceMotion {
            prefs.reorderProfile(dragged, to: targetIndex)
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                prefs.reorderProfile(dragged, to: targetIndex)
            }
        }
        return true
    }
}

/// macOS 26+: circular glass button beside header controls; before (or under Reduce Transparency): bordered/borderless menu button.
private struct ManageMenuStyle: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if !reduceTransparency, #available(macOS 26.0, *) {
            content
                .menuStyle(.button)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .menuIndicator(.hidden)
        } else {
            content.menuStyle(.borderlessButton)
        }
    }
}

/// Shared capsule surface for ProfileBar header pills and scene chips.
/// Keeps default macOS 26+ Liquid Glass and macOS 13–25 material visuals
/// identical while layering a sibling high-contrast backing plate and 1.5pt
/// border when Increase Contrast is enabled (never putting an opaque underlay
/// inside `.glassEffect`), and switching to a crisp opaque adaptive capsule
/// when Reduce Transparency is enabled.
private struct ProfileCapsuleSurface: ViewModifier {
    let fallbackFill: Color
    let glassTint: Color?
    let hcAccentTint: Color?
    let borderColor: Color
    let borderWidth: CGFloat
    let isIncreasedContrast: Bool
    let isDark: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = Capsule(style: .circular)
        let backingColor: Color = isDark ? .black : .white
        let surfaceStyle = OnboardingGeometry.appGlassSurfaceStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        if !surfaceStyle.usesTranslucentGlass {
            let opaqueBase: Color = isDark
                ? (isIncreasedContrast ? Color(white: 0.12) : Color(white: 0.18))
                : Color.white
            let accentOverlay = hcAccentTint ?? glassTint
            let rtBorderColor: Color = (accentOverlay != nil || isIncreasedContrast)
                ? borderColor
                : (isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.20))
            content
                .background {
                    ZStack {
                        shape
                            .fill(opaqueBase.opacity(surfaceStyle.opaqueBackingOpacity))
                            .allowsHitTesting(false)
                        if let accentOverlay {
                            shape
                                .fill(accentOverlay)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .overlay(
                    shape.strokeBorder(rtBorderColor, lineWidth: max(borderWidth, surfaceStyle.borderWidth))
                        .allowsHitTesting(false)
                )
                .contentShape(shape)
        } else if #available(macOS 26.0, *) {
            if isIncreasedContrast {
                content
                    .background {
                        ZStack {
                            shape
                                .fill(backingColor.opacity(isDark ? 0.74 : 0.88))
                                .allowsHitTesting(false)
                            if let hcAccentTint {
                                shape
                                    .fill(hcAccentTint)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                    .glassEffect(.regular.interactive(), in: shape)
                    .overlay(
                        shape.strokeBorder(borderColor, lineWidth: borderWidth)
                            .allowsHitTesting(false)
                    )
                    .contentShape(shape)
            } else {
                // Keep `.glassEffect` tint-free inside `GlassEffectContainer`
                // (`.regular.tint(...)` breaks macOS 26 AppKit off-screen `cacheDisplay`);
                // layer any non-nil `glassTint` between `content` and `.glassEffect`.
                content
                    .background {
                        if let glassTint {
                            shape
                                .fill(glassTint)
                                .allowsHitTesting(false)
                        }
                    }
                    .glassEffect(.regular.interactive(), in: shape)
                    .overlay(
                        shape.strokeBorder(borderColor, lineWidth: borderWidth)
                            .allowsHitTesting(false)
                    )
                    .contentShape(shape)
            }
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(fallbackFill)
                            .allowsHitTesting(false)
                        if isIncreasedContrast {
                            shape
                                .fill(backingColor.opacity(isDark ? 0.74 : 0.88))
                                .allowsHitTesting(false)
                            if let hcAccentTint {
                                shape
                                    .fill(hcAccentTint)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }
                .overlay(
                    shape.strokeBorder(borderColor, lineWidth: borderWidth)
                        .allowsHitTesting(false)
                )
                .contentShape(shape)
        }
    }
}

/// One scene chip: colour dot + name in a crisp Golden Gate capsule.
private struct SceneChip: View {
    enum Insertion { case leading, trailing }

    let name: String
    let dot: Color
    let accent: Color?
    let isActive: Bool
    let insertion: Insertion?

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 8, height: 8)
            Text(name)
                .font(HaloFont.bodyMedium)
                .foregroundStyle(isActive || isIncreasedContrast ? Color.primary : Color.primary.opacity(0.82))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .frame(maxWidth: 176)
        .modifier(ProfileCapsuleSurface(
            fallbackFill: fill,
            glassTint: isActive ? glassTint : nil,
            hcAccentTint: isActive ? activeTintColor.opacity(isDark ? 0.30 : 0.18) : nil,
            borderColor: stroke(isIncreasedContrast: isIncreasedContrast, isDark: isDark),
            borderWidth: isIncreasedContrast ? 1.5 : (isActive ? 1 : 0.75),
            isIncreasedContrast: isIncreasedContrast,
            isDark: isDark
        ))
        .overlay(alignment: insertion == .leading ? .leading : .trailing) { marker }
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isActive)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: hovering)
    }

    private var activeTintColor: Color { accent ?? Color.accentColor }

    private var glassTint: Color { activeTintColor.opacity(0.20) }

    private var fill: Color {
        if isActive { return activeTintColor.opacity(0.14) }
        return hovering ? SettingsLayout.controlHoverFill : SettingsLayout.controlFill
    }

    private func stroke(isIncreasedContrast: Bool, isDark: Bool) -> Color {
        if isActive {
            return isIncreasedContrast ? activeTintColor : activeTintColor.opacity(0.42)
        }
        if isIncreasedContrast {
            return isDark ? Color.white.opacity(0.58) : Color.black.opacity(0.46)
        }
        return SettingsLayout.groupStroke
    }

    @ViewBuilder
    private var marker: some View {
        if let insertion {
            Capsule(style: .circular)
                .fill(Color.accentColor)
                .frame(width: 2.5, height: 22)
                .offset(x: insertion == .leading ? -5.25 : 5.25)
                .allowsHitTesting(false)
        }
    }
}
