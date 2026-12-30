import AppKit
import Darwin
import SwiftUI
import UniformTypeIdentifiers
import HaloCore
import HaloUI

/// Pending `.haloprofile` import awaiting user confirmation in `ProfileImportPreviewSheet`.
struct PendingProfileImport: Identifiable, Sendable {
    let id = UUID()
    let sourceFilename: String
    let preview: ProfileImportPreview
    /// Pre-probed LaunchServices installation map built off-main during import
    /// preview so confirming import never blocks `@MainActor` with XPC probes.
    let installedLookup: [String: Bool]

    func isAppInstalled(_ bundleID: String) -> Bool {
        let normalized = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        return installedLookup[normalized] ?? false
    }
}

/// Native macOS file panels and helpers for `.haloprofile` export/import and Config Doctor.
@MainActor
enum ProfileTransferUI {
    private static var transferGate = ProfileTransferGate()
    static var isTransferBusy: Bool { transferGate.isBusy }

    private nonisolated static func releaseExportFromCancel(token: UUID) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                transferGate.releaseExport(token: token)
            }
        } else {
            Task { @MainActor in
                transferGate.releaseExport(token: token)
            }
        }
    }

    private nonisolated static func releaseImportFromCancel(token: UUID) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                transferGate.releaseImport(token: token)
            }
        } else {
            Task { @MainActor in
                transferGate.releaseImport(token: token)
            }
        }
    }
    static var haloProfileType: UTType {
        UTType(filenameExtension: ProfileTransfer.fileExtension, conformingTo: .json) ?? .json
    }

    static var allowedTransferTypes: [UTType] {
        var types: [UTType] = [haloProfileType]
        if haloProfileType != .json {
            types.append(.json)
        }
        return types
    }

    nonisolated static func isAppInstalled(_ bundleID: String) -> Bool {
        AppIconResolver.liveApplicationURL(for: bundleID) != nil
    }

    nonisolated static func displayName(for bundleID: String) -> String {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = trimmed.isEmpty ? bundleID : trimmed
        if let url = AppIconResolver.liveApplicationURL(for: key),
           let validName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
               candidate: AppIconResolver.localizedAppName(for: url),
               forBundleID: key
           ) {
            return validName
        }
        return key
    }

    /// Maximum size accepted for an imported `.haloprofile` / `.json` file (5 MiB).
    nonisolated static let maxImportFileBytes = 5 * 1024 * 1024

    private enum ImportFileError: LocalizedError {
        case nonRegularFile
        case fileTooLarge(maxBytes: Int)
        case readFailed(Int32)

        init(_ error: ProfileTransferImportFileError) {
            switch error {
            case .nonRegularFile:
                self = .nonRegularFile
            case .fileTooLarge(let maxBytes):
                self = .fileTooLarge(maxBytes: maxBytes)
            case .readFailed(let code):
                self = .readFailed(code)
            }
        }

        var errorDescription: String? {
            switch self {
            case .nonRegularFile:
                return NSLocalizedString("The selected item is not a regular file.", comment: "")
            case .fileTooLarge(let maxBytes):
                let maxMB = max(1, maxBytes / (1024 * 1024))
                return String(
                    format: NSLocalizedString("The selected profile file exceeds the %d MB limit.", comment: ""),
                    maxMB
                )
            case .readFailed(let code):
                return POSIXErrorCode(rawValue: code).map { POSIXError($0).localizedDescription }
                    ?? String(cString: strerror(code))
            }
        }
    }

    nonisolated static func readBoundedImportFile(
        at url: URL,
        maxBytes: Int = maxImportFileBytes,
        isCancelled: () -> Bool = { false }
    ) throws -> Data {
        do {
            return try ProfileTransfer.readBoundedImportFile(
                at: url,
                maxBytes: maxBytes,
                isCancelled: isCancelled
            )
        } catch let error as ProfileTransferImportFileError {
            throw ImportFileError(error)
        }
    }

    /// Open a native `NSSavePanel` on `@MainActor` first (avoiding encoding
    /// work on cancel), then encode and atomically write one or more profiles
    /// as a `.haloprofile` JSON file off the main thread. Each profile carries
    /// its pinned apps' privacy-safe custom actions (`actions` defaults to the
    /// live bindings in `AppPreferences.shared`).
    static func exportProfiles(
        _ profiles: [BindingProfile],
        suggestedFileName: String,
        actions: [String: [HaloAction]]? = nil,
        startEpoch: UInt64? = nil
    ) async {
        let sessionEpoch = startEpoch ?? SettingsToastCenter.shared.hostSessionEpoch
        guard SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
            isWindowOpen: isHostWindowOpen(),
            isTaskCancelled: Task.isCancelled,
            startEpoch: sessionEpoch,
            currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
        ) else { return }
        guard !isTransferBusy, canPresentSettingsModal else { return }
        guard !profiles.isEmpty else {
            presentErrorAlert(
                title: NSLocalizedString("Could not export profile", comment: ""),
                message: localizedMessage(for: ProfileTransferError.emptyProfiles)
            )
            return
        }
        guard transferGate.beginFilePanel() else { return }
        var panelHeld = true
        defer {
            if panelHeld {
                transferGate.endFilePanel()
            }
        }

        let panel = NSSavePanel()
        panel.title = profiles.count > 1
            ? NSLocalizedString("Export Profiles", comment: "")
            : NSLocalizedString("Export Profile", comment: "")
        panel.allowedContentTypes = allowedTransferTypes
        panel.allowsOtherFileTypes = true
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(sanitizedFilename(suggestedFileName)).\(ProfileTransfer.fileExtension)"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
            isWindowOpen: isHostWindowOpen(),
            isTaskCancelled: Task.isCancelled,
            startEpoch: sessionEpoch,
            currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
        ) else { return }

        guard let exportToken = transferGate.transitionFilePanelToExport() else { return }
        panelHeld = false
        defer { transferGate.releaseExport(token: exportToken) }

        // Snapshot Sendable value types on @MainActor after the save panel
        // confirms, then encode and perform atomic disk I/O off-main.
        let profilesSnapshot = profiles
        let actionsSnapshot = actions ?? AppPreferences.shared.allActionBindings

        let worker = Task.detached(priority: .userInitiated) { () throws -> Int in
            try Task.checkCancellation()
            let data = try ProfileTransfer.encode(
                profiles: profilesSnapshot,
                actions: actionsSnapshot
            )
            try Task.checkCancellation()
            try data.write(to: url, options: .atomic)
            return profilesSnapshot.count
        }
        let registrationID = UUID()
        SettingsToastCenter.shared.registerWindowScopedTask(id: registrationID) {
            transferGate.releaseExport(token: exportToken)
            worker.cancel()
        }
        defer {
            SettingsToastCenter.shared.unregisterWindowScopedTask(id: registrationID)
        }

        do {
            let exportedCount = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
                releaseExportFromCancel(token: exportToken)
            }
            HaloLog.settings.info("Exported \(exportedCount) profile(s)")
            guard SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                isTaskCancelled: Task.isCancelled,
                isMatchingTaskID: true,
                isWindowOpen: isHostWindowOpen(),
                startEpoch: sessionEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
            ) else { return }
            let message = String(
                format: NSLocalizedString(
                    "Exported “%@”.",
                    comment: "Toast shown after exporting a .haloprofile file"
                ),
                url.lastPathComponent
            )
            SettingsToastCenter.shared.show(
                message,
                systemImage: "checkmark.circle.fill",
                tone: .success,
                duration: 3.5
            )
        } catch is CancellationError {
            return
        } catch {
            guard SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                isTaskCancelled: Task.isCancelled,
                isMatchingTaskID: true,
                isWindowOpen: isHostWindowOpen(),
                startEpoch: sessionEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
            ) else { return }
            presentErrorAlert(
                title: NSLocalizedString("Could not export profile", comment: ""),
                message: localizedMessage(for: error)
            )
        }
    }

    /// Open a native `NSOpenPanel` for `.haloprofile` / `.json` on the main
    /// actor, then read, decode, and build the import preview off the main
    /// thread so file I/O and LaunchServices installation probes never stall
    /// the Settings UI.
    static func chooseImportFileAsync(
        prefs: AppPreferences,
        startEpoch: UInt64? = nil
    ) async -> PendingProfileImport? {
        let sessionEpoch = startEpoch ?? SettingsToastCenter.shared.hostSessionEpoch
        guard SettingsWindowVisibilityPolicy.shouldDeliverImportScanOutcome(
            isWindowOpen: isHostWindowOpen(),
            isMiniaturized: isHostWindowMiniaturized(),
            isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended,
            isTaskCancelled: Task.isCancelled,
            startEpoch: sessionEpoch,
            currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
        ) else { return nil }
        guard !isTransferBusy, canPresentSettingsModal else { return nil }
        guard transferGate.beginFilePanel() else { return nil }
        var panelHeld = true
        defer {
            if panelHeld {
                transferGate.endFilePanel()
            }
        }

        let panel = NSOpenPanel()
        panel.title = NSLocalizedString("Import Profile", comment: "")
        panel.allowedContentTypes = allowedTransferTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard SettingsWindowVisibilityPolicy.shouldDeliverImportScanOutcome(
            isWindowOpen: isHostWindowOpen(),
            isMiniaturized: isHostWindowMiniaturized(),
            isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended,
            isTaskCancelled: Task.isCancelled,
            startEpoch: sessionEpoch,
            currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
        ) else { return nil }

        guard let importToken = transferGate.transitionFilePanelToImport() else { return nil }
        panelHeld = false
        defer { transferGate.releaseImport(token: importToken) }

        // Snapshot fresh Sendable value types on @MainActor after the modal
        // panel closes, before hopping off-main.
        let profileNames = prefs.profiles.map(\.name)
        let actionBundleIDs = Set(prefs.allActionBindings.compactMap { $0.value.isEmpty ? nil : $0.key })
        let displayTriggers = Set(prefs.profiles.map(\.displayTrigger).filter { $0 != .any })
        let triggerBundleIDs = Set(
            prefs.profiles.flatMap(\.triggerBundleIDs).compactMap { raw -> String? in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        )
        let sourceFilename = url.lastPathComponent

        let worker = Task.detached(priority: .userInitiated) { () -> Result<(preview: ProfileImportPreview, installedLookup: [String: Bool]), Error>? in
            if Task.isCancelled { return nil }
            do {
                let data = try readBoundedImportFile(at: url, isCancelled: { Task.isCancelled })
                if Task.isCancelled { return nil }
                let document = try ProfileTransfer.decode(data)
                if Task.isCancelled { return nil }

                let referencedBundleIDs = ProfileTransfer.referencedBundleIDs(in: document)
                var installedLookup: [String: Bool] = [:]
                installedLookup.reserveCapacity(referencedBundleIDs.count)
                for bundleID in referencedBundleIDs {
                    if Task.isCancelled { return nil }
                    installedLookup[bundleID] = isAppInstalled(bundleID)
                }
                if Task.isCancelled { return nil }

                let preview = ProfileTransfer.preview(
                    document,
                    existingProfileNames: profileNames,
                    existingActionBundleIDs: actionBundleIDs,
                    existingDisplayTriggers: displayTriggers,
                    existingTriggerBundleIDs: triggerBundleIDs,
                    isAppInstalled: { bundleID in
                        let normalized = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                        return installedLookup[normalized] ?? false
                    }
                )
                if Task.isCancelled { return nil }
                return .success((preview, installedLookup))
            } catch is CancellationError {
                return nil
            } catch {
                if Task.isCancelled { return nil }
                return .failure(error)
            }
        }
        let registrationID = UUID()
        SettingsToastCenter.shared.registerWindowScopedTask(id: registrationID) {
            transferGate.releaseImport(token: importToken)
            worker.cancel()
        }
        defer {
            SettingsToastCenter.shared.unregisterWindowScopedTask(id: registrationID)
        }

        let outcome = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
            releaseImportFromCancel(token: importToken)
        }

        guard SettingsWindowVisibilityPolicy.shouldDeliverImportScanOutcome(
            isWindowOpen: isHostWindowOpen(),
            isMiniaturized: isHostWindowMiniaturized(),
            isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended,
            isTaskCancelled: Task.isCancelled,
            startEpoch: sessionEpoch,
            currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
        ), let outcome else { return nil }
        switch outcome {
        case .success(let payload):
            return PendingProfileImport(
                sourceFilename: sourceFilename,
                preview: payload.preview,
                installedLookup: payload.installedLookup
            )
        case .failure(let error):
            if error is CancellationError { return nil }
            presentErrorAlert(
                title: NSLocalizedString("Could not import profile", comment: ""),
                message: localizedMessage(for: error)
            )
            return nil
        }
    }

    static func localizedMessage(for error: Error) -> String {
        guard let transferError = error as? ProfileTransferError else {
            return error.localizedDescription
        }
        switch transferError {
        case .invalidJSON(let detail):
            return String(
                format: NSLocalizedString("Invalid profile file: %@", comment: ""),
                detail
            )
        case .unsupportedSchemaVersion(let version):
            return String(
                format: NSLocalizedString("Unsupported profile schema version %d. Update Halo to import this file.", comment: ""),
                version
            )
        case .emptyProfiles:
            return NSLocalizedString("The profile file does not contain any profiles.", comment: "")
        }
    }

    private static func sanitizedFilename(_ raw: String) -> String {
        ProfileTransfer.sanitizedExportBasename(raw)
    }

    private static func isHostWindowOpen() -> Bool {
        SettingsToastCenter.shared.isHostVisible
    }

    private static func isHostWindowMiniaturized() -> Bool {
        SettingsToastCenter.shared.isHostMiniaturized || (settingsWindow?.isMiniaturized ?? false)
    }

    private static var settingsWindow: NSWindow? {
        NSApp?.windows.first { $0.contentViewController is NSHostingController<SettingsRootView> }
    }

    static var canPresentSettingsModal: Bool {
        guard let window = settingsWindow else { return false }
        return ModalAlertPresentationPolicy.canPresentSettingsModal(
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isWindowVisible: window.isVisible,
            isMiniaturized: window.isMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
            isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended,
            hasAttachedSheet: window.attachedSheet != nil || !window.sheets.isEmpty
        )
    }

    private static func presentErrorAlert(title: String, message: String) {
        guard canPresentSettingsModal else {
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
            let toastMessage: String
            if trimmedMessage.isEmpty {
                toastMessage = trimmedTitle
            } else if trimmedTitle.isEmpty {
                toastMessage = trimmedMessage
            } else {
                toastMessage = "\(trimmedTitle) — \(trimmedMessage)"
            }
            SettingsToastCenter.shared.show(
                toastMessage,
                systemImage: "exclamationmark.triangle.fill",
                tone: .warning,
                duration: 4.5
            )
            return
        }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
        alert.runModal()
    }
}

// MARK: - Profile Import Preview Sheet

struct ProfileImportPreviewSheet: View {
    private struct MetadataWarmupKey: Equatable {
        let pendingID: UUID
        let canRun: Bool
    }

    let pending: PendingProfileImport
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    let onCancel: () -> Void
    let onImport: (_ skipMissingApps: Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var skipMissingApps = false
    @State private var didFinish = false
    @State private var appNameCache: [String: String] = [:]
    @State private var appIconCache: [String: NSImage] = [:]
    @State private var hydratedPendingID: UUID?
    @State private var canRunMetadataWarmup = true

    private var preview: ProfileImportPreview { pending.preview }

    private var effectiveCanRunMetadataWarmup: Bool {
        SettingsWindowVisibilityPolicy.shouldRunImportPreviewMetadataWarmup(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            hasHydratedCurrentImport: hydratedPendingID == pending.id
        )
    }

    private var metadataWarmupKey: MetadataWarmupKey {
        MetadataWarmupKey(pendingID: pending.id, canRun: effectiveCanRunMetadataWarmup)
    }

    private var canFinishImport: Bool {
        SettingsModalPresentationPolicy.canFinishSheet(
            isMatchingSheetActive: true,
            hasFinished: didFinish
        )
    }

    private func submitImport() {
        guard canFinishImport else { return }
        didFinish = true
        onImport(skipMissingApps)
    }

    private func cancelImport() {
        guard canFinishImport else { return }
        didFinish = true
        onCancel()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HaloSheetHeader(
                LocalizedStringKey(preview.profiles.count == 1 ? "Import Profile" : "Import Profiles"),
                subtitle: headerSubtitle
            ) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            }
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                profileList
                if preview.profiles.count > 1 {
                    let docBreakdown = preview.actionBreakdown(skipMissingApps: skipMissingApps)
                    if docBreakdown.totalCount > 0 {
                        documentActionsSummary(docBreakdown)
                    }
                }
                if preview.hasMissingApps {
                    missingAppsToggle
                }
            }
            .padding(18)
            Divider()
            HaloSheetFooter {
                HStack(spacing: 8) {
                    Button("Cancel", action: cancelImport)
                        .compatGlassButtonStyle()
                        .keyboardShortcut(.cancelAction)
                        .disabled(!canFinishImport)
                    Button("Import", action: submitImport)
                        .compatGlassProminentButtonStyle()
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canFinishImport)
                }
                .compatGlassEffectContainer(spacing: 8)
            }
        }
        .frame(width: 480)
        .frame(minHeight: 340, maxHeight: 560)
        .onAppear {
            canRunMetadataWarmup = effectiveCanRunMetadataWarmup
        }
        .onDisappear {
            canRunMetadataWarmup = false
        }
        .compatOnChange(of: effectiveCanRunMetadataWarmup) { canRun in
            canRunMetadataWarmup = canRun
        }
        .task(id: metadataWarmupKey) {
            await loadInstalledAppMetadata(for: metadataWarmupKey)
        }
    }

    private func cachedDisplayName(for bundleID: String) -> String {
        SettingsAppMetadataPolicy.displayNameOrFallback(
            forBundleID: bundleID,
            cachedNames: appNameCache
        )
    }

    private func loadInstalledAppMetadata(for key: MetadataWarmupKey) async {
        guard key.canRun else {
            canRunMetadataWarmup = false
            return
        }
        guard !Task.isCancelled,
              !didFinish,
              SettingsWindowVisibilityPolicy.shouldRunImportPreviewMetadataWarmup(
                  isWindowOpen: SettingsToastCenter.shared.isHostVisible,
                  isMiniaturized: SettingsToastCenter.shared.isHostMiniaturized,
                  isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended,
                  hasHydratedCurrentImport: hydratedPendingID == key.pendingID
              )
        else { return }
        canRunMetadataWarmup = true

        let uniqueBundleIDs = SettingsAppMetadataPolicy.normalizedMetadataBundleIDs(
            preview.profiles.flatMap(\.installedBundleIDs)
        )
        guard !uniqueBundleIDs.isEmpty else {
            appNameCache = [:]
            appIconCache = [:]
            hydratedPendingID = key.pendingID
            return
        }

        let worker = Task.detached(priority: .userInitiated) { () -> (names: [String: String], installedIDs: [String]) in
            var names: [String: String] = [:]
            var installedIDs: [String] = []
            names.reserveCapacity(uniqueBundleIDs.count)
            installedIDs.reserveCapacity(uniqueBundleIDs.count)
            for bundleID in uniqueBundleIDs {
                if Task.isCancelled { return ([:], []) }
                if let url = AppIconResolver.liveApplicationURL(for: bundleID) {
                    if let validName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                        candidate: AppIconResolver.localizedAppName(for: url),
                        forBundleID: bundleID
                    ) {
                        names[bundleID] = validName
                    }
                    AppIconResolver.prefetchIcon(bundleID: bundleID, url: url)
                    installedIDs.append(bundleID)
                }
            }
            return (names, installedIDs)
        }
        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }

        guard !Task.isCancelled,
              !didFinish,
              canRunMetadataWarmup,
              SettingsWindowVisibilityPolicy.shouldRunImportPreviewMetadataWarmup(
                  isWindowOpen: SettingsToastCenter.shared.isHostVisible,
                  isMiniaturized: SettingsToastCenter.shared.isHostMiniaturized,
                  isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended,
                  hasHydratedCurrentImport: hydratedPendingID == key.pendingID
              )
        else { return }
        var resolvedIcons: [String: NSImage] = [:]
        resolvedIcons.reserveCapacity(result.installedIDs.count)
        for bundleID in result.installedIDs {
            if let icon = AppIconResolver.cachedIcon(for: bundleID) {
                resolvedIcons[bundleID] = icon
            }
        }
        appNameCache = result.names
        appIconCache = resolvedIcons
        hydratedPendingID = key.pendingID
    }

    private var headerSubtitle: String {
        let countKey = preview.profiles.count == 1 ? "%d profile" : "%d profiles"
        let countText = String(format: NSLocalizedString(countKey, comment: ""), preview.profiles.count)
        return "\(pending.sourceFilename) · \(countText)"
    }

    private func documentActionsSummary(_ breakdown: ActionImportBreakdown) -> some View {
        let text = breakdown.skippedExistingCount > 0
            ? customActionBreakdownText(breakdown)
            : customActionCountText(breakdown.willAddCount)
        return HStack(spacing: 8) {
            statusPill(
                systemImage: "bolt.circle.fill",
                text: text,
                color: breakdown.willAddCount > 0 ? .accentColor : .secondary,
                singleLine: breakdown.skippedExistingCount == 0
            )
            Spacer(minLength: 0)
        }
        .help(Text("Custom actions are added only for apps that have none on this Mac. AppleScript actions are never imported."))
    }

    private var profileList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(preview.profiles) { entry in
                    profileCard(entry)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func profileCard(_ entry: ProfileImportPreview.ProfileEntry) -> some View {
        let actionBreakdown = entry.actionBreakdown(skipMissingApps: skipMissingApps)
        let triggerBreakdown = entry.triggerBreakdown(skipMissingApps: skipMissingApps)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(entry.ambientTint?.swiftUIColor ?? Color.secondary.opacity(0.45))
                    .frame(width: 9, height: 9)
                    .accessibilityHidden(true)
                Text(entry.resolvedName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                if entry.slotSource == .runningDockApps {
                    quietMetaPill(
                        systemImage: "dock.rectangle",
                        text: NSLocalizedString("Open apps", comment: "")
                    )
                    .fixedSize()
                } else {
                    metaBadge(
                        String(format: NSLocalizedString("%d slots", comment: ""), entry.slotCount),
                        tint: .secondary
                    )
                    metaBadge(frequencyLabel(entry.frequencyProfile), tint: .secondary)
                }
            }

            if entry.spatialMemoryMode || entry.displayTrigger != .any || !triggerBreakdown.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    if entry.spatialMemoryMode {
                        quietMetaPill(
                            systemImage: "scope",
                            text: NSLocalizedString("Spatial memory mode", comment: "")
                        )
                    }
                    if let triggerText = displayTriggerLabel(entry.displayTrigger) {
                        if entry.willDropConflictingDisplayTrigger {
                            quietMetaPill(
                                systemImage: displayTriggerIcon(entry.displayTrigger),
                                text: String(
                                    format: NSLocalizedString(
                                        "%@ (skipped)",
                                        comment: "Import preview: display trigger badge suffix when skipped due to conflict"
                                    ),
                                    triggerText
                                ),
                                dimmed: true
                            )
                            .help(Text("Display trigger skipped — already assigned to another profile."))
                        } else {
                            quietMetaPill(
                                systemImage: displayTriggerIcon(entry.displayTrigger),
                                text: triggerText
                            )
                        }
                    }
                    if !triggerBreakdown.isEmpty {
                        if triggerBreakdown.hasConflicts {
                            quietMetaPill(
                                systemImage: "arrow.triangle.branch",
                                text: appTriggerCountText(triggerBreakdown.totalCount),
                                dimmed: triggerBreakdown.willAddCount == 0
                            )
                            .help(Text(verbatim: appTriggerConflictCaption(triggerBreakdown)))
                        } else {
                            quietMetaPill(
                                systemImage: "arrow.triangle.branch",
                                text: appTriggerCountText(triggerBreakdown.totalCount),
                                dimmed: triggerBreakdown.willAddCount == 0
                            )
                        }
                    }
                }
            }

            if entry.willDropConflictingDisplayTrigger {
                Text("Display trigger skipped — already assigned to another profile.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if triggerBreakdown.hasConflicts {
                Text(verbatim: appTriggerConflictCaption(triggerBreakdown))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if entry.resolvedName != entry.originalName {
                Text(String(
                    format: NSLocalizedString("Renamed from \"%@\" to avoid name conflict.", comment: ""),
                    entry.originalName
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            FlowLayout(spacing: 8, lineSpacing: 6) {
                statusPill(
                    systemImage: "checkmark.circle.fill",
                    text: String(
                        format: NSLocalizedString("%d installed", comment: ""),
                        entry.installedBundleIDs.count
                    ),
                    color: SettingsLayout.successInk
                )
                if !entry.missingBundleIDs.isEmpty {
                    statusPill(
                        systemImage: "exclamationmark.triangle.fill",
                        text: String(
                            format: NSLocalizedString("%d missing", comment: ""),
                            entry.missingBundleIDs.count
                        ),
                        color: SettingsLayout.warningInk
                    )
                }
                if actionBreakdown.totalCount > 0 && actionBreakdown.skippedExistingCount == 0 {
                    statusPill(
                        systemImage: "bolt.circle.fill",
                        text: customActionCountText(actionBreakdown.willAddCount),
                        color: actionBreakdown.willAddCount > 0 ? .accentColor : .secondary
                    )
                    .help(Text("Custom actions are added only for apps that have none on this Mac. AppleScript actions are never imported."))
                }
            }

            if actionBreakdown.totalCount > 0 && actionBreakdown.skippedExistingCount > 0 {
                statusPill(
                    systemImage: "bolt.circle.fill",
                    text: customActionBreakdownText(actionBreakdown),
                    color: actionBreakdown.willAddCount > 0 ? .accentColor : .secondary,
                    singleLine: false
                )
                .help(Text("Custom actions are added only for apps that have none on this Mac. AppleScript actions are never imported."))
            }

            if entry.totalAppCount == 0 {
                Group {
                    if entry.slotSource == .runningDockApps {
                        Text("Unpinned slots mirror apps currently open in the Dock in a stable order so positions don't jump.")
                    } else if entry.spatialMemoryMode {
                        Text("No pinned apps — unpinned slots stay open in spatial memory mode.")
                    } else {
                        Text("No pinned apps — empty slots fill automatically by frequency.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entry.installedBundleIDs, id: \.self) { bundleID in
                        HStack(spacing: 7) {
                            if let icon = appIconCache[bundleID.trimmingCharacters(in: .whitespacesAndNewlines)] {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 16, height: 16)
                                    .cornerRadius(3)
                                    .accessibilityHidden(true)
                            } else {
                                Image(systemName: "app.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16, height: 16)
                                    .accessibilityHidden(true)
                            }
                            Text(cachedDisplayName(for: bundleID))
                                .font(.system(size: 12))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(bundleID)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    ForEach(entry.missingBundleIDs, id: \.self) { bundleID in
                        HStack(spacing: 7) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(skipMissingApps ? Color.secondary : SettingsLayout.warningInk)
                                .frame(width: 16, height: 16)
                                .accessibilityHidden(true)
                            Text(bundleID)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(skipMissingApps ? .secondary : .primary)
                                .strikethrough(skipMissingApps)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(LocalizedStringKey(skipMissingApps ? "Will be skipped" : "Not installed"))
                                .font(.caption2)
                                .foregroundStyle(skipMissingApps ? Color.secondary : SettingsLayout.warningInk)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .settingsCardSurface(cornerRadius: SettingsRadius.control)
    }

    private var missingAppsToggle: some View {
        Toggle(isOn: $skipMissingApps) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Skip missing apps on import")
                    .font(HaloFont.captionMedium)
                Text("Leave empty slots instead of keeping references to apps not installed on this Mac.")
                    .font(HaloFont.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var compactPillChrome: SettingsSecondaryChromePolicy.CompactPillChrome {
        SettingsSecondaryChromePolicy.resolve(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        ).compactPill
    }

    private func metaBadge(_ text: String, tint: Color) -> some View {
        let isDark = colorScheme == .dark
        let isIncreasedContrast = colorSchemeContrast == .increased
        let pill = compactPillChrome
        let capsule = Capsule()
        let borderColor: Color = (pill.usesOpaqueBase || isIncreasedContrast)
            ? (isDark ? Color.white : Color.black).opacity(pill.borderOpacity)
            : SettingsLayout.groupStroke
        return Text(text)
            .font(HaloFont.micro)
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background {
                if pill.usesOpaqueBase {
                    ZStack {
                        capsule
                            .fill(Color(.sRGB, white: pill.opaqueBaseWhite, opacity: 1.0))
                            .allowsHitTesting(false)
                        capsule
                            .fill(Color.primary.opacity(pill.neutralFillOpacity))
                            .allowsHitTesting(false)
                    }
                } else {
                    capsule.fill(SettingsLayout.controlFill)
                }
            }
            .overlay(
                capsule
                    .strokeBorder(borderColor, lineWidth: pill.metaBorderWidth)
                    .allowsHitTesting(false)
            )
            .fixedSize()
    }

    private func quietMetaPill(systemImage: String, text: String, dimmed: Bool = false) -> some View {
        let isDark = colorScheme == .dark
        let isIncreasedContrast = colorSchemeContrast == .increased
        let pill = compactPillChrome
        let capsule = Capsule()
        let borderColor: Color = (pill.usesOpaqueBase || isIncreasedContrast)
            ? (isDark ? Color.white : Color.black).opacity(pill.borderOpacity)
            : SettingsLayout.groupStroke
        return HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 9.5, weight: .medium))
                .accessibilityHidden(true)
            Text(text)
                .font(HaloFont.micro)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background {
            if pill.usesOpaqueBase {
                ZStack {
                    capsule
                        .fill(Color(.sRGB, white: pill.opaqueBaseWhite, opacity: 1.0))
                        .allowsHitTesting(false)
                    capsule
                        .fill(Color.primary.opacity(pill.neutralFillOpacity))
                        .allowsHitTesting(false)
                }
            } else {
                capsule.fill(SettingsLayout.controlFill)
            }
        }
        .overlay(
            capsule
                .strokeBorder(borderColor, lineWidth: pill.metaBorderWidth)
                .allowsHitTesting(false)
        )
        .opacity(dimmed ? 0.6 : 1)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func statusPill(
        systemImage: String,
        text: String,
        color: Color,
        singleLine: Bool = true
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 10.5))
                .accessibilityHidden(true)
            Text(text)
                .font(HaloFont.micro)
                .lineLimit(singleLine ? 1 : nil)
                .truncationMode(.tail)
        }
        .foregroundStyle(color)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func customActionCountText(_ count: Int) -> String {
        let key = count == 1 ? "%d custom action" : "%d custom actions"
        return String(format: NSLocalizedString(key, comment: "Import preview: safe custom actions bundled with a profile"), count)
    }

    private func customActionBreakdownText(_ breakdown: ActionImportBreakdown) -> String {
        let totalText = customActionCountText(breakdown.totalCount)
        let mergeText = String(
            format: NSLocalizedString(
                "%d will be added · %d skipped (already configured)",
                comment: "Import preview: custom actions merge breakdown"
            ),
            breakdown.willAddCount,
            breakdown.skippedExistingCount
        )
        return "\(totalText) · \(mergeText)"
    }

    private func appTriggerCountText(_ count: Int) -> String {
        if count == 1 {
            return String(
                format: NSLocalizedString(
                    "%d app trigger",
                    comment: "Import preview: singular app auto-switch trigger count pill"
                ),
                count
            )
        }
        return String(
            format: NSLocalizedString(
                "%d app triggers",
                comment: "Import preview: plural app auto-switch trigger count pill"
            ),
            count
        )
    }

    private func appTriggerConflictCaption(_ breakdown: TriggerImportBreakdown) -> String {
        if breakdown.willAddCount == 0 {
            if breakdown.skippedConflictingCount == 1 {
                return String(
                    format: NSLocalizedString(
                        "%d app trigger skipped — already assigned to another profile.",
                        comment: "Import preview: all app triggers skipped (singular)"
                    ),
                    breakdown.skippedConflictingCount
                )
            }
            return String(
                format: NSLocalizedString(
                    "%d app triggers skipped — already assigned to another profile.",
                    comment: "Import preview: all app triggers skipped (plural)"
                ),
                breakdown.skippedConflictingCount
            )
        }
        return String(
            format: NSLocalizedString(
                "%d of %d app triggers skipped — already assigned to another profile.",
                comment: "Import preview: some app triggers skipped due to conflicts"
            ),
            breakdown.skippedConflictingCount,
            breakdown.totalCount
        )
    }

    private func displayTriggerLabel(_ trigger: ProfileDisplayTrigger) -> String? {
        switch trigger {
        case .any:
            return nil
        case .builtInOnly:
            return NSLocalizedString("Built-in display only", comment: "")
        case .externalDisplay:
            return NSLocalizedString("External display connected", comment: "")
        }
    }

    private func displayTriggerIcon(_ trigger: ProfileDisplayTrigger) -> String {
        switch trigger {
        case .any:
            return "display"
        case .builtInOnly:
            return "laptopcomputer"
        case .externalDisplay:
            return "display"
        }
    }

    private func frequencyLabel(_ profile: FrequencyProfile) -> String {
        switch profile {
        case .mfuOnly:  return NSLocalizedString("MFU", comment: "")
        case .balanced: return NSLocalizedString("Balanced", comment: "")
        case .mruOnly:  return NSLocalizedString("MRU", comment: "")
        }
    }
}

// MARK: - Config Doctor Sheet

struct ConfigDoctorSheet: View {
    @ObservedObject var prefs: AppPreferences
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var chromePolicy: SettingsSecondaryChromePolicy {
        SettingsSecondaryChromePolicy.resolve(
            isDark: colorScheme == .dark,
            highContrast: colorSchemeContrast == .increased,
            reduceTransparency: reduceTransparency
        )
    }

    @State private var report = ConfigDoctorReport(findings: [])
    @State private var reportEpoch: UInt64 = 0
    @State private var hasCompletedInitialScan = false
    @State private var isScanning = false
    @State private var isApplyingCleanup = false
    @State private var scanGeneration: UInt64 = 0
    @State private var scanTask: Task<Void, Never>?
    @State private var scanTaskID = UUID()
    @State private var cleanupTask: Task<Void, Never>?
    @State private var cleanupTaskID = UUID()
    @State private var pendingCleanup: CleanupTarget?
    @State private var lastCleanupCount: Int?
    @State private var isHostWindowOpen = true
    @State private var isHostCanRunDoctorScan = true
    @State private var needsRescanOnResume = false

    private var isWindowCurrentlyOpen: Bool {
        isWindowOpen && isHostWindowOpen && SettingsToastCenter.shared.isHostVisible
    }

    private var canRunDoctorScan: Bool {
        SettingsWindowVisibilityPolicy.shouldRunDoctorScan(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private var isDoctorScanCurrentlyAllowed: Bool {
        isHostCanRunDoctorScan && isWindowCurrentlyOpen
    }

    private var canInitiateDoctorCleanup: Bool {
        SettingsWindowVisibilityPolicy.canInitiateDoctorCleanup(
            isWindowOpen: isWindowCurrentlyOpen,
            isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
            isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended,
            isApplyingCleanup: isApplyingCleanup,
            isScanning: isScanning
        )
    }

    private struct CleanupTarget: Identifiable {
        let id = UUID()
        let categories: Set<ConfigDoctorCategory>
        let title: String
        let issueCount: Int
        let sessionEpoch: UInt64
    }

    private var showScanningState: Bool {
        isScanning || isApplyingCleanup || !hasCompletedInitialScan
    }

    private var canDismissDoctorSheet: Bool {
        ConfigDoctorSheetInteractionPolicy.canDismissSheet(
            isApplyingCleanup: isApplyingCleanup,
            hasPendingCleanup: pendingCleanup != nil
        )
    }

    private var canRescanDoctor: Bool {
        ConfigDoctorSheetInteractionPolicy.canRescan(
            canRunDoctorScan: canRunDoctorScan,
            isScanning: isScanning,
            isApplyingCleanup: isApplyingCleanup,
            hasPendingCleanup: pendingCleanup != nil
        )
    }

    private var canRescanDoctorLive: Bool {
        let canScanLive = SettingsWindowVisibilityPolicy.shouldRunDoctorScan(
            isWindowOpen: isWindowCurrentlyOpen,
            isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
            isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended
        )
        return ConfigDoctorSheetInteractionPolicy.canRescan(
            canRunDoctorScan: canScanLive,
            isScanning: isScanning,
            isApplyingCleanup: isApplyingCleanup,
            hasPendingCleanup: pendingCleanup != nil
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HaloSheetHeader(
                "Config Doctor",
                subtitle: NSLocalizedString(
                    "Inspects profiles, actions, and excluded apps for broken references on this Mac.",
                    comment: ""
                )
            ) {
                let healthy = !showScanningState && report.isHealthy
                Image(systemName: healthy ? "checkmark.seal.fill" : "stethoscope")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(healthy ? SettingsLayout.successInk : Color.accentColor)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            }

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                if let fixed = lastCleanupCount, fixed > 0 {
                    let bannerShape = RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
                    let banner = chromePolicy.doctorBanner
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(SettingsLayout.successInk)
                            .accessibilityHidden(true)
                        Text(cleanupConfirmationText(fixed))
                            .font(HaloFont.captionMedium)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background {
                        if banner.usesOpaqueBase {
                            ZStack {
                                bannerShape
                                    .fill(Color(.sRGB, white: banner.opaqueBaseWhite, opacity: 1.0))
                                    .allowsHitTesting(false)
                                bannerShape
                                    .fill(SettingsLayout.successInk.opacity(banner.tintFillOpacity))
                                    .allowsHitTesting(false)
                            }
                        } else {
                            bannerShape
                                .fill(SettingsLayout.successInk.opacity(banner.tintFillOpacity))
                        }
                    }
                    .overlay(
                        bannerShape
                            .strokeBorder(
                                SettingsLayout.successInk.opacity(banner.healthyBorderOpacity),
                                lineWidth: banner.borderWidth
                            )
                            .allowsHitTesting(false)
                    )
                }

                if showScanningState {
                    scanningState
                } else if report.isHealthy {
                    healthyEmptyState
                } else {
                    issuesSummaryBar
                    issuesList
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HaloSheetFooter {
                Button("Rescan") {
                    guard canRescanDoctorLive else { return }
                    lastCleanupCount = nil
                    rescan()
                }
                .compatGlassButtonStyle()
                .keyboardShortcut(canRescanDoctor ? KeyboardShortcut("r", modifiers: .command) : nil)
                .disabled(!canRescanDoctor)
                .help(Text(verbatim: "\(NSLocalizedString("Rescan", comment: "")) (⌘R)"))
            } trailing: {
                Button("Done") {
                    guard canDismissDoctorSheet else { return }
                    dismiss()
                }
                .compatGlassProminentButtonStyle()
                .disabled(!canDismissDoctorSheet)
                .keyboardShortcut(canDismissDoctorSheet ? .defaultAction : nil)
            }
        }
        .frame(width: 520, height: 470)
        .interactiveDismissDisabled(!canDismissDoctorSheet)
        .background {
            Button(action: {
                guard canDismissDoctorSheet else { return }
                dismiss()
            }) {
                Color.clear.frame(width: 1, height: 1)
            }
            .keyboardShortcut(canDismissDoctorSheet ? .cancelAction : nil)
            .buttonStyle(.plain)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onAppear {
            isHostWindowOpen = isWindowOpen
            isHostCanRunDoctorScan = canRunDoctorScan
            rescan()
        }
        .onDisappear {
            isHostWindowOpen = SettingsToastCenter.shared.isHostVisible
            isHostCanRunDoctorScan = false
            teardownTransientState()
        }
        .compatOnChange(of: isWindowOpen) { open in
            isHostWindowOpen = open
            isHostCanRunDoctorScan = canRunDoctorScan
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                teardownTransientState()
            }
        }
        .compatOnChange(of: canRunDoctorScan) { canRun in
            isHostCanRunDoctorScan = canRun
            if !canRun {
                if isWindowOpen {
                    cancelInFlightScanForPause()
                } else {
                    needsRescanOnResume = false
                }
            } else if isWindowOpen && needsRescanOnResume && !isApplyingCleanup {
                needsRescanOnResume = false
                rescan()
            }
        }
        .alert(
            pendingCleanup?.title ?? "",
            isPresented: Binding(
                get: { pendingCleanup != nil },
                set: { if !$0 { pendingCleanup = nil } }
            ),
            presenting: pendingCleanup
        ) { target in
            Button("Cancel", role: .cancel) { pendingCleanup = nil }
            Button("Clean up", role: .destructive) {
                pendingCleanup = nil
                performCleanup(target)
            }
        } message: { target in
            Text(cleanupAlertMessage(target.issueCount))
        }
    }

    private var scanningState: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
            Text("Scanning configuration…")
                .font(HaloFont.bodyMedium)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var healthyEmptyState: some View {
        SettingsEmptyState(
            systemImage: "checkmark.seal.fill",
            title: "All healthy",
            message: "No missing apps, duplicate pins, or stale references were found."
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var issuesSummaryBar: some View {
        let bannerShape = RoundedRectangle(cornerRadius: SettingsRadius.control, style: .continuous)
        let banner = chromePolicy.doctorBanner
        return HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(SettingsLayout.warningInk)
                .accessibilityHidden(true)
            Text(issueCountLabel(report.issueCount))
                .font(HaloFont.bodyMedium)
            Spacer(minLength: 8)
            Button("Fix all") {
                guard canInitiateDoctorCleanup, pendingCleanup == nil else { return }
                pendingCleanup = CleanupTarget(
                    categories: Set(report.nonEmptyCategories),
                    title: NSLocalizedString("Fix all configuration issues?", comment: ""),
                    issueCount: report.issueCount,
                    sessionEpoch: reportEpoch
                )
            }
            .compatGlassProminentButtonStyle()
            .controlSize(.small)
            .disabled(!canInitiateDoctorCleanup || pendingCleanup != nil)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            if banner.usesOpaqueBase {
                ZStack {
                    bannerShape
                        .fill(Color(.sRGB, white: banner.opaqueBaseWhite, opacity: 1.0))
                        .allowsHitTesting(false)
                    bannerShape
                        .fill(SettingsLayout.warningInk.opacity(banner.tintFillOpacity))
                        .allowsHitTesting(false)
                }
            } else {
                bannerShape
                    .fill(SettingsLayout.warningInk.opacity(banner.tintFillOpacity))
            }
        }
        .overlay(
            bannerShape
                .strokeBorder(
                    SettingsLayout.warningInk.opacity(banner.warningBorderOpacity),
                    lineWidth: banner.borderWidth
                )
                .allowsHitTesting(false)
        )
    }

    private var issuesList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(report.nonEmptyCategories, id: \.self) { category in
                    let items = report.findings(in: category)
                    categoryCard(category, findings: items)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func categoryCard(
        _ category: ConfigDoctorCategory,
        findings: [ConfigDoctorFinding]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: categoryIcon(category))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SettingsLayout.warningInk)
                    .accessibilityHidden(true)
                Text(categoryTitle(category))
                    .font(HaloFont.sectionTitle)
                let isDark = colorScheme == .dark
                let pill = chromePolicy.compactPill
                let capsule = Capsule()
                Text("\(findings.count)")
                    .font(HaloFont.monoCaption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background {
                        if pill.usesOpaqueBase {
                            ZStack {
                                capsule
                                    .fill(Color(.sRGB, white: pill.opaqueBaseWhite, opacity: 1.0))
                                    .allowsHitTesting(false)
                                capsule
                                    .fill(Color.primary.opacity(pill.neutralFillOpacity))
                                    .allowsHitTesting(false)
                            }
                        } else {
                            capsule.fill(SettingsLayout.controlFill)
                        }
                    }
                    .overlay {
                        if pill.badgeBorderWidth > 0 {
                            capsule
                                .strokeBorder(
                                    (isDark ? Color.white : Color.black).opacity(pill.badgeBorderOpacity),
                                    lineWidth: pill.badgeBorderWidth
                                )
                                .allowsHitTesting(false)
                        }
                    }
                Spacer(minLength: 8)
                Button("Fix") {
                    guard canInitiateDoctorCleanup, pendingCleanup == nil else { return }
                    pendingCleanup = CleanupTarget(
                        categories: [category],
                        title: String(
                            format: NSLocalizedString("Clean up %@?", comment: ""),
                            categoryTitle(category)
                        ),
                        issueCount: findings.count,
                        sessionEpoch: reportEpoch
                    )
                }
                .compatGlassButtonStyle()
                .controlSize(.small)
                .disabled(!canInitiateDoctorCleanup || pendingCleanup != nil)
                .accessibilityLabel(Text(verbatim: String(
                    format: NSLocalizedString("Fix %@", comment: "Config Doctor category Fix button accessibility label"),
                    categoryTitle(category)
                )))
            }

            VStack(alignment: .leading, spacing: 5) {
                ForEach(findings) { finding in
                    let isDisplayTrigger: Bool = {
                        if case .conflictingDisplayTrigger = finding { return true }
                        return false
                    }()
                    HStack(spacing: 8) {
                        Text(findingContext(finding))
                            .font(HaloFont.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(findingValueLabel(finding))
                            .font(isDisplayTrigger ? HaloFont.caption : HaloFont.monoCaption)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(isDisplayTrigger ? .tail : .middle)
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(12)
        .settingsCardSurface(cornerRadius: SettingsRadius.control)
    }

    private func cancelInFlightScanForPause() {
        pendingCleanup = nil
        let hadInFlightScan = scanTask != nil || isScanning
        if hadInFlightScan {
            SettingsToastCenter.shared.unregisterWindowScopedTask(id: scanTaskID)
            scanTask?.cancel()
            scanTask = nil
            scanTaskID = UUID()
            scanGeneration &+= 1
            isScanning = false
        }
        let hadInFlightCleanup = cleanupTask != nil || isApplyingCleanup
        if hadInFlightCleanup {
            SettingsToastCenter.shared.unregisterWindowScopedTask(id: cleanupTaskID)
            cleanupTask?.cancel()
            cleanupTask = nil
            cleanupTaskID = UUID()
            scanGeneration &+= 1
            isApplyingCleanup = false
        }
        if isWindowOpen && (hadInFlightScan || hadInFlightCleanup || !hasCompletedInitialScan) {
            needsRescanOnResume = true
        }
    }

    private func teardownTransientState() {
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: scanTaskID)
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: cleanupTaskID)
        scanGeneration &+= 1
        scanTaskID = UUID()
        cleanupTaskID = UUID()
        scanTask?.cancel()
        scanTask = nil
        cleanupTask?.cancel()
        cleanupTask = nil
        isScanning = false
        isApplyingCleanup = false
        pendingCleanup = nil
        needsRescanOnResume = false
    }

    private func performCleanup(_ target: CleanupTarget) {
        let startEpoch = target.sessionEpoch
        guard canInitiateDoctorCleanup,
              SettingsWindowVisibilityPolicy.shouldApplyDoctorCleanup(
                  isWindowOpen: isWindowCurrentlyOpen,
                  isTaskCancelled: false,
                  isMatchingGeneration: true,
                  startEpoch: startEpoch,
                  currentEpoch: SettingsToastCenter.shared.hostSessionEpoch,
                  isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
                  isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended
              ) else { return }
        let currentReport = report
        let candidateInstallBundleIDs = ConfigDoctor.candidateInstallCheckBundleIDs(
            in: currentReport,
            categories: target.categories
        )

        var candidatePaths: [String] = []
        if target.categories.contains(.brokenActionPayloads) {
            let brokenFolderActionIDs = Set(currentReport.findings.compactMap { finding -> UUID? in
                if case .brokenActionPayload(_, let actionID, _, .openFolder) = finding {
                    return actionID
                }
                return nil
            })
            var seenPaths = Set<String>()
            for actions in prefs.allActionBindings.values {
                for action in actions where action.kind == .openFolder && brokenFolderActionIDs.contains(action.id) {
                    if let path = ActionExecutor.folderURL(from: action.payload)?.path,
                       seenPaths.insert(path).inserted {
                        candidatePaths.append(path)
                    }
                }
            }
        }

        if candidateInstallBundleIDs.isEmpty && candidatePaths.isEmpty {
            guard SettingsWindowVisibilityPolicy.shouldApplyDoctorCleanup(
                isWindowOpen: isWindowCurrentlyOpen,
                isTaskCancelled: false,
                isMatchingGeneration: true,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch,
                isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
                isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended
            ) else { return }
            let result = ConfigDoctor.applyCleanup(
                report: currentReport,
                categories: target.categories,
                to: prefs,
                isAppInstalled: { _ in true },
                doesPathExist: { _ in true }
            )
            lastCleanupCount = result.totalFixed
            if SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                isWindowOpen: isWindowCurrentlyOpen,
                isTaskCancelled: false,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
            ) {
                if isDoctorScanCurrentlyAllowed {
                    rescan()
                } else {
                    needsRescanOnResume = true
                }
            }
            return
        }

        SettingsToastCenter.shared.unregisterWindowScopedTask(id: scanTaskID)
        scanTask?.cancel()
        scanTask = nil
        scanTaskID = UUID()
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: cleanupTaskID)
        cleanupTask?.cancel()
        scanGeneration &+= 1
        let generation = scanGeneration
        let taskID = UUID()
        cleanupTaskID = taskID
        isScanning = false
        isApplyingCleanup = true
        let bundleIDsToProbe = candidateInstallBundleIDs
        let pathsToProbe = candidatePaths
        let task = Task { @MainActor in
            defer {
                SettingsToastCenter.shared.unregisterWindowScopedTask(id: taskID)
                if cleanupTaskID == taskID {
                    isApplyingCleanup = false
                    cleanupTask = nil
                }
            }
            guard SettingsWindowVisibilityPolicy.shouldApplyDoctorCleanup(
                isWindowOpen: isWindowCurrentlyOpen,
                isTaskCancelled: Task.isCancelled,
                isMatchingGeneration: scanGeneration == generation && cleanupTaskID == taskID,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch,
                isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
                isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended
            ) else { return }
            let probeWorker = Task.detached(priority: .userInitiated) { () -> (installStatus: [String: Bool], pathStatus: [String: Bool]) in
                var installStatus: [String: Bool] = [:]
                installStatus.reserveCapacity(bundleIDsToProbe.count)
                for bundleID in bundleIDsToProbe {
                    if Task.isCancelled { return (installStatus, [:]) }
                    installStatus[bundleID] = ProfileTransferUI.isAppInstalled(bundleID)
                }

                var pathStatus: [String: Bool] = [:]
                pathStatus.reserveCapacity(pathsToProbe.count)
                for path in pathsToProbe {
                    if Task.isCancelled { return (installStatus, pathStatus) }
                    pathStatus[path] = NSWorkspaceActionRuntime.isPlainDirectory(atPath: path)
                }
                return (installStatus, pathStatus)
            }
            let probeResult = await withTaskCancellationHandler {
                await probeWorker.value
            } onCancel: {
                probeWorker.cancel()
            }
            guard SettingsWindowVisibilityPolicy.shouldApplyDoctorCleanup(
                isWindowOpen: isWindowCurrentlyOpen,
                isTaskCancelled: Task.isCancelled,
                isMatchingGeneration: scanGeneration == generation && cleanupTaskID == taskID,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch,
                isMiniaturized: isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized,
                isSystemSuspended: isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended
            ) else { return }
            let result = ConfigDoctor.applyCleanup(
                report: currentReport,
                categories: target.categories,
                to: prefs,
                isAppInstalled: { probeResult.installStatus[$0] ?? true },
                doesPathExist: { probeResult.pathStatus[$0] ?? true }
            )
            lastCleanupCount = result.totalFixed
            if cleanupTaskID == taskID {
                isApplyingCleanup = false
                cleanupTask = nil
            }
            guard SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                isWindowOpen: isWindowCurrentlyOpen,
                isTaskCancelled: Task.isCancelled,
                isMatchingTaskID: cleanupTaskID == taskID,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
            ) else { return }
            if isDoctorScanCurrentlyAllowed {
                rescan()
            } else {
                needsRescanOnResume = true
            }
        }
        cleanupTask = task
        SettingsToastCenter.shared.registerWindowScopedTask(id: taskID) {
            task.cancel()
        }
    }

    private func rescan() {
        guard isWindowCurrentlyOpen else { return }
        guard isDoctorScanCurrentlyAllowed else {
            needsRescanOnResume = true
            return
        }
        needsRescanOnResume = false
        let startEpoch = SettingsToastCenter.shared.hostSessionEpoch
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: cleanupTaskID)
        cleanupTask?.cancel()
        cleanupTask = nil
        cleanupTaskID = UUID()
        isApplyingCleanup = false
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: scanTaskID)
        scanTask?.cancel()
        scanGeneration &+= 1
        let generation = scanGeneration
        let taskID = UUID()
        scanTaskID = taskID
        let profiles = prefs.profiles
        let actions = prefs.allActionBindings
        let whitelist = prefs.whitelistedBundleIDs
        isScanning = true
        let task = Task { @MainActor in
            defer {
                SettingsToastCenter.shared.unregisterWindowScopedTask(id: taskID)
                if scanTaskID == taskID {
                    isScanning = false
                    scanTask = nil
                }
            }
            guard isDoctorScanCurrentlyAllowed,
                  SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                      isWindowOpen: isWindowCurrentlyOpen,
                      isTaskCancelled: Task.isCancelled,
                      isMatchingTaskID: scanGeneration == generation && scanTaskID == taskID,
                      startEpoch: startEpoch,
                      currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
                  ) else { return }
            let scanWorker = Task.detached(priority: .userInitiated) { () -> ConfigDoctorReport in
                var installedCache: [String: Bool] = [:]
                return ConfigDoctor.diagnose(
                    profiles: profiles,
                    actions: actions,
                    whitelist: whitelist,
                    isAppInstalled: { bundleID in
                        if let cached = installedCache[bundleID] {
                            return cached
                        }
                        let installed = ProfileTransferUI.isAppInstalled(bundleID)
                        installedCache[bundleID] = installed
                        return installed
                    },
                    doesPathExist: { NSWorkspaceActionRuntime.isPlainDirectory(atPath: $0) },
                    isCancelled: { Task.isCancelled }
                )
            }
            let diagnosed = await withTaskCancellationHandler {
                await scanWorker.value
            } onCancel: {
                scanWorker.cancel()
            }
            guard isDoctorScanCurrentlyAllowed,
                  SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                      isWindowOpen: isWindowCurrentlyOpen,
                      isTaskCancelled: Task.isCancelled,
                      isMatchingTaskID: scanGeneration == generation && scanTaskID == taskID,
                      startEpoch: startEpoch,
                      currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
                  ) else { return }
            report = diagnosed
            reportEpoch = startEpoch
            hasCompletedInitialScan = true
        }
        scanTask = task
        SettingsToastCenter.shared.registerWindowScopedTask(id: taskID) {
            task.cancel()
        }
    }

    private func categoryIcon(_ category: ConfigDoctorCategory) -> String {
        switch category {
        case .missingPinnedApps:    return "pin.slash"
        case .duplicatePins:        return "square.on.square"
        case .staleOverflowPins:    return "tray.full"
        case .missingTriggers:      return "arrow.triangle.2.circlepath"
        case .conflictingTriggers:  return "arrow.triangle.branch"
        case .missingActionTargets: return "bolt.slash"
        case .missingWhitelistApps: return "shield.slash"
        case .brokenActionPayloads: return "bolt.trianglebadge.exclamationmark"
        }
    }

    private func categoryTitle(_ category: ConfigDoctorCategory) -> String {
        switch category {
        case .missingPinnedApps:
            return NSLocalizedString("Missing pinned apps", comment: "")
        case .duplicatePins:
            return NSLocalizedString("Duplicate pins", comment: "")
        case .staleOverflowPins:
            return NSLocalizedString("Stale overflow pins", comment: "")
        case .missingTriggers:
            return NSLocalizedString("Missing auto-switch triggers", comment: "")
        case .conflictingTriggers:
            return NSLocalizedString("Conflicting auto-switch rules", comment: "")
        case .missingActionTargets:
            return NSLocalizedString("Orphaned action bindings", comment: "")
        case .missingWhitelistApps:
            return NSLocalizedString("Missing excluded apps", comment: "")
        case .brokenActionPayloads:
            return NSLocalizedString("Broken action folders & links", comment: "")
        }
    }

    private func findingContext(_ finding: ConfigDoctorFinding) -> String {
        switch finding {
        case .missingPinnedApp(_, let profileName, let slotIndex, _):
            return String(
                format: NSLocalizedString("%@ · Slot %d", comment: ""),
                profileName,
                slotIndex + 1
            )
        case .duplicatePin(_, let profileName, let slotIndices, _):
            let slots = slotIndices.map { "#\($0 + 1)" }.joined(separator: ", ")
            return String(
                format: NSLocalizedString("%@ · Slots %@", comment: ""),
                profileName,
                slots
            )
        case .staleOverflowPin(_, let profileName, _):
            return String(
                format: NSLocalizedString("%@ · Overflow", comment: ""),
                profileName
            )
        case .missingTrigger(_, let profileName, _):
            return String(
                format: NSLocalizedString("%@ · Auto-switch rule", comment: ""),
                profileName
            )
        case .conflictingAppTrigger(_, let profileName, let ownerProfileName, _),
             .conflictingDisplayTrigger(_, let profileName, let ownerProfileName, _):
            return String(
                format: NSLocalizedString("%@ · Owned by %@", comment: ""),
                profileName,
                ownerProfileName
            )
        case .missingActionTarget:
            return NSLocalizedString("Action Arc", comment: "")
        case .missingWhitelistApp:
            return NSLocalizedString("Excluded Apps", comment: "")
        case .brokenActionPayload(_, _, let actionLabel, let kind):
            let key = kind == .openFolder ? "%@ · Missing folder" : "%@ · Invalid link"
            return String(format: NSLocalizedString(key, comment: ""), actionLabel)
        }
    }

    private func findingValueLabel(_ finding: ConfigDoctorFinding) -> String {
        switch finding {
        case .conflictingDisplayTrigger(_, _, _, let trigger):
            switch trigger {
            case .any:
                return NSLocalizedString("Any display", comment: "")
            case .builtInOnly:
                return NSLocalizedString("Built-in display only", comment: "")
            case .externalDisplay:
                return NSLocalizedString("External display connected", comment: "")
            }
        default:
            return finding.bundleID
        }
    }

    private func issueCountLabel(_ count: Int) -> String {
        let key = count == 1 ? "%d issue found" : "%d issues found"
        return String(format: NSLocalizedString(key, comment: ""), count)
    }

    private func cleanupConfirmationText(_ count: Int) -> String {
        let key = count == 1 ? "Cleaned up %d issue." : "Cleaned up %d issues."
        return String(format: NSLocalizedString(key, comment: ""), count)
    }

    private func cleanupAlertMessage(_ count: Int) -> String {
        let key = count == 1
            ? "This will remove %d broken or stale reference. Valid pins, actions, and settings are unaffected."
            : "This will remove %d broken or stale references. Valid pins, actions, and settings are unaffected."
        return String(format: NSLocalizedString(key, comment: ""), count)
    }
}
