import AppKit
import SwiftUI
import UniformTypeIdentifiers
import HaloCore
import HaloUI

/// Shared window-scoped coordinator for `DiagnosticViewerSheet` debug snapshot
/// exports so confirmed writes survive sheet dismissal while Settings remains
/// open, keep busy state live across sheet reopen, and cancel immediately when
/// Settings closes.
@MainActor
private final class DiagnosticSnapshotExportCoordinator: ObservableObject {
    static let shared = DiagnosticSnapshotExportCoordinator()

    @Published private(set) var isExporting = false
    private var task: Task<Void, Never>?
    private var taskID = UUID()
    private var visibleSheetIDs: Set<UUID> = []
    private var confirmingClearUsageSheetIDs: Set<UUID> = []
    private var presentingSavePanelSheetIDs: Set<UUID> = []

    private init() {}

    var isAnySheetVisible: Bool {
        !visibleSheetIDs.isEmpty
    }

    var isAnySheetConfirmingClearUsage: Bool {
        !confirmingClearUsageSheetIDs.isEmpty
    }

    var isAnySheetPresentingSavePanel: Bool {
        !presentingSavePanelSheetIDs.isEmpty
    }

    func sheetDidAppear(id: UUID) {
        visibleSheetIDs.insert(id)
    }

    func sheetDidDisappear(id: UUID) {
        visibleSheetIDs.remove(id)
        confirmingClearUsageSheetIDs.remove(id)
        presentingSavePanelSheetIDs.remove(id)
    }

    func setConfirmingClearUsage(_ confirming: Bool, sheetID: UUID) {
        if confirming {
            confirmingClearUsageSheetIDs.insert(sheetID)
        } else {
            confirmingClearUsageSheetIDs.remove(sheetID)
        }
    }

    func setPresentingSavePanel(_ presenting: Bool, sheetID: UUID) {
        if presenting {
            presentingSavePanelSheetIDs.insert(sheetID)
        } else {
            presentingSavePanelSheetIDs.remove(sheetID)
        }
    }

    func startExport(
        url: URL,
        profiles: [BindingProfile],
        activeProfileID: UUID,
        actions: [String: [HaloAction]],
        settings: SnapshotSettings,
        usageStore: UsageStore,
        now: Date,
        startEpoch: UInt64,
        isWindowOpen: Bool
    ) {
        let toast = SettingsToastCenter.shared
        guard isWindowOpen,
              toast.isHostVisible,
              !isExporting,
              !SettingsDiagnosticsState.shared.isExporting,
              SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                  isWindowOpen: toast.isHostVisible,
                  isTaskCancelled: false,
                  startEpoch: startEpoch,
                  currentEpoch: toast.hostSessionEpoch
              ) else { return }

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

            let worker = Task.detached(priority: .userInitiated) { () throws -> Void in
                try Task.checkCancellation()
                let usageRecords = usageStore.allRecords().filter {
                    !UsageInsights.systemBundleBlocklist.contains(
                        $0.app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                }
                try Task.checkCancellation()
                let snapshot = DebugSessionSnapshot.make(
                    profiles: profiles,
                    activeProfileID: activeProfileID,
                    actions: actions,
                    usageRecords: usageRecords,
                    settings: settings,
                    anonymize: true,
                    now: now
                )
                try Task.checkCancellation()
                let data = try snapshot.encodedJSON()
                try Task.checkCancellation()
                try data.write(to: url, options: .atomic)
            }

            do {
                try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                HaloLog.settings.info("Debug snapshot exported")
                let toast = SettingsToastCenter.shared
                guard SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: self.taskID == currentID,
                    isWindowOpen: toast.isHostVisible,
                    startEpoch: startEpoch,
                    currentEpoch: toast.hostSessionEpoch
                ) else { return }
                if SettingsWindowVisibilityPolicy.shouldRevealExportInFinder(
                    isWindowOpen: toast.isHostVisible,
                    isSheetVisible: self.isAnySheetVisible,
                    isMiniaturized: toast.isHostMiniaturized,
                    isSystemSuspended: toast.isHostSystemSuspended
                ) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } else {
                    let message = String(
                        format: NSLocalizedString(
                            "Exported “%@”.",
                            comment: "Toast shown after exporting a debug snapshot"
                        ),
                        url.lastPathComponent
                    )
                    toast.show(
                        message,
                        systemImage: "checkmark.circle.fill",
                        tone: .success,
                        duration: 3.5
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                let toast = SettingsToastCenter.shared
                guard SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: self.taskID == currentID,
                    isWindowOpen: toast.isHostVisible,
                    startEpoch: startEpoch,
                    currentEpoch: toast.hostSessionEpoch
                ) else { return }
                let nsError = error as NSError
                HaloLog.settings.error(
                    "Failed to export debug snapshot (domain=\(nsError.domain) code=\(nsError.code))"
                )
                self.presentDebugSnapshotError(error)
            }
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

    private func presentDebugSnapshotError(_ error: Error) {
        let toast = SettingsToastCenter.shared
        guard !isAnySheetConfirmingClearUsage,
              ModalAlertPresentationPolicy.shouldPresentModalAlert(
                  isSheetVisible: isAnySheetVisible && toast.isHostVisible,
                  isPresentingSavePanel: isAnySheetPresentingSavePanel,
                  hasActiveModalWindow: NSApp?.modalWindow != nil,
                  isMiniaturized: toast.isHostMiniaturized,
                  isSystemSuspended: toast.isHostSystemSuspended
              ) else {
            if toast.isHostVisible {
                toast.show(
                    NSLocalizedString(
                        "Could not export debug snapshot",
                        comment: "Alert title shown when debug snapshot export fails"
                    ),
                    systemImage: "exclamationmark.triangle.fill",
                    tone: .warning,
                    duration: 4.5
                )
            }
            return
        }
        let alert = NSAlert()
        alert.messageText = NSLocalizedString(
            "Could not export debug snapshot",
            comment: "Alert title shown when debug snapshot export fails"
        )
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
        alert.runModal()
    }
}

/// In-app diagnostic sheet presenting 7-day wheel ranking insights alongside a
/// live-filterable view of Halo's rolling `halo.log`.
struct DiagnosticViewerSheet: View {
    @ObservedObject var prefs: AppPreferences
    var usageStore: UsageStore? = nil
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var diagnosticChromeStyle: DiagnosticChromePolicy.Style {
        DiagnosticChromePolicy.style(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
    }

    enum Tab: String, CaseIterable, Identifiable {
        case insights
        case log

        var id: String { rawValue }
    }

    enum LevelFilter: String, CaseIterable, Identifiable {
        case all
        case infoPlus
        case errorOnly

        var id: String { rawValue }

        var minimumLevel: DiagnosticLogLevel? {
            switch self {
            case .all:       return nil
            case .infoPlus:  return .info
            case .errorOnly: return .error
            }
        }
    }

    @State private var selectedTab: Tab = .insights

    private enum CachedAppName: Sendable, Equatable {
        case resolved(String)
        case missing
    }

    private struct InsightsFingerprint: Equatable {
        let activeProfileID: UUID
        let slotCount: Int
        let frequencyProfile: FrequencyProfile
        let pinnedBundleIDs: [String?]
        let overflowPinnedBundleIDs: [String]
        let spatialMemoryMode: Bool
        let slotSource: ProfileSlotSource
        let identityOverrides: [String: IdentityColor]
    }

    // Insights state
    @State private var report: UsageInsightsReport?
    @State private var runnerUpsExpanded = false
    @State private var confirmingClearUsage = false
    @State private var appNameCache: [String: CachedAppName] = [:]
    @State private var probedIconBundleIDs: Set<String> = []
    @State private var iconCacheVersion: UInt64 = 0
    @State private var cachedRunningDockBundleIDs: [String] = []
    @State private var insightsGeneration: UInt64 = 0
    @State private var insightsTask: Task<Void, Never>?
    @State private var pendingCacheReset = false
    @State private var constellationNodes: [ConstellationNodeInput] = []
    @State private var constellationExpanded = true
    @State private var selectedConstellationBundleID: String?
    @State private var constellationResetToken: UInt64 = 0
    @State private var constellationGeneration: UInt64 = 0
    @State private var constellationColorTask: Task<Void, Never>?
    /// Icon-extracted identity colours, kept across refreshes so stars don't
    /// flash neutral each time the report is rebuilt.
    @State private var extractedColorCache: [String: IdentityColor] = [:]

    // Log viewer state
    @State private var logEntries: [DiagnosticLogEntry] = []
    @State private var logSummary = DiagnosticLogSummary(total: 0, errorCount: 0, infoCount: 0, debugCount: 0)
    @State private var logFileExists = false
    @State private var logRefreshToken = 0
    @State private var logLoadGeneration: UInt64 = 0
    @State private var logLoadTask: Task<Void, Never>?
    @State private var isLoadingLogs = false
    @State private var selectedCategory: String = ""   // "" == All
    @State private var levelFilter: LevelFilter = .all
    @State private var searchText = ""
    @State private var pendingLogSearchFocus = false
    @FocusState private var logSearchFocused: Bool
    @State private var justCopied = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    @ObservedObject private var diagnosticsState = SettingsDiagnosticsState.shared
    @ObservedObject private var snapshotExporter = DiagnosticSnapshotExportCoordinator.shared
    @State private var sheetInstanceID = UUID()
    @State private var exportLogHandle: SettingsDiagnostics.ExportHandle?
    @State private var exportLogTaskID = UUID()
    @State private var isExportingSnapshot = false
    @State private var isPresentingSavePanel = false
    @State private var isSheetVisible = true
    @State private var isHostWindowOpen = true
    @State private var isHostCanLoadLogs = true
    @State private var isHostCanRunInsights = true
    @State private var needsInsightsRefreshOnResume = false
    @State private var needsLogRefreshOnResume = false

    private var isWindowCurrentlyOpen: Bool {
        isWindowOpen && isHostWindowOpen && SettingsToastCenter.shared.isHostVisible
    }

    private var canRunLiveInsights: Bool {
        SettingsWindowVisibilityPolicy.shouldRunDiagnosticInsights(
            isSheetVisible: isSheetVisible,
            isInsightsTabSelected: selectedTab == .insights,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private var canLoadLogs: Bool {
        SettingsWindowVisibilityPolicy.shouldLoadDiagnosticLogs(
            isSheetVisible: isSheetVisible,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private func cancelInFlightInsightsWork() {
        insightsTask?.cancel()
        insightsTask = nil
        insightsGeneration &+= 1
        constellationColorTask?.cancel()
        constellationColorTask = nil
        constellationGeneration &+= 1
    }

    private func cancelInFlightLogLoad() {
        logLoadTask?.cancel()
        logLoadTask = nil
        logLoadGeneration &+= 1
        isLoadingLogs = false
    }

    private var isLogExporting: Bool {
        diagnosticsState.isExporting || exportLogHandle != nil
    }

    private var isSnapshotExporting: Bool {
        snapshotExporter.isExporting || isExportingSnapshot
    }

    private var isExportBusy: Bool {
        DiagnosticExportConcurrencyPolicy.isAnyExportBusy(
            isLogExporting: isLogExporting,
            isSnapshotExporting: isSnapshotExporting
        )
    }

    private var canPerformDiagnosticForegroundSideEffectLive: Bool {
        DiagnosticSheetInteractionPolicy.canPerformForegroundSideEffect(
            canHostPerformSideEffect: SettingsWindowVisibilityPolicy.canPerformDiagnosticForegroundSideEffect(
                isWindowOpen: isWindowCurrentlyOpen,
                isSheetVisible: isSheetVisible,
                isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
                isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended,
                hasActiveModalWindow: NSApp?.modalWindow != nil,
                isPresentingSavePanel: isPresentingSavePanel
            ),
            isConfirmingClearUsage: confirmingClearUsage
        )
    }

    private var canPerformDiagnosticForegroundSideEffectForUI: Bool {
        DiagnosticSheetInteractionPolicy.canPerformForegroundSideEffect(
            canHostPerformSideEffect: SettingsWindowVisibilityPolicy.canPerformDiagnosticForegroundSideEffect(
                isWindowOpen: isWindowOpen && isHostWindowOpen,
                isSheetVisible: isSheetVisible,
                isMiniaturized: isWindowMiniaturized,
                isSystemSuspended: isSystemSuspended,
                hasActiveModalWindow: false,
                isPresentingSavePanel: isPresentingSavePanel
            ),
            isConfirmingClearUsage: confirmingClearUsage
        )
    }

    private var canInitiateFullLogExportForUI: Bool {
        DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
            isWindowOpen: isWindowOpen && isHostWindowOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            hasActiveModalWindow: false,
            isPresentingSavePanel: isPresentingSavePanel,
            isLogExporting: isLogExporting,
            isSnapshotExporting: isSnapshotExporting,
            isConfirmingClearUsage: confirmingClearUsage
        )
    }

    private var canInitiateSnapshotExportForUI: Bool {
        DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
            isWindowOpen: isWindowOpen && isHostWindowOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            hasActiveModalWindow: false,
            isPresentingSavePanel: isPresentingSavePanel,
            isLogExporting: isLogExporting,
            isSnapshotExporting: isSnapshotExporting,
            isConfirmingClearUsage: confirmingClearUsage
        )
    }

    private var canInitiateClearUsageForUI: Bool {
        DiagnosticSheetInteractionPolicy.canInitiateClearUsage(
            isWindowOpen: isWindowCurrentlyOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
            isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended,
            hasActiveModalWindow: false,
            isPresentingSavePanel: isPresentingSavePanel,
            isExportBusy: isExportBusy,
            isConfirmingClearUsage: confirmingClearUsage
        )
    }

    private var canInitiateClearUsageLive: Bool {
        DiagnosticSheetInteractionPolicy.canInitiateClearUsage(
            isWindowOpen: isWindowCurrentlyOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
            isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isPresentingSavePanel: isPresentingSavePanel,
            isExportBusy: isExportBusy,
            isConfirmingClearUsage: confirmingClearUsage
        )
    }

    private var canDismissDiagnosticsSheet: Bool {
        DiagnosticSheetInteractionPolicy.canDismissSheet(
            isPresentingSavePanel: isPresentingSavePanel,
            isConfirmingClearUsage: confirmingClearUsage
        )
    }

    private var canHandleDiagnosticsKeyboardShortcut: Bool {
        DiagnosticSheetInteractionPolicy.canHandleKeyboardShortcut(
            isPresentingSavePanel: isPresentingSavePanel,
            isConfirmingClearUsage: confirmingClearUsage
        )
    }

    private var canInteractWithSheetControls: Bool {
        DiagnosticSheetInteractionPolicy.canInteractWithSheetControls(
            isPresentingSavePanel: isPresentingSavePanel,
            isConfirmingClearUsage: confirmingClearUsage
        )
    }

    private var canToggleConstellationPinForUI: Bool {
        DiagnosticSheetInteractionPolicy.canToggleConstellationPin(
            slotSource: prefs.slotSource,
            canPerformForegroundSideEffect: canPerformDiagnosticForegroundSideEffectForUI,
            isPresentingSavePanel: isPresentingSavePanel,
            isConfirmingClearUsage: confirmingClearUsage
        )
    }

    private var canToggleConstellationPinLive: Bool {
        DiagnosticSheetInteractionPolicy.canToggleConstellationPin(
            slotSource: prefs.slotSource,
            canPerformForegroundSideEffect: canPerformDiagnosticForegroundSideEffectLive,
            isPresentingSavePanel: isPresentingSavePanel,
            isConfirmingClearUsage: confirmingClearUsage
        )
    }

    private func cancelInFlightExports() {
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: exportLogTaskID)
        let logHandle = exportLogHandle
        exportLogHandle = nil
        exportLogTaskID = UUID()
        logHandle?.cancel()
        snapshotExporter.cancel()
        isExportingSnapshot = false
    }

    private static let tailLimit = 500

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private var insightsFingerprint: InsightsFingerprint {
        InsightsFingerprint(
            activeProfileID: prefs.activeProfileID,
            slotCount: prefs.slotCount,
            frequencyProfile: prefs.frequencyProfile,
            pinnedBundleIDs: prefs.pinnedBundleIDs,
            overflowPinnedBundleIDs: prefs.activeProfile.overflowPinnedBundleIDs,
            spatialMemoryMode: prefs.spatialMemoryMode,
            slotSource: prefs.slotSource,
            identityOverrides: prefs.activeProfile.identityOverrides
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            Group {
                switch selectedTab {
                case .insights:
                    insightsView
                case .log:
                    logView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 620, idealWidth: 700, minHeight: 460, idealHeight: 540)
        .background {
            ZStack {
                Button(action: {
                    focusLogSearch()
                }) {
                    Color.clear.frame(width: 1, height: 1)
                }
                .keyboardShortcut(canHandleDiagnosticsKeyboardShortcut ? KeyboardShortcut("f", modifiers: .command) : nil)
                .buttonStyle(.plain)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                Button(action: {
                    toggleSelectedConstellationPin()
                }) {
                    Color.clear.frame(width: 1, height: 1)
                }
                .keyboardShortcut(canToggleSelectedConstellationPin ? KeyboardShortcut("p", modifiers: .command) : nil)
                .buttonStyle(.plain)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                Button(action: {
                    handleEscape()
                }) {
                    Color.clear.frame(width: 1, height: 1)
                }
                .keyboardShortcut((!canHandleDiagnosticsKeyboardShortcut || logSearchFocused) ? nil : .cancelAction)
                .buttonStyle(.plain)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .interactiveDismissDisabled(!canDismissDiagnosticsSheet)
        .onExitCommand(perform: handleEscape)
        .onAppear {
            isSheetVisible = true
            snapshotExporter.sheetDidAppear(id: sheetInstanceID)
            isHostWindowOpen = isWindowOpen
            isHostCanLoadLogs = canLoadLogs
            isHostCanRunInsights = canRunLiveInsights
            if canRunLiveInsights {
                refreshInsights()
            } else if isWindowOpen {
                needsInsightsRefreshOnResume = true
            }
            if selectedTab == .log {
                refreshLogs()
            }
        }
        .onDisappear {
            isSheetVisible = false
            snapshotExporter.sheetDidDisappear(id: sheetInstanceID)
            isHostCanLoadLogs = false
            isHostCanRunInsights = false
            confirmingClearUsage = false
            needsInsightsRefreshOnResume = false
            needsLogRefreshOnResume = false
            pendingLogSearchFocus = false
            pendingCacheReset = false
            cancelInFlightInsightsWork()
            cancelInFlightLogLoad()
            copyFeedbackTask?.cancel()
            copyFeedbackTask = nil
            isHostWindowOpen = SettingsToastCenter.shared.isHostVisible
            if SettingsWindowVisibilityPolicy.shouldCancelExportOnSheetDisappear(
                isWindowOpen: isWindowCurrentlyOpen
            ) {
                cancelInFlightExports()
            }
        }
        .compatOnChange(of: isWindowOpen) { open in
            isHostWindowOpen = open
            isHostCanLoadLogs = canLoadLogs
            isHostCanRunInsights = canRunLiveInsights
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                isHostCanLoadLogs = false
                isHostCanRunInsights = false
                confirmingClearUsage = false
                needsInsightsRefreshOnResume = false
                needsLogRefreshOnResume = false
                cancelInFlightInsightsWork()
                cancelInFlightLogLoad()
                cancelInFlightExports()
            }
        }
        .compatOnChange(of: canRunLiveInsights) { canRun in
            isHostCanRunInsights = canRun
            if !canRun {
                let hadInFlightInsights = insightsTask != nil || constellationColorTask != nil
                if isSheetVisible && isWindowOpen {
                    if report == nil || hadInFlightInsights {
                        needsInsightsRefreshOnResume = true
                    }
                } else {
                    needsInsightsRefreshOnResume = false
                }
                cancelInFlightInsightsWork()
            } else if report == nil || needsInsightsRefreshOnResume {
                needsInsightsRefreshOnResume = false
                refreshInsights()
            }
        }
        .compatOnChange(of: canLoadLogs) { canLoad in
            isHostCanLoadLogs = canLoad
            if !canLoad {
                if isSheetVisible && isWindowOpen && selectedTab == .log {
                    if logLoadTask != nil || logEntries.isEmpty {
                        needsLogRefreshOnResume = true
                    }
                } else {
                    needsLogRefreshOnResume = false
                }
                cancelInFlightLogLoad()
            } else if selectedTab == .log && needsLogRefreshOnResume {
                needsLogRefreshOnResume = false
                refreshLogs()
            }
        }
        .compatOnChange(of: selectedTab) { tab in
            if tab == .log {
                selectedConstellationBundleID = nil
                refreshLogs()
            } else {
                needsLogRefreshOnResume = false
                cancelInFlightLogLoad()
            }
        }
        .compatOnChange(of: confirmingClearUsage) { confirming in
            snapshotExporter.setConfirmingClearUsage(confirming, sheetID: sheetInstanceID)
            if confirming {
                pendingLogSearchFocus = false
                logSearchFocused = false
            }
        }
        .compatOnChange(of: isPresentingSavePanel) { presenting in
            snapshotExporter.setPresentingSavePanel(presenting, sheetID: sheetInstanceID)
            if presenting {
                pendingLogSearchFocus = false
                logSearchFocused = false
            }
        }
        .compatOnChange(of: constellationExpanded) { expanded in
            if !expanded {
                selectedConstellationBundleID = nil
            }
        }
        .compatOnChange(of: insightsFingerprint) { _ in
            guard canRunLiveInsights else {
                if isSheetVisible && isWindowOpen {
                    needsInsightsRefreshOnResume = true
                }
                return
            }
            refreshInsights()
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.runningDockAppsDidChangeNotification)) { _ in
            guard prefs.slotSource == .runningDockApps else { return }
            guard canRunLiveInsights else {
                if isSheetVisible && isWindowOpen {
                    needsInsightsRefreshOnResume = true
                }
                return
            }
            refreshInsights()
        }
        .alert("Clear 7-day usage history?", isPresented: $confirmingClearUsage) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) {
                clearUsageHistory()
            }
        } message: {
            Text("This removes all recorded app activations from the last 7 days on this Mac. Pinned apps and profiles are not affected.")
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HaloSheetHeader("Diagnostics & Insights") {
            EmptyView()
        } trailing: {
            HStack(spacing: 12) {
                Picker("", selection: Binding(
                    get: { selectedTab },
                    set: { next in
                        guard canInteractWithSheetControls else { return }
                        selectedTab = next
                    }
                )) {
                    Text("Ranking Insights").tag(Tab.insights)
                    Text("Activity Log").tag(Tab.log)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
                .disabled(!canInteractWithSheetControls)

                HStack(spacing: 8) {
                    Button {
                        exportDebugSnapshot()
                    } label: {
                        Label("Export Debug Snapshot…", systemImage: "square.and.arrow.up")
                            .labelStyle(.iconOnly)
                    }
                    .compatGlassButtonStyle()
                    .disabled(!canInitiateSnapshotExportForUI)
                    .help(Text("Export Debug Snapshot…"))
                    .accessibilityLabel(Text("Export Debug Snapshot…"))

                    Button("Done") {
                        guard canDismissDiagnosticsSheet else { return }
                        dismiss()
                    }
                    .compatGlassButtonStyle()
                    .disabled(!canDismissDiagnosticsSheet)
                }
                .compatGlassEffectContainer(spacing: 8)
            }
        }
    }

    // MARK: - Ranking Insights tab

    @ViewBuilder
    private var insightsView: some View {
        if let current = report {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    insightsSummaryCard(current)

                    if current.trackedAppCount == 0 {
                        emptyUsageBanner
                    } else if !constellationNodes.isEmpty {
                        constellationSection
                    }

                    slotsSection(current)

                    if !current.runnerUps.isEmpty {
                        runnerUpsSection(current)
                    }
                }
                .padding(16)
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func insightsSummaryCard(_ report: UsageInsightsReport) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                activeSceneSummaryColumn(enforceMinNameWidth: true)

                Divider().frame(height: 28)

                rankingSummaryColumn(report)

                Spacer(minLength: 8)

                metricBadge(
                    title: "7-Day Activations",
                    value: "\(report.totalActivations7d)",
                    alignment: .trailing
                )

                metricBadge(
                    title: "Tracked Apps",
                    value: "\(report.trackedAppCount)",
                    alignment: .trailing
                )

                summaryActionButtons(report)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    activeSceneSummaryColumn(enforceMinNameWidth: false)

                    Divider().frame(height: 28)

                    rankingSummaryColumn(report)

                    Spacer(minLength: 8)

                    summaryActionButtons(report)
                }

                Divider()

                HStack(spacing: 20) {
                    metricBadge(
                        title: "7-Day Activations",
                        value: "\(report.totalActivations7d)",
                        alignment: .leading
                    )

                    metricBadge(
                        title: "Tracked Apps",
                        value: "\(report.trackedAppCount)",
                        alignment: .leading
                    )

                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .settingsCardSurface(cornerRadius: SettingsRadius.secondaryCard)
    }

    private func activeSceneSummaryColumn(enforceMinNameWidth: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Active scene")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            HStack(spacing: 6) {
                if let tint = prefs.activeProfile.tint {
                    Circle()
                        .fill(tint.swiftUIColor)
                        .frame(width: 8, height: 8)
                }
                if enforceMinNameWidth {
                    Text(prefs.activeProfile.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(
                            minWidth: DiagnosticSummaryLayoutPolicy.singleRowSummaryMinSceneNameWidth,
                            alignment: .leading
                        )
                } else {
                    Text(prefs.activeProfile.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }

    private func rankingSummaryColumn(_ report: UsageInsightsReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Ranking")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            HStack(spacing: 6) {
                if prefs.activeProfile.isSpatialMemoryActive {
                    modeBadge("Spatial memory mode")
                } else if prefs.slotSource == .runningDockApps {
                    modeBadge("Open apps")
                } else {
                    Text(frequencyLabel(report.frequencyProfile))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                    Text(quotaSummary(for: report))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }

    private func summaryActionButtons(_ report: UsageInsightsReport) -> some View {
        HStack(spacing: 8) {
            Button {
                guard canInteractWithSheetControls else { return }
                refreshInsights(resetNameCache: true)
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .compatGlassButtonStyle()
            .controlSize(.small)
            .disabled(!canInteractWithSheetControls)
            .help("Refresh")
            .accessibilityLabel(Text("Refresh"))

            if report.trackedAppCount > 0 {
                Button {
                    guard canInitiateClearUsageLive else { return }
                    confirmingClearUsage = true
                } label: {
                    Image(systemName: "trash")
                }
                .compatGlassButtonStyle()
                .controlSize(.small)
                .disabled(!canInitiateClearUsageForUI)
                .help("Clear 7-day usage…")
                .accessibilityLabel(Text("Clear 7-day usage…"))
            }
        }
        .compatGlassEffectContainer(spacing: 8)
        .fixedSize()
    }

    private func modeBadge(_ title: LocalizedStringKey) -> some View {
        let chrome = diagnosticChromeStyle
        return Text(title)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(colorSchemeContrast == .increased ? .primary : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background {
                if chrome.neutralCapsuleUsesOpaqueBase {
                    ZStack {
                        Capsule()
                            .fill(Color(.sRGB, white: chrome.opaqueBaseWhite, opacity: 1.0))
                        Capsule()
                            .fill(Color.primary.opacity(chrome.neutralCapsuleFillOpacity))
                    }
                } else {
                    Capsule()
                        .fill(Color.primary.opacity(chrome.neutralCapsuleFillOpacity))
                }
            }
            .overlay {
                if chrome.neutralCapsuleBorderWidth > 0 {
                    Capsule()
                        .strokeBorder(
                            (colorScheme == .dark ? Color.white : Color.black)
                                .opacity(chrome.neutralCapsuleBorderOpacity),
                            lineWidth: chrome.neutralCapsuleBorderWidth
                        )
                }
            }
            .lineLimit(1)
            .fixedSize()
    }

    private func metricBadge(
        title: LocalizedStringKey,
        value: String,
        alignment: HorizontalAlignment = .trailing
    ) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            Text(value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    private var emptyUsageBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "chart.bar.xaxis")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("No usage recorded in the last 7 days yet.")
                    .font(.system(size: 12, weight: .medium))
                Text("Switch between apps while Halo is running to populate frequency and recency rankings.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .settingsCardSurface(cornerRadius: SettingsRadius.control)
    }

    private var activePinnedBundleIDs: Set<String> {
        let profile = prefs.activeProfile
        var ids = Set(
            profile.pinnedBundleIDs
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        ids.formUnion(
            profile.overflowPinnedBundleIDs
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        return ids
    }

    private var constellationSection: some View {
        DisclosureGroup(isExpanded: Binding(
            get: { constellationExpanded },
            set: { next in
                guard canInteractWithSheetControls else { return }
                constellationExpanded = next
            }
        )) {
            AppConstellationView(
                nodes: constellationNodes,
                canTogglePin: canToggleConstellationPinForUI,
                pinnedBundleIDs: activePinnedBundleIDs,
                onTogglePin: { bundleID in
                    guard canToggleConstellationPinLive else { return }
                    prefs.togglePinInActiveProfile(bundleID: bundleID)
                },
                onSelectionChange: { bundleID in
                    guard bundleID == nil || canInteractWithSheetControls else { return }
                    selectedConstellationBundleID = bundleID
                },
                clearSelectionToken: constellationResetToken,
                isPrefetchEnabled: canRunLiveInsights,
                isInteractive: canInteractWithSheetControls
            )
            .frame(height: 210)
            .padding(.top, 6)
        } label: {
            HStack(spacing: 8) {
                Text("App Constellation")
                    .font(.system(size: 12, weight: .semibold))
                Text("7-day usage around your wheel")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .disabled(!canInteractWithSheetControls)
    }

    private func slotsSection(_ report: UsageInsightsReport) -> some View {
        let slotCountText = report.slots.count < report.slotCount
            ? "\(report.slots.count) / \(report.slotCount)"
            : "\(report.slots.count)"

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Wheel Slots")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: slotCountText)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            VStack(spacing: 0) {
                ForEach(Array(report.slots.enumerated()), id: \.element.id) { idx, slot in
                    slotRow(slot, referenceDate: report.generatedAt)
                    if idx < report.slots.count - 1 {
                        SettingsRowDivider(inset: 42)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: SettingsRadius.secondaryCard, style: .continuous))
            .settingsCardSurface()
        }
    }

    private func slotRow(_ slot: SlotExplanation, referenceDate: Date) -> some View {
        HStack(spacing: 10) {
            Text("\(slot.slotIndex + 1)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 22, alignment: .trailing)

            appIconView(bundleID: slot.bundleID, size: 22)

            VStack(alignment: .leading, spacing: 1) {
                if let bundleID = slot.bundleID {
                    Text(displayName(for: bundleID, fallback: slot.appName))
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Text(bundleID)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                } else {
                    Text("Empty slot")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)

            sourceBadge(slot.source)

            activationBar(score: slot.normalizedScore, color: sourceColor(slot.source))
                .frame(width: 84, height: 6)

            Text(slot.activations7d > 0 ? "\(slot.activations7d)" : "—")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(slot.activations7d > 0 ? .primary : .tertiary)
                .frame(width: 34, alignment: .trailing)

            Text(relativeTime(for: slot.lastUsed, relativeTo: referenceDate))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private func runnerUpsSection(_ report: UsageInsightsReport) -> some View {
        DisclosureGroup(isExpanded: Binding(
            get: { runnerUpsExpanded },
            set: { next in
                guard canInteractWithSheetControls else { return }
                runnerUpsExpanded = next
            }
        )) {
            VStack(spacing: 0) {
                ForEach(Array(report.runnerUps.enumerated()), id: \.element.id) { idx, app in
                    runnerUpRow(rank: idx + 1, app: app, referenceDate: report.generatedAt)
                    if idx < report.runnerUps.count - 1 {
                        SettingsRowDivider(inset: 40)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: SettingsRadius.secondaryCard, style: .continuous))
            .settingsCardSurface()
            .padding(.top, 6)
        } label: {
            HStack(spacing: 8) {
                Text("Runner-ups")
                    .font(.system(size: 12, weight: .semibold))
                let chrome = diagnosticChromeStyle
                Text("\(report.runnerUps.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background {
                        if chrome.neutralCapsuleUsesOpaqueBase {
                            ZStack {
                                Capsule()
                                    .fill(Color(.sRGB, white: chrome.opaqueBaseWhite, opacity: 1.0))
                                Capsule()
                                    .fill(Color.primary.opacity(chrome.neutralCapsuleFillOpacity))
                            }
                        } else {
                            Capsule()
                                .fill(Color.primary.opacity(chrome.neutralCapsuleFillOpacity))
                        }
                    }
                    .overlay {
                        if chrome.neutralCapsuleBorderWidth > 0 {
                            Capsule()
                                .strokeBorder(
                                    (colorScheme == .dark ? Color.white : Color.black)
                                        .opacity(chrome.neutralCapsuleBorderOpacity),
                                    lineWidth: chrome.neutralCapsuleBorderWidth
                                )
                        }
                    }
                Text("Next in line from the 7-day window")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .disabled(!canInteractWithSheetControls)
    }

    private func runnerUpRow(rank: Int, app: AppUsageSummary, referenceDate: Date) -> some View {
        HStack(spacing: 10) {
            Text("#\(rank)")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 22, alignment: .trailing)

            appIconView(bundleID: app.bundleID, size: 18)

            Text(displayName(for: app.bundleID, fallback: app.appName))
                .font(.system(size: 12))
                .lineLimit(1)
                .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)

            activationBar(score: app.normalizedScore, color: .secondary)
                .frame(width: 84, height: 5)

            Text("\(app.activations7d)")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)

            Text(relativeTime(for: app.lastUsed, relativeTo: referenceDate))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .frame(width: 72, alignment: .trailing)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func appIconView(bundleID: String?, size: CGFloat) -> some View {
        let _ = iconCacheVersion
        Group {
            if let bundleID, let icon = AppIconResolver.cachedIcon(for: bundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    Image(systemName: bundleID == nil ? "plus" : "app")
                        .font(.system(size: size * 0.45))
                        .foregroundStyle(.tertiary)
                }
                .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }

    private func sourceBadge(_ source: SlotSource) -> some View {
        let color = sourceColor(source)
        let isIncreasedContrast = colorSchemeContrast == .increased
        let chrome = diagnosticChromeStyle
        let inkColor: Color = source == .empty
            ? (isIncreasedContrast ? .primary : .secondary)
            : color
        let overlayOpacity: Double = source == .empty
            ? (chrome.tintedBadgeUsesOpaqueBase || isIncreasedContrast ? 0.12 : 0.10)
            : chrome.tintedBadgeOverlayOpacity
        return Text(sourceLabel(source))
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(inkColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .frame(minWidth: 54)
            .background {
                if chrome.tintedBadgeUsesOpaqueBase {
                    ZStack {
                        Capsule()
                            .fill(Color(.sRGB, white: chrome.opaqueBaseWhite, opacity: 1.0))
                        Capsule()
                            .fill(color.opacity(overlayOpacity))
                    }
                } else {
                    Capsule()
                        .fill(color.opacity(overlayOpacity))
                }
            }
            .overlay {
                if chrome.tintedBadgeBorderWidth > 0 {
                    Capsule()
                        .strokeBorder(
                            inkColor.opacity(chrome.tintedBadgeBorderOpacity),
                            lineWidth: chrome.tintedBadgeBorderWidth
                        )
                }
            }
    }

    private func activationBar(score: Double, color: Color) -> some View {
        let clamped = max(0, min(1, score))
        let chrome = diagnosticChromeStyle
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                if chrome.neutralCapsuleUsesOpaqueBase {
                    Capsule()
                        .fill(Color(.sRGB, white: chrome.opaqueBaseWhite, opacity: 1.0))
                }
                Capsule()
                    .fill(Color.primary.opacity(chrome.activationTrackOpacity))
                if clamped > 0 {
                    Capsule()
                        .fill(color.opacity(chrome.activationBarOpacity))
                        .frame(width: max(4, proxy.size.width * clamped))
                }
                if chrome.activationTrackBorderWidth > 0 {
                    Capsule()
                        .strokeBorder(
                            (colorScheme == .dark ? Color.white : Color.black)
                                .opacity(chrome.activationTrackBorderOpacity),
                            lineWidth: chrome.activationTrackBorderWidth
                        )
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func sourceColor(_ source: SlotSource) -> Color {
        let isDark = colorScheme == .dark
        let isHighContrast = colorSchemeContrast == .increased
        switch source {
        case .pinned:
            return .accentColor
        case .mfu:
            switch (isDark, isHighContrast) {
            case (false, false): return Color(.sRGB, red: 0.46, green: 0.18, blue: 0.72, opacity: 1.0)
            case (false, true):  return Color(.sRGB, red: 0.36, green: 0.10, blue: 0.58, opacity: 1.0)
            case (true, false):  return Color(.sRGB, red: 0.78, green: 0.58, blue: 1.00, opacity: 1.0)
            case (true, true):   return Color(.sRGB, red: 0.86, green: 0.72, blue: 1.00, opacity: 1.0)
            }
        case .mru:
            switch (isDark, isHighContrast) {
            case (false, false): return Color(.sRGB, red: 0.00, green: 0.40, blue: 0.45, opacity: 1.0)
            case (false, true):  return Color(.sRGB, red: 0.00, green: 0.32, blue: 0.37, opacity: 1.0)
            case (true, false):  return Color(.sRGB, red: 0.32, green: 0.84, blue: 0.88, opacity: 1.0)
            case (true, true):   return Color(.sRGB, red: 0.48, green: 0.92, blue: 0.95, opacity: 1.0)
            }
        case .openApp:
            return SettingsLayout.successInk
        case .empty:
            return .secondary
        }
    }

    private func sourceLabel(_ source: SlotSource) -> LocalizedStringKey {
        switch source {
        case .pinned:  return "Pinned"
        case .mfu:     return "MFU"
        case .mru:     return "MRU"
        case .openApp: return "Open"
        case .empty:   return "Empty"
        }
    }

    private func frequencyLabel(_ profile: FrequencyProfile) -> LocalizedStringKey {
        switch profile {
        case .mfuOnly:  return "MFU"
        case .balanced: return "Balanced"
        case .mruOnly:  return "MRU"
        }
    }

    private func quotaSummary(for report: UsageInsightsReport) -> String {
        let quotas = report.effectiveAutoQuotas
        let autoSlots = quotas.mfu + quotas.mru
        guard !report.allSlotsPinned, autoSlots > 0 else {
            return NSLocalizedString("All slots pinned", comment: "Insights quota summary")
        }
        switch report.frequencyProfile {
        case .balanced:
            return String(
                format: NSLocalizedString("%d MFU · %d MRU auto slots", comment: "Insights balanced quota"),
                quotas.mfu,
                quotas.mru
            )
        case .mfuOnly:
            return String(
                format: NSLocalizedString("%d MFU auto slots", comment: "Insights MFU quota"),
                quotas.mfu
            )
        case .mruOnly:
            return String(
                format: NSLocalizedString("%d MRU auto slots", comment: "Insights MRU quota"),
                quotas.mru
            )
        }
    }

    private func relativeTime(for date: Date?, relativeTo now: Date) -> String {
        guard let date else {
            return NSLocalizedString("No activity", comment: "Empty relative timestamp")
        }
        return Self.relativeFormatter.localizedString(for: date, relativeTo: now)
    }

    // MARK: - Activity Log tab

    private var filteredLogEntries: [DiagnosticLogEntry] {
        DiagnosticLogParser.filter(
            logEntries,
            category: selectedCategory.isEmpty ? nil : selectedCategory,
            minimumLevel: levelFilter.minimumLevel,
            searchText: searchText
        )
    }

    private var availableCategories: [String] {
        DiagnosticLogParser.categories(in: logEntries)
    }

    private var hasActiveLogFilters: Bool {
        !selectedCategory.isEmpty || levelFilter != .all || !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var logView: some View {
        let filtered = filteredLogEntries
        return VStack(spacing: 0) {
            logFilterBar
            Divider()
            logContent(filtered)
            Divider()
            logFooterBar(filtered: filtered)
        }
    }

    private var logFilterBar: some View {
        HStack(spacing: 10) {
            Picker("Category", selection: Binding(
                get: { selectedCategory },
                set: { next in
                    guard canInteractWithSheetControls else { return }
                    selectedCategory = next
                }
            )) {
                Text("All").tag("")
                Divider()
                ForEach(availableCategories, id: \.self) { cat in
                    Text(cat).tag(cat)
                }
            }
            .labelsHidden()
            .frame(width: 132)
            .disabled(!canInteractWithSheetControls)

            Picker("Level", selection: Binding(
                get: { levelFilter },
                set: { next in
                    guard canInteractWithSheetControls else { return }
                    levelFilter = next
                }
            )) {
                Text("All").tag(LevelFilter.all)
                Text("INFO+").tag(LevelFilter.infoPlus)
                Text("ERROR").tag(LevelFilter.errorOnly)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 168)
            .disabled(!canInteractWithSheetControls)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Filter log messages…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .disabled(!canInteractWithSheetControls)
                    .focused($logSearchFocused)
                    .onAppear {
                        if pendingLogSearchFocus {
                            pendingLogSearchFocus = false
                            DispatchQueue.main.async {
                                guard DiagnosticSheetInteractionPolicy.shouldApplyDeferredLogSearchFocus(
                                    isLogTabSelected: selectedTab == .log,
                                    isSheetVisible: isSheetVisible,
                                    isWindowOpen: isWindowCurrentlyOpen,
                                    isPresentingSavePanel: isPresentingSavePanel,
                                    isConfirmingClearUsage: confirmingClearUsage
                                ), canPerformDiagnosticForegroundSideEffectLive else { return }
                                logSearchFocused = true
                            }
                        }
                    }
                if !searchText.isEmpty {
                    Button {
                        guard canInteractWithSheetControls else { return }
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canInteractWithSheetControls)
                    .help("Clear search")
                    .accessibilityLabel(Text("Clear search"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(logSearchFieldFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        logSearchFieldStroke,
                        lineWidth: diagnosticChromeStyle.searchFieldBorderWidth
                    )
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func logContent(_ filtered: [DiagnosticLogEntry]) -> some View {
        if isLoadingLogs && logEntries.isEmpty {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filtered.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(logEntries.isEmpty ? "No log entries yet." : "No matching log entries.")
                    .font(.system(size: 13, weight: .medium))
                if !logEntries.isEmpty && hasActiveLogFilters {
                    Text("Try clearing your category, level, or search filters.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Button("Reset filters") {
                        guard canInteractWithSheetControls else { return }
                        selectedCategory = ""
                        levelFilter = .all
                        searchText = ""
                    }
                    .compatGlassButtonStyle()
                    .controlSize(.small)
                    .disabled(!canInteractWithSheetControls)
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filtered) { entry in
                            logRow(entry)
                                .id(entry.id)
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .textSelection(.enabled)
                }
                .background(Color(nsColor: .textBackgroundColor).opacity(diagnosticChromeStyle.logCanvasOpacity))
                .onAppear {
                    if let lastID = filtered.last?.id {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
                .compatOnChange(of: logRefreshToken) { _ in
                    if let lastID = filtered.last?.id {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func logRow(_ entry: DiagnosticLogEntry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(formattedTimestamp(entry))
                .foregroundStyle(.tertiary)
                .frame(width: 86, alignment: .leading)
                .lineLimit(1)

            Text(entry.level.label)
                .fontWeight(.semibold)
                .foregroundStyle(levelColor(entry.level))
                .frame(width: 44, alignment: .leading)
                .lineLimit(1)

            if !entry.category.isEmpty {
                Text("[\(entry.category)]")
                    .foregroundStyle(.secondary)
                    .frame(width: 92, alignment: .leading)
                    .lineLimit(1)
            }

            Text(entry.message)
                .foregroundStyle(entry.level == .error ? errorBadgeInk(isActive: false) : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background {
            if entry.level == .error {
                let chrome = diagnosticChromeStyle
                if chrome.errorRowUsesOpaqueBase {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.red.opacity(chrome.errorRowTintOpacity))
                    }
                } else {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.red.opacity(chrome.errorRowTintOpacity))
                }
            }
        }
        .overlay {
            let chrome = diagnosticChromeStyle
            if entry.level == .error && chrome.errorRowBorderWidth > 0 {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(
                        errorBadgeInk(isActive: false).opacity(chrome.errorRowBorderOpacity),
                        lineWidth: chrome.errorRowBorderWidth
                    )
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func logFooterBar(filtered: [DiagnosticLogEntry]) -> some View {
        let logFileURL = HaloLog.logFileURL

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                logFooterMetadata(filtered: filtered, logFileURL: logFileURL)
                Spacer(minLength: 8)
                logFooterActionButtons(filtered: filtered)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    logFooterMetadata(filtered: filtered, logFileURL: logFileURL)
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    logFooterActionButtons(filtered: filtered)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func logFooterMetadata(filtered: [DiagnosticLogEntry], logFileURL: URL) -> some View {
        Text(logCountSummary(shown: filtered.count, total: logEntries.count))
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()

        if logSummary.errorCount > 0 {
            let isErrorFilterActive = levelFilter == .errorOnly
            let actionHint = isErrorFilterActive
                ? NSLocalizedString("Show all log levels", comment: "Error count badge tooltip when active")
                : NSLocalizedString("Filter errors only", comment: "Error count badge tooltip when inactive")
            let chrome = diagnosticChromeStyle
            Button {
                guard canInteractWithSheetControls else { return }
                levelFilter = isErrorFilterActive ? .all : .errorOnly
            } label: {
                Text(errorCountLabel(logSummary.errorCount))
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(errorBadgeInk(isActive: isErrorFilterActive))
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background {
                        if !isErrorFilterActive && chrome.tintedBadgeUsesOpaqueBase {
                            ZStack {
                                Capsule()
                                    .fill(Color(.sRGB, white: chrome.opaqueBaseWhite, opacity: 1.0))
                                Capsule()
                                    .fill(errorBadgeFill(isActive: false))
                            }
                        } else {
                            Capsule()
                                .fill(errorBadgeFill(isActive: isErrorFilterActive))
                        }
                    }
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                errorBadgeStroke(isActive: isErrorFilterActive),
                                lineWidth: chrome.tintedBadgeBorderWidth > 0
                                    ? chrome.tintedBadgeBorderWidth
                                    : 0.75
                            )
                    )
                    .fixedSize()
            }
            .buttonStyle(.plain)
            .disabled(!canInteractWithSheetControls)
            .help(actionHint)
            .accessibilityHint(Text(actionHint))
            .accessibilityAddTraits(isErrorFilterActive ? .isSelected : [])
            .fixedSize()
        }

        Text("·")
            .foregroundStyle(.tertiary)
            .fixedSize()

        Button {
            guard canPerformDiagnosticForegroundSideEffectLive else { return }
            let exists = DiagnosticLogParser.regularLogFileExists(at: logFileURL)
            logFileExists = exists
            if exists {
                NSWorkspace.shared.activateFileViewerSelecting([logFileURL])
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "folder")
                    .font(.system(size: 10))
                Text(logFileURL.lastPathComponent)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .opacity(logFileExists ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!logFileExists || !canPerformDiagnosticForegroundSideEffectForUI)
        .help("Reveal in Finder")
        .accessibilityLabel(
            Text(verbatim: "\(NSLocalizedString("Reveal in Finder", comment: "")), \(logFileURL.lastPathComponent)")
        )
        .fixedSize()
    }

    private func logFooterActionButtons(filtered: [DiagnosticLogEntry]) -> some View {
        HStack(spacing: 8) {
            Button {
                guard canInteractWithSheetControls else { return }
                refreshLogs()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .compatGlassButtonStyle()
            .controlSize(.small)
            .disabled(!canInteractWithSheetControls)

            Button {
                copyFilteredLogs(filtered)
            } label: {
                Label(justCopied ? "Copied" : "Copy", systemImage: justCopied ? "checkmark" : "doc.on.doc")
            }
            .compatGlassButtonStyle()
            .controlSize(.small)
            .disabled(filtered.isEmpty || !canPerformDiagnosticForegroundSideEffectForUI)

            Button("Export…") {
                exportFullLog()
            }
            .compatGlassButtonStyle()
            .controlSize(.small)
            .disabled(!canInitiateFullLogExportForUI)
        }
        .compatGlassEffectContainer(spacing: 8)
        .fixedSize()
    }

    // MARK: - Actions & helpers

    private var resolvedUsageStore: UsageStore {
        usageStore ?? (NSApp.delegate as? AppDelegate)?.sharedUsageStore ?? UsageStore()
    }

    private var canToggleSelectedConstellationPin: Bool {
        guard selectedTab == .insights,
              constellationExpanded,
              canHandleDiagnosticsKeyboardShortcut,
              canToggleConstellationPinForUI,
              let selected = selectedConstellationBundleID
        else { return false }
        return constellationNodes.contains { $0.id == selected }
    }

    private func toggleSelectedConstellationPin() {
        let isKeyRepeat = NSApp?.currentEvent.map {
            ($0.type == .keyDown || $0.type == .keyUp) && $0.isARepeat
        } ?? false
        guard !isKeyRepeat,
              canHandleDiagnosticsKeyboardShortcut,
              canToggleSelectedConstellationPin,
              canToggleConstellationPinLive,
              let bundleID = selectedConstellationBundleID
        else { return }
        prefs.togglePinInActiveProfile(bundleID: bundleID)
    }

    private func focusLogSearch() {
        guard canHandleDiagnosticsKeyboardShortcut,
              canPerformDiagnosticForegroundSideEffectLive
        else { return }
        if selectedTab != .log {
            pendingLogSearchFocus = true
            selectedTab = .log
        } else {
            logSearchFocused = true
        }
    }

    private func handleEscape() {
        guard canHandleDiagnosticsKeyboardShortcut else { return }
        let hasSelectedConstellationNode = constellationExpanded
            && (selectedConstellationBundleID.map { id in
                constellationNodes.contains { $0.id == id }
            } ?? false)
        switch DiagnosticEscapeAction.resolve(
            isLogTab: selectedTab == .log,
            hasSearchText: !searchText.isEmpty,
            hasSelectedConstellationNode: hasSelectedConstellationNode
        ) {
        case .clearLogSearch:
            searchText = ""
        case .clearConstellationSelection:
            selectedConstellationBundleID = nil
            constellationResetToken &+= 1
        case .dismiss:
            guard canDismissDiagnosticsSheet else { return }
            dismiss()
        }
    }

    private func refreshInsights(resetNameCache: Bool = false) {
        let canRunNow = canRunLiveInsights && isHostCanRunInsights && isWindowCurrentlyOpen
        guard canRunNow else {
            cancelInFlightInsightsWork()
            if resetNameCache {
                pendingCacheReset = true
            }
            if isSheetVisible && isWindowCurrentlyOpen {
                needsInsightsRefreshOnResume = true
            } else {
                needsInsightsRefreshOnResume = false
            }
            return
        }
        needsInsightsRefreshOnResume = false
        insightsTask?.cancel()
        insightsTask = nil
        insightsGeneration &+= 1
        let generation = insightsGeneration
        let shouldReset = resetNameCache || pendingCacheReset
        if shouldReset {
            pendingCacheReset = true
            extractedColorCache.removeAll()
            probedIconBundleIDs.removeAll()
        }

        let now = Date()
        let rawRecords = resolvedUsageStore.allRecords().filter {
            !UsageInsights.systemBundleBlocklist.contains(
                $0.app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        let slotSource = prefs.slotSource
        let initialRunningBundleIDs = slotSource == .runningDockApps
            ? cachedRunningDockBundleIDs
            : []

        var bundleIDs = Set(
            prefs.pinnedBundleIDs
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        bundleIDs.formUnion(
            rawRecords
                .map { $0.app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        bundleIDs.formUnion(
            initialRunningBundleIDs
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        let knownCachedKeys: Set<String> = shouldReset ? [] : Set(appNameCache.keys)
        let knownProbedIconIDs: Set<String> = shouldReset ? [] : probedIconBundleIDs
        let uncachedBundleIDs = bundleIDs.filter { !knownCachedKeys.contains($0) }
        let coldIconBundleIDs = bundleIDs.filter {
            !knownProbedIconIDs.contains($0) && AppIconResolver.cachedIcon(for: $0) == nil
        }
        let needsRunningDockFetch = slotSource == .runningDockApps
        let willRunWorker = needsRunningDockFetch || !uncachedBundleIDs.isEmpty || !coldIconBundleIDs.isEmpty

        if shouldReset && !willRunWorker {
            appNameCache.removeAll()
            pendingCacheReset = false
            iconCacheVersion &+= 1
        }

        // Render immediately from cached display names (retained across
        // explicit refreshes so rows never flash raw bundle IDs), usage record
        // names, and the last known running Dock snapshot (no synchronous
        // NSWorkspace queries on @MainActor). When a manual refresh will run
        // the worker, defer async constellation extraction until after the
        // worker invalidates AppIconResolver negative caches so stale neutral
        // colors aren't re-populated prematurely.
        report = buildInsightsReport(
            rawRecords: rawRecords,
            runningBundleIDs: initialRunningBundleIDs,
            now: now
        )
        refreshConstellation(extractMissingAsync: !(shouldReset && willRunWorker))

        guard willRunWorker else { return }

        let invalidateMissing = shouldReset
        insightsTask = Task.detached(priority: .userInitiated) {
            let fetchedRunningBundleIDs: [String]
            if needsRunningDockFetch {
                fetchedRunningBundleIDs = Self.fetchRunningDockBundleIDsOffMain()
            } else {
                fetchedRunningBundleIDs = []
            }
            guard !Task.isCancelled else { return }

            var toResolve = uncachedBundleIDs
            var iconsToPrefetch = coldIconBundleIDs
            if needsRunningDockFetch {
                for rawID in fetchedRunningBundleIDs {
                    let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    if !knownCachedKeys.contains(trimmed) {
                        toResolve.insert(trimmed)
                    }
                    if !knownProbedIconIDs.contains(trimmed), AppIconResolver.cachedIcon(for: trimmed) == nil {
                        iconsToPrefetch.insert(trimmed)
                    }
                }
            }

            if invalidateMissing {
                AppIconResolver.clearNameCache()
                for bundleID in toResolve.union(iconsToPrefetch) {
                    guard !Task.isCancelled else { return }
                    AppIconResolver.invalidateMissing(for: bundleID)
                }
            }

            var newlyResolved: [String: CachedAppName] = [:]
            var resolvedURLs: [String: URL] = [:]
            for bundleID in toResolve {
                guard !Task.isCancelled else { return }
                if let resolved = Self.resolveAppInfoOffMain(for: bundleID) {
                    resolvedURLs[bundleID] = resolved.url
                    newlyResolved[bundleID] = resolved.name.map { .resolved($0) } ?? .missing
                } else {
                    newlyResolved[bundleID] = .missing
                }
            }

            var probedIcons = Set<String>()
            var warmedAnyIcon = false
            for bundleID in iconsToPrefetch {
                guard !Task.isCancelled else { return }
                probedIcons.insert(bundleID)
                if let url = resolvedURLs[bundleID] {
                    AppIconResolver.prefetchIcon(bundleID: bundleID, url: url)
                } else if newlyResolved[bundleID] == .missing {
                    continue
                } else {
                    AppIconResolver.prefetchIcon(bundleID: bundleID)
                }
                if AppIconResolver.cachedIcon(for: bundleID) != nil {
                    warmedAnyIcon = true
                }
            }
            guard !Task.isCancelled else { return }

            let resolvedNames = newlyResolved
            let resolvedProbedIcons = probedIcons
            let anyNewIconPrefetched = warmedAnyIcon
            await MainActor.run {
                guard !Task.isCancelled, insightsGeneration == generation else { return }
                insightsTask = nil
                guard isSheetVisible,
                      selectedTab == .insights,
                      isHostCanRunInsights,
                      isWindowCurrentlyOpen else {
                    if isSheetVisible && isWindowCurrentlyOpen {
                        needsInsightsRefreshOnResume = true
                    }
                    return
                }

                let previousCache = appNameCache
                if shouldReset {
                    pendingCacheReset = false
                    appNameCache = resolvedNames
                    probedIconBundleIDs = resolvedProbedIcons
                } else {
                    for (bundleID, entry) in resolvedNames {
                        appNameCache[bundleID] = entry
                    }
                    probedIconBundleIDs.formUnion(resolvedProbedIcons)
                }

                if anyNewIconPrefetched || shouldReset {
                    iconCacheVersion &+= 1
                }

                var anyDisplayNameChanged = false
                for (bundleID, entry) in resolvedNames {
                    let oldEntry = previousCache[bundleID]
                    if oldEntry != entry {
                        if case .resolved = entry {
                            anyDisplayNameChanged = true
                        } else if case .resolved = oldEntry {
                            anyDisplayNameChanged = true
                        }
                    }
                }

                let runningChanged: Bool
                if needsRunningDockFetch {
                    runningChanged = fetchedRunningBundleIDs != cachedRunningDockBundleIDs
                    if runningChanged {
                        cachedRunningDockBundleIDs = fetchedRunningBundleIDs
                    }
                } else {
                    runningChanged = false
                }

                guard shouldReset || anyDisplayNameChanged || runningChanged || anyNewIconPrefetched else { return }
                report = buildInsightsReport(
                    rawRecords: rawRecords,
                    runningBundleIDs: needsRunningDockFetch ? fetchedRunningBundleIDs : [],
                    now: now
                )
                refreshConstellation()
            }
        }
    }

    private func clearUsageHistory() {
        guard DiagnosticSheetInteractionPolicy.canCommitClearUsage(
            isWindowOpen: isWindowCurrentlyOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
            isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended,
            isPresentingSavePanel: isPresentingSavePanel,
            isExportBusy: isExportBusy
        ) else { return }
        let store = resolvedUsageStore
        store.reset()
        store.flush()
        (NSApp.delegate as? AppDelegate)?.refreshSlotsAfterUsageReset()
        refreshInsights()
        HaloLog.lifecycle.info("Cleared 7-day usage history")
    }

    private func buildInsightsReport(
        rawRecords: [UsageRecord],
        runningBundleIDs: [String],
        now: Date
    ) -> UsageInsightsReport {
        UsageInsights.analyze(
            slotCount: prefs.slotCount,
            frequencyProfile: prefs.frequencyProfile,
            pinnedBundleIDs: prefs.pinnedBundleIDs,
            records: rawRecords,
            now: now,
            slotSource: prefs.slotSource,
            runningBundleIDs: runningBundleIDs,
            spatialMemoryMode: prefs.activeProfile.isSpatialMemoryActive,
            displayName: { cachedResolvedName(for: $0) }
        )
    }

    /// Rebuilds the App Constellation inputs from `report`: non-empty slots,
    /// then runner-ups, capped at `ConstellationGeometry.maxNodes`. Profile
    /// identity overrides and cached colours apply immediately; missing
    /// colours are extracted from app icons off the main thread.
    private func refreshConstellation(extractMissingAsync: Bool = true) {
        constellationColorTask?.cancel()
        constellationColorTask = nil
        constellationGeneration &+= 1
        guard let report, report.trackedAppCount > 0 else {
            constellationNodes = []
            selectedConstellationBundleID = nil
            return
        }

        let overrides = prefs.activeProfile.identityOverrides
        let neutral = IdentityConflictResolver.neutral
        func color(for bundleID: String) -> IdentityColor {
            overrides[bundleID] ?? extractedColorCache[bundleID] ?? neutral
        }

        var nodes: [ConstellationNodeInput] = report.slots.compactMap { slot in
            guard let bundleID = slot.bundleID, !bundleID.isEmpty else { return nil }
            return ConstellationNodeInput(
                id: bundleID,
                label: displayName(for: bundleID, fallback: slot.appName),
                activations7d: slot.activations7d,
                normalizedScore: slot.normalizedScore,
                activationShare: slot.activationShare,
                source: slot.source,
                isSlotted: true,
                slotIndex: slot.slotIndex,
                color: color(for: bundleID)
            )
        }
        // Runner-ups have no wheel slot; `SlotSource` has no runner-up case,
        // so they carry `.empty` with `isSlotted == false`.
        let runnerUpRoom = max(0, ConstellationGeometry.maxNodes - nodes.count)
        nodes += report.runnerUps.prefix(runnerUpRoom).map { app in
            ConstellationNodeInput(
                id: app.bundleID,
                label: displayName(for: app.bundleID, fallback: app.appName),
                activations7d: app.activations7d,
                normalizedScore: app.normalizedScore,
                activationShare: app.activationShare,
                source: .empty,
                isSlotted: false,
                slotIndex: nil,
                color: color(for: app.bundleID)
            )
        }
        constellationNodes = nodes
        if let selected = selectedConstellationBundleID,
           !nodes.contains(where: { $0.id == selected }) {
            selectedConstellationBundleID = nil
        }

        guard extractMissingAsync,
              canRunLiveInsights,
              isHostCanRunInsights,
              isWindowCurrentlyOpen else { return }

        let missing = nodes.map(\.id).filter { overrides[$0] == nil && extractedColorCache[$0] == nil }
        let coldIcons = nodes.map(\.id).filter {
            !probedIconBundleIDs.contains($0) && AppIconResolver.cachedIcon(for: $0) == nil
        }
        guard !missing.isEmpty || !coldIcons.isEmpty else { return }
        let generation = constellationGeneration
        constellationColorTask = Task.detached(priority: .utility) {
            var extracted: [String: IdentityColor] = [:]
            var probed = Set<String>()
            var warmedAnyIcon = false
            let extractor = DominantColorExtractor()
            for bundleID in missing {
                guard !Task.isCancelled else { return }
                let hadCachedIcon = AppIconResolver.cachedIcon(for: bundleID) != nil
                let cachedCG = AppIconResolver.cachedCGIcon(for: bundleID)
                let icon = cachedCG ?? AppIconResolver.cgIcon(for: bundleID)
                if cachedCG == nil {
                    probed.insert(bundleID)
                }
                if !hadCachedIcon, AppIconResolver.cachedIcon(for: bundleID) != nil {
                    warmedAnyIcon = true
                }
                extracted[bundleID] = icon.flatMap { extractor.extract(from: $0) } ?? neutral
            }
            for bundleID in coldIcons {
                guard !Task.isCancelled else { return }
                if probed.insert(bundleID).inserted {
                    AppIconResolver.prefetchIcon(bundleID: bundleID)
                    if AppIconResolver.cachedIcon(for: bundleID) != nil {
                        warmedAnyIcon = true
                    }
                }
            }
            guard !Task.isCancelled else { return }
            let resolved = extracted
            let resolvedProbed = probed
            let didWarmAnyIcon = warmedAnyIcon
            await MainActor.run {
                guard !Task.isCancelled, constellationGeneration == generation else { return }
                constellationColorTask = nil
                guard isSheetVisible,
                      selectedTab == .insights,
                      isHostCanRunInsights,
                      isWindowCurrentlyOpen else {
                    if isSheetVisible && isWindowCurrentlyOpen {
                        needsInsightsRefreshOnResume = true
                    }
                    return
                }
                probedIconBundleIDs.formUnion(resolvedProbed)
                if didWarmAnyIcon {
                    iconCacheVersion &+= 1
                }
                guard !resolved.isEmpty else { return }
                extractedColorCache.merge(resolved) { _, new in new }
                constellationNodes = constellationNodes.map { node in
                    guard overrides[node.id] == nil, let newColor = resolved[node.id] else { return node }
                    return ConstellationNodeInput(
                        id: node.id,
                        label: node.label,
                        activations7d: node.activations7d,
                        normalizedScore: node.normalizedScore,
                        activationShare: node.activationShare,
                        source: node.source,
                        isSlotted: node.isSlotted,
                        slotIndex: node.slotIndex,
                        color: newColor
                    )
                }
            }
        }
    }

    private func refreshLogs() {
        let canLoadNow = SettingsWindowVisibilityPolicy.shouldLoadDiagnosticLogs(
            isSheetVisible: isSheetVisible,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        ) && isHostCanLoadLogs && isWindowCurrentlyOpen
        guard canLoadNow else {
            cancelInFlightLogLoad()
            if isSheetVisible && isWindowOpen && isWindowCurrentlyOpen {
                needsLogRefreshOnResume = true
            } else {
                needsLogRefreshOnResume = false
            }
            return
        }
        needsLogRefreshOnResume = false
        logLoadTask?.cancel()
        logLoadGeneration &+= 1
        let generation = logLoadGeneration
        isLoadingLogs = true
        let limit = Self.tailLimit
        let logFileURL = HaloLog.logFileURL
        logLoadTask = Task.detached(priority: .userInitiated) {
            let parsed = DiagnosticLogParser.readTail(limit: limit)
            let summary = DiagnosticLogParser.summarize(parsed)
            let categories = Set(DiagnosticLogParser.categories(in: parsed))
            let exists = DiagnosticLogParser.regularLogFileExists(at: logFileURL)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled, logLoadGeneration == generation else { return }
                logLoadTask = nil
                guard isSheetVisible, isHostCanLoadLogs, isWindowCurrentlyOpen else {
                    isLoadingLogs = false
                    if isSheetVisible && isWindowCurrentlyOpen {
                        needsLogRefreshOnResume = true
                    }
                    return
                }
                logEntries = parsed
                if !selectedCategory.isEmpty && !categories.contains(selectedCategory) {
                    selectedCategory = ""
                }
                logSummary = summary
                logFileExists = exists
                logRefreshToken &+= 1
                isLoadingLogs = false
            }
        }
    }

    private func copyFilteredLogs(_ entries: [DiagnosticLogEntry]) {
        guard !entries.isEmpty, canPerformDiagnosticForegroundSideEffectLive else { return }
        let payload = entries.map(\.rawLine).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(payload, forType: .string)
        copyFeedbackTask?.cancel()
        justCopied = true
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            justCopied = false
            copyFeedbackTask = nil
        }
    }

    private func exportFullLog() {
        guard DiagnosticExportConcurrencyPolicy.canInitiateFullLogExport(
            isWindowOpen: isWindowCurrentlyOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
            isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isPresentingSavePanel: isPresentingSavePanel,
            isLogExporting: isLogExporting,
            isSnapshotExporting: isSnapshotExporting,
            isConfirmingClearUsage: confirmingClearUsage
        ) else { return }
        let startEpoch = SettingsToastCenter.shared.hostSessionEpoch
        let taskID = UUID()
        guard let handle = SettingsDiagnostics.runExport(
            onCleanup: {
                SettingsToastCenter.shared.unregisterWindowScopedTask(id: taskID)
                if exportLogTaskID == taskID {
                    exportLogHandle = nil
                }
            },
            completion: { result in
                let coordinator = DiagnosticSnapshotExportCoordinator.shared
                guard SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: exportLogTaskID == taskID,
                    isWindowOpen: isWindowCurrentlyOpen,
                    startEpoch: startEpoch,
                    currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
                ) else { return }
                let sheetCurrentlyVisible = isSheetVisible || coordinator.isAnySheetVisible
                switch result {
                case .success(let url):
                    if SettingsWindowVisibilityPolicy.shouldRevealExportInFinder(
                        isWindowOpen: isWindowCurrentlyOpen,
                        isSheetVisible: sheetCurrentlyVisible,
                        isMiniaturized: SettingsToastCenter.shared.isHostMiniaturized,
                        isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended
                    ) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } else {
                        SettingsToastCenter.shared.show(
                            NSLocalizedString(
                                "Diagnostic log exported",
                                comment: "Toast message shown after exporting diagnostic log"
                            ),
                            systemImage: "checkmark.circle.fill",
                            tone: .success,
                            duration: 3.5
                        )
                    }
                case .failure(let error):
                    let nsError = error as NSError
                    HaloLog.settings.error(
                        "Failed to export diagnostic log (domain=\(nsError.domain) code=\(nsError.code))"
                    )
                    if !(confirmingClearUsage || coordinator.isAnySheetConfirmingClearUsage)
                        && ModalAlertPresentationPolicy.shouldPresentModalAlert(
                            isSheetVisible: sheetCurrentlyVisible && isWindowCurrentlyOpen,
                            isPresentingSavePanel: isPresentingSavePanel || coordinator.isAnySheetPresentingSavePanel,
                            hasActiveModalWindow: NSApp?.modalWindow != nil,
                            isMiniaturized: SettingsToastCenter.shared.isHostMiniaturized,
                            isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended
                        ) {
                        let alert = NSAlert()
                        alert.messageText = NSLocalizedString(
                            "Could not export diagnostic log",
                            comment: "Alert title shown when log export fails"
                        )
                        alert.informativeText = error.localizedDescription
                        alert.alertStyle = .warning
                        alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
                        alert.runModal()
                    } else {
                        let message = String(
                            format: NSLocalizedString(
                                "Could not export diagnostic log: %@",
                                comment: "Toast message shown when diagnostic log export fails"
                            ),
                            error.localizedDescription
                        )
                        SettingsToastCenter.shared.show(
                            message,
                            systemImage: "exclamationmark.triangle.fill",
                            tone: .warning,
                            duration: 5.0
                        )
                    }
                }
            }
        ) else { return }
        exportLogTaskID = taskID
        exportLogHandle = handle
        SettingsToastCenter.shared.registerWindowScopedTask(id: taskID) {
            handle.cancel()
        }
    }

    /// Writes an anonymized `DebugSessionSnapshot` to a user-chosen local file
    /// without blocking `@MainActor` on JSON encoding or atomic disk I/O.
    private func exportDebugSnapshot() {
        guard DiagnosticExportConcurrencyPolicy.canInitiateSnapshotExport(
            isWindowOpen: isWindowCurrentlyOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
            isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isPresentingSavePanel: isPresentingSavePanel,
            isLogExporting: isLogExporting,
            isSnapshotExporting: isSnapshotExporting,
            isConfirmingClearUsage: confirmingClearUsage
        ) else { return }
        isExportingSnapshot = true
        defer { isExportingSnapshot = false }
        let startEpoch = SettingsToastCenter.shared.hostSessionEpoch

        let panel = NSSavePanel()
        panel.title = NSLocalizedString("Export Debug Snapshot", comment: "Save panel title")
        panel.message = NSLocalizedString(
            "Anonymized: app IDs and profile names are replaced, and action paths, links, and scripts are left out.",
            comment: "Save panel message for debug snapshot export"
        )
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = DebugSessionSnapshot.defaultFileName

        let response: NSApplication.ModalResponse = {
            isPresentingSavePanel = true
            snapshotExporter.setPresentingSavePanel(true, sheetID: sheetInstanceID)
            defer {
                isPresentingSavePanel = false
                snapshotExporter.setPresentingSavePanel(false, sheetID: sheetInstanceID)
            }
            return panel.runModal()
        }()

        guard response == .OK,
              let url = panel.url,
              SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                  isWindowOpen: isWindowCurrentlyOpen,
                  isTaskCancelled: false,
                  startEpoch: startEpoch,
                  currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
              ) else {
            return
        }

        snapshotExporter.startExport(
            url: url,
            profiles: prefs.profiles,
            activeProfileID: prefs.activeProfileID,
            actions: prefs.allActionBindings,
            settings: SnapshotSettings(preferences: prefs),
            usageStore: resolvedUsageStore,
            now: Date(),
            startEpoch: startEpoch,
            isWindowOpen: isWindowCurrentlyOpen
        )
    }

    private nonisolated static func resolveAppInfoOffMain(for bundleID: String) -> (name: String?, url: URL)? {
        guard let url = AppIconResolver.applicationURL(for: bundleID) else {
            return nil
        }
        let name = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
            candidate: AppIconResolver.localizedAppName(for: url),
            forBundleID: bundleID
        )
        return (name, url)
    }

    private nonisolated static func fetchRunningDockBundleIDsOffMain() -> [String] {
        AppDelegate.orderedRunningDockBundleIDs()
    }

    private func cachedResolvedName(for bundleID: String) -> String? {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .resolved(let name) = appNameCache[key] {
            return SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                candidate: name,
                forBundleID: key
            )
        }
        return nil
    }

    private func displayName(for bundleID: String, fallback: String?) -> String {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cachedNames: [String: String]
        if let cached = cachedResolvedName(for: key) {
            cachedNames = [key: cached]
        } else {
            cachedNames = [:]
        }
        return SettingsAppMetadataPolicy.displayNameOrFallback(
            forBundleID: bundleID,
            cachedNames: cachedNames,
            fallback: fallback
        )
    }

    private func formattedTimestamp(_ entry: DiagnosticLogEntry) -> String {
        if let date = entry.timestamp {
            return Self.timeFormatter.string(from: date)
        }
        return "—"
    }

    private func levelColor(_ level: DiagnosticLogLevel) -> Color {
        switch level {
        case .debug:   return .secondary
        case .info:    return .accentColor
        case .warning: return SettingsLayout.warningInk
        case .error:   return errorBadgeInk(isActive: false)
        case .unknown: return .secondary
        }
    }

    private func logCountSummary(shown: Int, total: Int) -> String {
        if shown == total {
            return String(
                format: NSLocalizedString("%d entries", comment: "Log viewer entry count"),
                total
            )
        }
        return String(
            format: NSLocalizedString("Showing %d of %d entries", comment: "Log viewer filtered count"),
            shown,
            total
        )
    }

    private func errorBadgeInk(isActive: Bool) -> Color {
        if isActive { return .white }
        let increased = colorSchemeContrast == .increased
        if colorScheme == .dark {
            return increased
                ? Color(red: 1.0, green: 0.66, blue: 0.66)
                : Color(red: 1.0, green: 0.54, blue: 0.54)
        }
        return increased
            ? Color(red: 0.58, green: 0.06, blue: 0.06)
            : Color(red: 0.72, green: 0.11, blue: 0.11)
    }

    private func errorBadgeFill(isActive: Bool) -> Color {
        let increased = colorSchemeContrast == .increased
        let chrome = diagnosticChromeStyle
        if isActive {
            if colorScheme == .dark {
                return increased
                    ? Color(red: 0.66, green: 0.10, blue: 0.10)
                    : Color(red: 0.78, green: 0.15, blue: 0.15)
            }
            return increased
                ? Color(red: 0.60, green: 0.08, blue: 0.08)
                : Color(red: 0.74, green: 0.12, blue: 0.12)
        }
        if chrome.tintedBadgeUsesOpaqueBase || increased {
            return Color.red.opacity(chrome.tintedBadgeOverlayOpacity)
        }
        return Color.red.opacity(colorScheme == .dark ? 0.15 : 0.10)
    }

    private func errorBadgeStroke(isActive: Bool) -> Color {
        let increased = colorSchemeContrast == .increased
        let chrome = diagnosticChromeStyle
        if isActive {
            if increased {
                return colorScheme == .dark
                    ? Color(red: 1.0, green: 0.66, blue: 0.66)
                    : Color(red: 0.44, green: 0.04, blue: 0.04)
            }
            if chrome.tintedBadgeUsesOpaqueBase {
                return colorScheme == .dark
                    ? Color(red: 1.0, green: 0.62, blue: 0.62).opacity(0.75)
                    : Color(red: 0.48, green: 0.05, blue: 0.05).opacity(0.85)
            }
            return errorBadgeFill(isActive: true)
        }
        let opacity = chrome.tintedBadgeBorderWidth > 0
            ? chrome.tintedBadgeBorderOpacity
            : 0.28
        return errorBadgeInk(isActive: false).opacity(opacity)
    }

    private var logSearchFieldFill: Color {
        let chrome = diagnosticChromeStyle
        if chrome.searchFieldUsesOpaqueControlBackground {
            return Color(nsColor: .textBackgroundColor)
        }
        if colorSchemeContrast == .increased {
            return colorScheme == .dark
                ? Color.white.opacity(0.14)
                : Color.white.opacity(0.92)
        }
        return Color.primary.opacity(0.05)
    }

    private var logSearchFieldStroke: Color {
        let chrome = diagnosticChromeStyle
        if chrome.searchFieldUsesOpaqueControlBackground || colorSchemeContrast == .increased {
            return (colorScheme == .dark ? Color.white : Color.black)
                .opacity(chrome.searchFieldBorderOpacity)
        }
        return Color.primary.opacity(chrome.searchFieldBorderOpacity)
    }

    private func errorCountLabel(_ count: Int) -> String {
        let format = count == 1
            ? NSLocalizedString("%d error", comment: "Log viewer singular error count badge")
            : NSLocalizedString("%d errors", comment: "Log viewer plural error count badge")
        return String(format: format, count)
    }
}
