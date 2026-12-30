import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
import HaloCore
import HaloUI

// MARK: - Window-Scoped Profile Card Export Coordinator

private struct ProfileCardExportSnapshot {
    let profile: BindingProfile
    let model: ProfileCardModel
    let bundleIDsBySlot: [Int: String]
    let cachedIcons: [Int: NSImage]
    let theme: ProfileCardTheme
    let capturedRunningDockIDs: [String]?
    let capturedRunningDockRevision: Int?
    let needsRunningDockScan: Bool
    let hadMissingColors: Bool
    let capturedMissingColorCount: Int
    let hadMissingNames: Bool
    let capturedMissingNameCount: Int
    let fallbackExtractedColors: [String: IdentityColor?]
    let fallbackResolvedNames: [String: String]
}

private struct ProfileCardExportSyncUpdate {
    let profile: BindingProfile
    let scannedRunningDockIDs: [String]?
    let scannedRunningDockRevision: Int?
    let newlyExtractedColors: [String: IdentityColor?]
    let newlyResolvedNames: [String: String]
    let rebuiltModel: ProfileCardModel?
    let rebuiltBundleIDsBySlot: [Int: String]?
    let rebuiltIconsBySlot: [Int: NSImage]?
}

/// Shared window-scoped coordinator for `ProfileCardSheet` clipboard copies
/// and Retina PNG saves so:
/// 1. In-flight busy state survives sheet dismissal and reopen (preventing
///    overlapping PNG disk writes or `NSPasteboard` races).
/// 2. Minimizing Settings or locking/suspending the system cancels active
///    slow-path clipboard copies even after the sheet has been dismissed,
///    while allowing confirmed PNG saves to finish cleanly while Settings
///    remains open.
/// 3. Closing the Settings window cancels any active export (`.clipboardCopy`
///    or `.savePNG`) and synchronously resets coordinator state.
/// 4. Completion and error feedback inspect live mounted-sheet and Settings
///    window state rather than destroyed SwiftUI view `@State`.
@MainActor
private final class ProfileCardExportCoordinator: ObservableObject {
    static let shared = ProfileCardExportCoordinator()

    struct ConfirmationEvent: Equatable {
        let nonce: UInt64
        let kind: ProfileCardExportKind
        let sheetID: UUID
    }

    @Published private(set) var activeKind: ProfileCardExportKind?
    @Published private(set) var isPresentingSavePanel = false
    @Published private(set) var confirmationEvent: ConfirmationEvent?

    private var exportTask: Task<Void, Never>?
    private var activeTaskID = UUID()
    private var mountedSheetIDs: Set<UUID> = []
    private var confirmationNonce: UInt64 = 0
    private var cancellables: Set<AnyCancellable> = []

    private init() {
        let toast = SettingsToastCenter.shared
        Publishers.CombineLatest(toast.$isHostMiniaturized, toast.$isHostSystemSuspended)
            .dropFirst()
            .sink { [weak self] isMiniaturized, isSystemSuspended in
                self?.handleHostPauseChange(
                    isMiniaturized: isMiniaturized,
                    isSystemSuspended: isSystemSuspended
                )
            }
            .store(in: &cancellables)
    }

    var isExportBusy: Bool {
        activeKind != nil
    }

    var isAnySheetVisible: Bool {
        !mountedSheetIDs.isEmpty
    }

    func isSheetMounted(_ sheetID: UUID) -> Bool {
        mountedSheetIDs.contains(sheetID)
    }

    func sheetDidAppear(id: UUID) {
        mountedSheetIDs.insert(id)
    }

    func sheetDidDisappear(id: UUID) {
        mountedSheetIDs.remove(id)
    }

    func handleHostPauseChange(isMiniaturized: Bool, isSystemSuspended: Bool) {
        guard ProfileCardExportLifecyclePolicy.shouldCancelActiveExportOnPause(
            activeKind: activeKind,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended
        ) else { return }
        cancelActiveExport()
    }

    func cancelActiveExport() {
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: activeTaskID)
        exportTask?.cancel()
        exportTask = nil
        activeTaskID = UUID()
        activeKind = nil
    }

    // MARK: - Pure Data & Off-Main Helpers

    static func buildCardData(
        for source: BindingProfile,
        runningDockIDs: [String]?,
        fallbackExtractedColors: [String: IdentityColor?],
        fallbackResolvedNames: [String: String]
    ) -> (model: ProfileCardModel, bundleIDsBySlot: [Int: String], iconsBySlot: [Int: NSImage]) {
        let tagline = NSLocalizedString("Halo · Radial Launcher for macOS", comment: "")

        if let delegate = NSApp.delegate as? AppDelegate {
            let snapshot = delegate.wheelSnapshot(
                profile: source,
                runningDockBundleIDs: source.slotSource == .runningDockApps ? (runningDockIDs ?? []) : nil,
                cachedColorsOnly: true
            )
            var iconsBySlot: [Int: NSImage] = [:]
            var bundleIDsBySlot: [Int: String] = [:]
            for (position, slot) in snapshot.slots.enumerated() {
                guard let bundleID = slot.app?.bundleID else { continue }
                bundleIDsBySlot[position] = bundleID
                if let icon = AppIconResolver.cachedIcon(for: bundleID) {
                    iconsBySlot[position] = icon
                }
            }
            let built = ProfileCardModel.build(
                profile: source,
                snapshot: snapshot,
                footerTagline: tagline
            )
            return (built, bundleIDsBySlot, iconsBySlot)
        }

        var iconsBySlot: [Int: NSImage] = [:]
        var bundleIDsBySlot: [Int: String] = [:]

        let clampedCount = max(4, min(12, source.slotCount))
        for index in 0..<clampedCount {
            guard index < source.pinnedBundleIDs.count,
                  let raw = source.pinnedBundleIDs[index]
            else { continue }
            let bundleID = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty else { continue }
            bundleIDsBySlot[index] = bundleID
            if let icon = AppIconResolver.cachedIcon(for: bundleID) {
                iconsBySlot[index] = icon
            }
        }

        let built = ProfileCardModel.build(
            profile: source,
            displayNameForBundleID: { bundleID in
                WheelSlotNameWarmupPolicy.normalizedDisplayName(
                    fallbackResolvedNames[bundleID],
                    for: bundleID
                ) ?? bundleID
            },
            extractedColorForBundleID: { bundleID in
                fallbackExtractedColors[bundleID] ?? nil
            },
            footerTagline: tagline
        )

        return (built, bundleIDsBySlot, iconsBySlot)
    }

    static func missingColorBundleIDs(
        for bundleIDsBySlot: [Int: String],
        profile: BindingProfile,
        fallbackExtractedColors: [String: IdentityColor?]
    ) -> [String] {
        let delegate = NSApp.delegate as? AppDelegate
        var seen = Set<String>()
        var missing: [String] = []
        for (_, bundleID) in bundleIDsBySlot.sorted(by: { $0.key < $1.key }) {
            guard profile.identityOverrides[bundleID] == nil,
                  fallbackExtractedColors[bundleID] == nil,
                  delegate?.hasCachedIdentityColor(for: bundleID) != true,
                  seen.insert(bundleID).inserted
            else { continue }
            missing.append(bundleID)
        }
        return missing
    }

    static func missingNameBundleIDs(
        for bundleIDsBySlot: [Int: String],
        fallbackResolvedNames: [String: String]
    ) -> [String] {
        let delegate = NSApp.delegate as? AppDelegate
        var seen = Set<String>()
        var missing: [String] = []
        for (_, rawBundleID) in bundleIDsBySlot.sorted(by: { $0.key < $1.key }) {
            let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty else { continue }
            if let delegate {
                guard !delegate.hasCachedName(for: bundleID) else { continue }
            } else {
                guard WheelSlotNameWarmupPolicy.normalizedDisplayName(
                    fallbackResolvedNames[bundleID],
                    for: bundleID
                ) == nil else { continue }
            }
            guard seen.insert(bundleID).inserted else { continue }
            missing.append(bundleID)
        }
        return missing
    }

    static func coldBundleIDs(for snapshot: ProfileCardExportSnapshot) -> [String] {
        var seen = Set<String>()
        var cold: [String] = []
        for (position, bundleID) in snapshot.bundleIDsBySlot.sorted(by: { $0.key < $1.key }) {
            if snapshot.cachedIcons[position] == nil,
               AppIconResolver.cachedIcon(for: bundleID) == nil,
               seen.insert(bundleID).inserted {
                cold.append(bundleID)
            }
        }
        return cold
    }

    static func scanRunningDockBundleIDsOffMain() async -> [String] {
        let worker = Task.detached(priority: .userInitiated) { () -> [String] in
            guard !Task.isCancelled else { return [] }
            return AppDelegate.orderedRunningDockBundleIDs()
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    static func warmupIconsColorsAndNamesOffMain(
        coldIconBundleIDs: [String],
        missingColorBundleIDs: [String],
        missingNameBundleIDs: [String]
    ) async -> (colors: [String: IdentityColor?], names: [String: String]) {
        guard !coldIconBundleIDs.isEmpty
            || !missingColorBundleIDs.isEmpty
            || !missingNameBundleIDs.isEmpty
        else { return ([:], [:]) }
        let worker = Task.detached(priority: .userInitiated) { () -> (colors: [String: IdentityColor?], names: [String: String]) in
            var extracted: [String: IdentityColor?] = [:]
            if !missingColorBundleIDs.isEmpty {
                let extractor = DominantColorExtractor()
                extracted.reserveCapacity(missingColorBundleIDs.count)
                for bundleID in missingColorBundleIDs {
                    if Task.isCancelled { return (extracted, [:]) }
                    guard let cg = AppIconResolver.cachedCGIcon(for: bundleID)
                        ?? AppIconResolver.cgIcon(for: bundleID)
                    else { continue }
                    extracted.updateValue(extractor.extract(from: cg), forKey: bundleID)
                }
            }
            var resolvedNames: [String: String] = [:]
            if !missingNameBundleIDs.isEmpty {
                resolvedNames.reserveCapacity(missingNameBundleIDs.count)
                for bundleID in missingNameBundleIDs {
                    if Task.isCancelled { return (extracted, resolvedNames) }
                    guard let url = AppIconResolver.applicationURL(for: bundleID) else { continue }
                    let localizedName = AppIconResolver.localizedAppName(for: url)
                    if let validName = WheelSlotNameWarmupPolicy.normalizedDisplayName(
                        localizedName,
                        for: bundleID
                    ) {
                        resolvedNames[bundleID] = validName
                    }
                }
            }
            for bundleID in coldIconBundleIDs {
                if Task.isCancelled { return (extracted, resolvedNames) }
                // `cgIcon` already populated the `NSImage` cache on a cold miss;
                // only prefetch entries still missing from `cachedIcon` (e.g.,
                // slots with warm `cgCache` or explicit colour overrides).
                if AppIconResolver.cachedIcon(for: bundleID) == nil {
                    AppIconResolver.prefetchIcon(bundleID: bundleID)
                }
            }
            return (extracted, resolvedNames)
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    static func renderRetinaCard(using snapshot: ProfileCardExportSnapshot) -> (image: NSImage, pngData: Data)? {
        var resolvedIcons = snapshot.cachedIcons
        for (position, bundleID) in snapshot.bundleIDsBySlot where resolvedIcons[position] == nil {
            if let icon = AppIconResolver.cachedIcon(for: bundleID) {
                resolvedIcons[position] = icon
            }
        }
        let canvas = ProfileCardCanvas(
            model: snapshot.model,
            slotIcons: resolvedIcons,
            theme: snapshot.theme
        )
        let renderer = ImageRenderer(content: canvas)
        renderer.proposedSize = ProposedViewSize(ProfileCardCanvas.cardSize)
        renderer.scale = 2.0

        guard let cgImage = renderer.cgImage else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        bitmap.size = ProfileCardCanvas.cardSize
        guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }
        let image = NSImage(size: ProfileCardCanvas.cardSize)
        image.addRepresentation(bitmap)
        return (image, pngData)
    }

    static func writeRenderedCardToPasteboard(_ rendered: (image: NSImage, pngData: Data)) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(rendered.pngData, forType: .png)
        if let tiffData = rendered.image.tiffRepresentation {
            item.setData(tiffData, forType: .tiff)
        }
        pasteboard.writeObjects([item])
        HaloLog.settings.info("Copied profile card image to clipboard (\(rendered.pngData.count) bytes)")
    }

    // MARK: - Coordinated Export Flows

    func copyCardToClipboard(
        originSheetID: UUID,
        snapshot: ProfileCardExportSnapshot,
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        onWarmupSync: (@MainActor (ProfileCardExportSyncUpdate) -> Void)?
    ) {
        let toast = SettingsToastCenter.shared
        let effectiveWindowOpen = isWindowOpen && toast.isHostVisible
        let effectiveMiniaturized = isMiniaturized || toast.isHostMiniaturized
        let effectiveSuspended = isSystemSuspended || toast.isHostSystemSuspended

        guard ProfileCardExportLifecyclePolicy.canStartExport(
            activeKind: activeKind,
            isPresentingSavePanel: isPresentingSavePanel,
            isWindowOpen: effectiveWindowOpen,
            isSheetVisible: isSheetMounted(originSheetID),
            isMiniaturized: effectiveMiniaturized,
            isSystemSuspended: effectiveSuspended,
            hasActiveModalWindow: NSApp?.modalWindow != nil
        ) else { return }

        let cold = Self.coldBundleIDs(for: snapshot)
        let missingColors = Self.missingColorBundleIDs(
            for: snapshot.bundleIDsBySlot,
            profile: snapshot.profile,
            fallbackExtractedColors: snapshot.fallbackExtractedColors
        )
        let missingNames = Self.missingNameBundleIDs(
            for: snapshot.bundleIDsBySlot,
            fallbackResolvedNames: snapshot.fallbackResolvedNames
        )

        // Fast path: all slot icons, running apps, OKLCH colors, and display
        // names are warm — render and copy synchronously so rapid ⌘C → Esc
        // never drops the clipboard write.
        if !snapshot.needsRunningDockScan && cold.isEmpty && missingColors.isEmpty && missingNames.isEmpty {
            guard let rendered = Self.renderRetinaCard(using: snapshot) else {
                HaloLog.settings.error("Failed to render profile card image for clipboard")
                deliverFeedback(
                    kind: .clipboardCopy,
                    isError: true,
                    originSheetID: originSheetID,
                    errorTitle: NSLocalizedString("Could not export profile card", comment: ""),
                    errorMessage: NSLocalizedString("Could not render the profile card image.", comment: "")
                )
                return
            }
            guard ProfileCardModel.shouldApplyClipboardCopySideEffect(
                isTaskCancelled: false,
                isMatchingTaskID: true,
                isWindowOpen: toast.isHostVisible,
                isMiniaturized: toast.isHostMiniaturized,
                isSystemSuspended: toast.isHostSystemSuspended
            ) else { return }
            Self.writeRenderedCardToPasteboard(rendered)
            deliverFeedback(
                kind: .clipboardCopy,
                isError: false,
                originSheetID: originSheetID
            )
            return
        }

        // Slow path: warm running Dock apps, cold icons, and missing OKLCH
        // colors off-main, then complete the user-initiated copy onto
        // NSPasteboard while Settings remains open and active, or cancel
        // cleanly if Settings closes, minimizes, or the session suspends
        // (even after the sheet has been dismissed).
        let startEpoch = toast.hostSessionEpoch
        toast.unregisterWindowScopedTask(id: activeTaskID)
        exportTask?.cancel()
        let taskID = UUID()
        activeTaskID = taskID
        activeKind = .clipboardCopy

        let task = Task { @MainActor [weak self] in
            defer {
                SettingsToastCenter.shared.unregisterWindowScopedTask(id: taskID)
                if let self, self.activeTaskID == taskID {
                    self.activeKind = nil
                    self.exportTask = nil
                }
            }
            guard let self,
                  self.canContinueClipboardCopy(taskID: taskID, startEpoch: startEpoch)
            else { return }

            let resolvedSnapshot = await self.resolveExportSnapshotOffMain(
                snapshot,
                originSheetID: originSheetID,
                onWarmupSync: onWarmupSync
            )
            guard self.canContinueClipboardCopy(taskID: taskID, startEpoch: startEpoch) else { return }

            guard let rendered = Self.renderRetinaCard(using: resolvedSnapshot) else {
                guard self.canContinueClipboardCopy(taskID: taskID, startEpoch: startEpoch) else { return }
                HaloLog.settings.error("Failed to render profile card image for clipboard")
                self.deliverFeedback(
                    kind: .clipboardCopy,
                    isError: true,
                    originSheetID: originSheetID,
                    errorTitle: NSLocalizedString("Could not export profile card", comment: ""),
                    errorMessage: NSLocalizedString("Could not render the profile card image.", comment: "")
                )
                return
            }

            guard self.canContinueClipboardCopy(taskID: taskID, startEpoch: startEpoch) else { return }
            Self.writeRenderedCardToPasteboard(rendered)
            self.deliverFeedback(
                kind: .clipboardCopy,
                isError: false,
                originSheetID: originSheetID
            )
        }
        exportTask = task
        toast.registerWindowScopedTask(id: taskID) { [weak self] in
            task.cancel()
            if let self, self.activeTaskID == taskID {
                self.activeKind = nil
                self.exportTask = nil
                self.activeTaskID = UUID()
            }
        }
    }

    func saveCardAsPNG(
        originSheetID: UUID,
        profileName: String,
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool,
        makeSnapshot: @MainActor () -> ProfileCardExportSnapshot,
        onWarmupSync: (@MainActor (ProfileCardExportSyncUpdate) -> Void)?
    ) {
        let toast = SettingsToastCenter.shared
        let effectiveWindowOpen = isWindowOpen && toast.isHostVisible
        let effectiveMiniaturized = isMiniaturized || toast.isHostMiniaturized
        let effectiveSuspended = isSystemSuspended || toast.isHostSystemSuspended

        guard ProfileCardExportLifecyclePolicy.canStartExport(
            activeKind: activeKind,
            isPresentingSavePanel: isPresentingSavePanel,
            isWindowOpen: effectiveWindowOpen,
            isSheetVisible: isSheetMounted(originSheetID),
            isMiniaturized: effectiveMiniaturized,
            isSystemSuspended: effectiveSuspended,
            hasActiveModalWindow: NSApp?.modalWindow != nil
        ) else { return }

        activeKind = .savePNG
        let startEpoch = toast.hostSessionEpoch

        let panel = NSSavePanel()
        panel.title = NSLocalizedString("Save Profile Card", comment: "")
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(ProfileTransfer.sanitizedExportBasename(profileName))-halo-card.png"

        let modalResponse: NSApplication.ModalResponse = {
            isPresentingSavePanel = true
            defer { isPresentingSavePanel = false }
            return panel.runModal()
        }()
        guard modalResponse == .OK, let url = panel.url else {
            if exportTask == nil && activeKind == .savePNG {
                activeKind = nil
            }
            return
        }
        guard SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
            isWindowOpen: toast.isHostVisible,
            isTaskCancelled: false,
            startEpoch: startEpoch,
            currentEpoch: toast.hostSessionEpoch
        ) else {
            if exportTask == nil && activeKind == .savePNG {
                activeKind = nil
            }
            return
        }

        // Capture an immutable snapshot up front so mid-warmup profile/theme
        // changes never produce mismatched theme or monogram placeholders.
        let snapshot = makeSnapshot()

        // Once the user confirms NSSavePanel, let warmup + render + atomic PNG
        // write finish cleanly while Settings remains open, or cancel cleanly
        // if Settings closes.
        toast.unregisterWindowScopedTask(id: activeTaskID)
        exportTask?.cancel()
        let taskID = UUID()
        activeTaskID = taskID
        activeKind = .savePNG

        let task = Task { @MainActor [weak self] in
            defer {
                SettingsToastCenter.shared.unregisterWindowScopedTask(id: taskID)
                if let self, self.activeTaskID == taskID {
                    self.activeKind = nil
                    self.exportTask = nil
                }
            }
            guard let self,
                  self.canContinueSavePNG(taskID: taskID, startEpoch: startEpoch)
            else { return }

            let resolvedSnapshot = await self.resolveExportSnapshotOffMain(
                snapshot,
                originSheetID: originSheetID,
                onWarmupSync: onWarmupSync
            )
            guard self.canContinueSavePNG(taskID: taskID, startEpoch: startEpoch) else { return }

            guard let rendered = Self.renderRetinaCard(using: resolvedSnapshot) else {
                guard self.canContinueSavePNG(taskID: taskID, startEpoch: startEpoch) else { return }
                HaloLog.settings.error("Failed to render profile card PNG")
                self.deliverFeedback(
                    kind: .savePNG,
                    isError: true,
                    originSheetID: originSheetID,
                    errorTitle: NSLocalizedString("Could not export profile card", comment: ""),
                    errorMessage: NSLocalizedString("Could not render the profile card image.", comment: "")
                )
                return
            }

            guard self.canContinueSavePNG(taskID: taskID, startEpoch: startEpoch) else { return }

            let pngData = rendered.pngData
            let worker = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                try pngData.write(to: url, options: .atomic)
            }

            do {
                try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                HaloLog.settings.info("Saved profile card PNG")
                let currentToast = SettingsToastCenter.shared
                guard ProfileCardModel.shouldApplyExportSideEffect(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: self.activeTaskID == taskID,
                    isWindowOpen: currentToast.isHostVisible
                ),
                SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: self.activeTaskID == taskID,
                    isWindowOpen: currentToast.isHostVisible,
                    startEpoch: startEpoch,
                    currentEpoch: currentToast.hostSessionEpoch
                ) else { return }
                self.deliverFeedback(
                    kind: .savePNG,
                    isError: false,
                    originSheetID: originSheetID,
                    exportedFileName: url.lastPathComponent
                )
            } catch is CancellationError {
                return
            } catch {
                let currentToast = SettingsToastCenter.shared
                guard ProfileCardModel.shouldApplyExportSideEffect(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: self.activeTaskID == taskID,
                    isWindowOpen: currentToast.isHostVisible
                ),
                SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: self.activeTaskID == taskID,
                    isWindowOpen: currentToast.isHostVisible,
                    startEpoch: startEpoch,
                    currentEpoch: currentToast.hostSessionEpoch
                ) else { return }
                let nsError = error as NSError
                HaloLog.settings.error(
                    "Failed to save profile card PNG (domain=\(nsError.domain) code=\(nsError.code))"
                )
                self.deliverFeedback(
                    kind: .savePNG,
                    isError: true,
                    originSheetID: originSheetID,
                    errorTitle: NSLocalizedString("Could not export profile card", comment: ""),
                    errorMessage: error.localizedDescription
                )
            }
        }
        exportTask = task
        toast.registerWindowScopedTask(id: taskID) { [weak self] in
            task.cancel()
            if let self, self.activeTaskID == taskID {
                self.activeKind = nil
                self.exportTask = nil
                self.activeTaskID = UUID()
            }
        }
    }

    private func canContinueClipboardCopy(taskID: UUID, startEpoch: UInt64) -> Bool {
        let toast = SettingsToastCenter.shared
        return ProfileCardModel.shouldApplyClipboardCopySideEffect(
            isTaskCancelled: Task.isCancelled,
            isMatchingTaskID: activeTaskID == taskID,
            isWindowOpen: toast.isHostVisible,
            isMiniaturized: toast.isHostMiniaturized,
            isSystemSuspended: toast.isHostSystemSuspended
        )
        && SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
            isWindowOpen: toast.isHostVisible,
            isTaskCancelled: Task.isCancelled,
            isMatchingTaskID: activeTaskID == taskID,
            startEpoch: startEpoch,
            currentEpoch: toast.hostSessionEpoch
        )
    }

    private func canContinueSavePNG(taskID: UUID, startEpoch: UInt64) -> Bool {
        let toast = SettingsToastCenter.shared
        return ProfileCardModel.shouldApplyExportSideEffect(
            isTaskCancelled: Task.isCancelled,
            isMatchingTaskID: activeTaskID == taskID,
            isWindowOpen: toast.isHostVisible
        )
        && SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
            isWindowOpen: toast.isHostVisible,
            isTaskCancelled: Task.isCancelled,
            isMatchingTaskID: activeTaskID == taskID,
            startEpoch: startEpoch,
            currentEpoch: toast.hostSessionEpoch
        )
    }

    private func resolveExportSnapshotOffMain(
        _ snapshot: ProfileCardExportSnapshot,
        originSheetID: UUID,
        onWarmupSync: (@MainActor (ProfileCardExportSyncUpdate) -> Void)?
    ) async -> ProfileCardExportSnapshot {
        var workingSnapshot = snapshot
        var localExtractedColors = snapshot.fallbackExtractedColors
        var localResolvedNames = snapshot.fallbackResolvedNames
        guard !Task.isCancelled else { return workingSnapshot }

        var resolvedRunningDockIDs: [String]? = (workingSnapshot.profile.slotSource == .runningDockApps)
            ? workingSnapshot.capturedRunningDockIDs
            : nil
        let resolvedRunningDockRevision: Int? = (workingSnapshot.profile.slotSource == .runningDockApps)
            ? workingSnapshot.capturedRunningDockRevision
            : nil

        if workingSnapshot.profile.slotSource == .runningDockApps,
           workingSnapshot.needsRunningDockScan || resolvedRunningDockIDs == nil {
            let scanned = await Self.scanRunningDockBundleIDsOffMain()
            guard !Task.isCancelled else { return workingSnapshot }
            resolvedRunningDockIDs = scanned
            let rebuilt = Self.buildCardData(
                for: workingSnapshot.profile,
                runningDockIDs: scanned,
                fallbackExtractedColors: localExtractedColors,
                fallbackResolvedNames: localResolvedNames
            )
            let rebuiltMissingColorCount = Self.missingColorBundleIDs(
                for: rebuilt.bundleIDsBySlot,
                profile: workingSnapshot.profile,
                fallbackExtractedColors: localExtractedColors
            ).count
            let rebuiltMissingNameCount = Self.missingNameBundleIDs(
                for: rebuilt.bundleIDsBySlot,
                fallbackResolvedNames: localResolvedNames
            ).count
            workingSnapshot = ProfileCardExportSnapshot(
                profile: workingSnapshot.profile,
                model: rebuilt.model,
                bundleIDsBySlot: rebuilt.bundleIDsBySlot,
                cachedIcons: rebuilt.iconsBySlot,
                theme: workingSnapshot.theme,
                capturedRunningDockIDs: scanned,
                capturedRunningDockRevision: resolvedRunningDockRevision,
                needsRunningDockScan: false,
                hadMissingColors: rebuiltMissingColorCount > 0,
                capturedMissingColorCount: rebuiltMissingColorCount,
                hadMissingNames: rebuiltMissingNameCount > 0,
                capturedMissingNameCount: rebuiltMissingNameCount,
                fallbackExtractedColors: localExtractedColors,
                fallbackResolvedNames: localResolvedNames
            )
            if isSheetMounted(originSheetID) {
                onWarmupSync?(ProfileCardExportSyncUpdate(
                    profile: workingSnapshot.profile,
                    scannedRunningDockIDs: scanned,
                    scannedRunningDockRevision: resolvedRunningDockRevision,
                    newlyExtractedColors: [:],
                    newlyResolvedNames: [:],
                    rebuiltModel: rebuilt.model,
                    rebuiltBundleIDsBySlot: rebuilt.bundleIDsBySlot,
                    rebuiltIconsBySlot: rebuilt.iconsBySlot
                ))
            }
        }

        guard !Task.isCancelled else { return workingSnapshot }
        let coldIcons = Self.coldBundleIDs(for: workingSnapshot)
        let missingColors = Self.missingColorBundleIDs(
            for: workingSnapshot.bundleIDsBySlot,
            profile: workingSnapshot.profile,
            fallbackExtractedColors: localExtractedColors
        )
        let missingNames = Self.missingNameBundleIDs(
            for: workingSnapshot.bundleIDsBySlot,
            fallbackResolvedNames: localResolvedNames
        )
        let newlyExtracted: [String: IdentityColor?]
        let newlyResolvedNames: [String: String]
        var hadNewResolvedNames = false
        if !coldIcons.isEmpty || !missingColors.isEmpty || !missingNames.isEmpty {
            let warmed = await Self.warmupIconsColorsAndNamesOffMain(
                coldIconBundleIDs: coldIcons,
                missingColorBundleIDs: missingColors,
                missingNameBundleIDs: missingNames
            )
            guard !Task.isCancelled else { return workingSnapshot }
            newlyExtracted = warmed.colors
            newlyResolvedNames = warmed.names
            if !newlyExtracted.isEmpty {
                for (bundleID, color) in newlyExtracted {
                    localExtractedColors.updateValue(color, forKey: bundleID)
                }
                if let delegate = NSApp.delegate as? AppDelegate {
                    delegate.seedIdentityColorCache(newlyExtracted)
                }
            }
            if !newlyResolvedNames.isEmpty {
                if let delegate = NSApp.delegate as? AppDelegate {
                    hadNewResolvedNames = WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                        in: newlyResolvedNames,
                        hasCachedName: { delegate.hasCachedName(for: $0) }
                    )
                    delegate.seedNameCache(newlyResolvedNames)
                } else {
                    hadNewResolvedNames = WheelSlotNameWarmupPolicy.mergeNormalizedNames(
                        newlyResolvedNames,
                        into: &localResolvedNames
                    )
                }
            }
        } else {
            newlyExtracted = [:]
            newlyResolvedNames = [:]
        }

        guard !Task.isCancelled else { return workingSnapshot }
        let remainingMissingColors = Self.missingColorBundleIDs(
            for: workingSnapshot.bundleIDsBySlot,
            profile: workingSnapshot.profile,
            fallbackExtractedColors: localExtractedColors
        )
        let remainingMissingNames = Self.missingNameBundleIDs(
            for: workingSnapshot.bundleIDsBySlot,
            fallbackResolvedNames: localResolvedNames
        )
        let colorsWarmedConcurrently = workingSnapshot.hadMissingColors
            && remainingMissingColors.count < workingSnapshot.capturedMissingColorCount
        let namesWarmedConcurrently = workingSnapshot.hadMissingNames
            && remainingMissingNames.count < workingSnapshot.capturedMissingNameCount
        if !newlyExtracted.isEmpty
            || hadNewResolvedNames
            || colorsWarmedConcurrently
            || namesWarmedConcurrently {
            let rebuilt = Self.buildCardData(
                for: workingSnapshot.profile,
                runningDockIDs: resolvedRunningDockIDs,
                fallbackExtractedColors: localExtractedColors,
                fallbackResolvedNames: localResolvedNames
            )
            workingSnapshot = ProfileCardExportSnapshot(
                profile: workingSnapshot.profile,
                model: rebuilt.model,
                bundleIDsBySlot: rebuilt.bundleIDsBySlot,
                cachedIcons: rebuilt.iconsBySlot,
                theme: workingSnapshot.theme,
                capturedRunningDockIDs: resolvedRunningDockIDs,
                capturedRunningDockRevision: resolvedRunningDockRevision,
                needsRunningDockScan: false,
                hadMissingColors: !remainingMissingColors.isEmpty,
                capturedMissingColorCount: remainingMissingColors.count,
                hadMissingNames: !remainingMissingNames.isEmpty,
                capturedMissingNameCount: remainingMissingNames.count,
                fallbackExtractedColors: localExtractedColors,
                fallbackResolvedNames: localResolvedNames
            )
            if isSheetMounted(originSheetID) {
                onWarmupSync?(ProfileCardExportSyncUpdate(
                    profile: workingSnapshot.profile,
                    scannedRunningDockIDs: nil,
                    scannedRunningDockRevision: nil,
                    newlyExtractedColors: newlyExtracted,
                    newlyResolvedNames: newlyResolvedNames,
                    rebuiltModel: rebuilt.model,
                    rebuiltBundleIDsBySlot: rebuilt.bundleIDsBySlot,
                    rebuiltIconsBySlot: rebuilt.iconsBySlot
                ))
            }
        }
        return workingSnapshot
    }

    private func deliverFeedback(
        kind: ProfileCardExportKind,
        isError: Bool,
        originSheetID: UUID,
        exportedFileName: String? = nil,
        errorTitle: String? = nil,
        errorMessage: String? = nil
    ) {
        let toast = SettingsToastCenter.shared
        let route = ProfileCardExportLifecyclePolicy.feedbackDelivery(
            isError: isError,
            isOriginSheetStillMounted: isSheetMounted(originSheetID),
            isAnySheetVisible: isAnySheetVisible,
            isWindowOpen: toast.isHostVisible,
            isPresentingSavePanel: isPresentingSavePanel,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isMiniaturized: toast.isHostMiniaturized,
            isSystemSuspended: toast.isHostSystemSuspended
        )
        switch route {
        case .drop:
            return
        case .inSheetConfirmation:
            confirmationNonce &+= 1
            confirmationEvent = ConfirmationEvent(
                nonce: confirmationNonce,
                kind: kind,
                sheetID: originSheetID
            )
        case .settingsToast:
            if isError {
                let title = errorTitle ?? ""
                let message = errorMessage ?? ""
                toast.show(
                    title.isEmpty ? message : title,
                    systemImage: "exclamationmark.triangle.fill",
                    tone: .warning,
                    duration: 3.5
                )
            } else {
                let message: String
                switch kind {
                case .clipboardCopy:
                    message = NSLocalizedString("Copied", comment: "")
                case .savePNG:
                    if let exportedFileName {
                        message = String(
                            format: NSLocalizedString(
                                "Exported “%@”.",
                                comment: "Toast shown after exporting a .haloprofile file"
                            ),
                            exportedFileName
                        )
                    } else {
                        message = NSLocalizedString("Saved", comment: "")
                    }
                }
                toast.show(
                    message,
                    systemImage: "checkmark.circle.fill",
                    tone: .success,
                    duration: 3.5
                )
            }
        case .modalAlert:
            let alert = NSAlert()
            alert.messageText = errorTitle ?? NSLocalizedString("Could not export profile card", comment: "")
            alert.informativeText = errorMessage ?? ""
            alert.alertStyle = .warning
            alert.addButton(withTitle: NSLocalizedString("OK", comment: ""))
            alert.runModal()
        }
    }
}

// MARK: - Shareable Profile Card Sheet

/// Interactive sheet that previews a privacy-safe, Retina-sharp Halo Profile Card
/// and exports it to the clipboard or a `@2x` PNG file (1200×760 pt / 2400×1520 px).
struct ProfileCardSheet: View {
    let profile: BindingProfile
    @ObservedObject var prefs: AppPreferences
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    @ObservedObject private var exportCoordinator = ProfileCardExportCoordinator.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct CardWarmupKey: Equatable {
        let profileID: UUID
        let slotSource: ProfileSlotSource
        let slotBundleIDs: [Int: String]
        let runningDockRevision: Int
        let isPaused: Bool
    }

    @State private var sheetID = UUID()
    @State private var theme: ProfileCardTheme
    @State private var cardModel: ProfileCardModel?
    @State private var slotBundleIDs: [Int: String] = [:]
    @State private var slotIcons: [Int: NSImage] = [:]
    @State private var extractedColors: [String: IdentityColor?] = [:]
    @State private var fallbackResolvedNames: [String: String] = [:]
    @State private var cachedRunningDockIDs: [String]? = nil
    @State private var runningDockRevision = 0
    @State private var scannedRunningDockRevision: Int? = nil
    @State private var copiedFeedback = false
    @State private var copiedResetTask: Task<Void, Never>?
    @State private var savedFeedback = false
    @State private var savedResetTask: Task<Void, Never>?
    @State private var isSheetVisible = true
    @State private var isHostWindowOpen = true
    @State private var needsSnapshotRefreshOnResume = false
    @State private var inFlightWarmupCount = 0

    private var isWindowCurrentlyOpen: Bool {
        isWindowOpen && isHostWindowOpen && SettingsToastCenter.shared.isHostVisible
    }

    private var isWindowCurrentlyMiniaturized: Bool {
        isWindowMiniaturized || SettingsToastCenter.shared.isHostMiniaturized
    }

    private var isWindowCurrentlySystemSuspended: Bool {
        isSystemSuspended || SettingsToastCenter.shared.isHostSystemSuspended
    }

    private var isWindowPaused: Bool {
        isWindowMiniaturized || isSystemSuspended
    }

    private var canDismissSheet: Bool {
        ProfileCardModel.canDismissSheet(isPresentingSavePanel: exportCoordinator.isPresentingSavePanel)
    }

    private var canSwitchStyle: Bool {
        ProfileCardModel.canMutatePreviewOptions(isPresentingSavePanel: exportCoordinator.isPresentingSavePanel)
    }

    private var canInitiateCopyForUI: Bool {
        ProfileCardExportLifecyclePolicy.canStartExport(
            activeKind: exportCoordinator.activeKind,
            isPresentingSavePanel: exportCoordinator.isPresentingSavePanel,
            isWindowOpen: isWindowOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            hasActiveModalWindow: false
        )
    }

    private var canInitiateSaveForUI: Bool {
        ProfileCardExportLifecyclePolicy.canStartExport(
            activeKind: exportCoordinator.activeKind,
            isPresentingSavePanel: exportCoordinator.isPresentingSavePanel,
            isWindowOpen: isWindowOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            hasActiveModalWindow: false
        )
    }

    private let previewWidth: CGFloat = 672
    private var previewScale: CGFloat {
        previewWidth / ProfileCardCanvas.cardSize.width
    }
    private var previewHeight: CGFloat {
        ProfileCardCanvas.cardSize.height * previewScale
    }

    init(
        profile: BindingProfile,
        prefs: AppPreferences,
        isWindowOpen: Bool = true,
        isWindowMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) {
        self.profile = profile
        self.prefs = prefs
        self.isWindowOpen = isWindowOpen
        self.isWindowMiniaturized = isWindowMiniaturized
        self.isSystemSuspended = isSystemSuspended
        _isHostWindowOpen = State(initialValue: isWindowOpen)
        let initialTheme: ProfileCardTheme
        switch prefs.appearanceMode {
        case .light:
            initialTheme = .light
        case .dark:
            initialTheme = .dark
        case .system:
            let match = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            initialTheme = match == .aqua ? .light : .dark
        }
        _theme = State(initialValue: initialTheme)
    }

    private var currentProfile: BindingProfile {
        prefs.profiles.first(where: { $0.id == profile.id }) ?? profile
    }

    private var cardWarmupKey: CardWarmupKey {
        CardWarmupKey(
            profileID: currentProfile.id,
            slotSource: currentProfile.slotSource,
            slotBundleIDs: slotBundleIDs,
            runningDockRevision: runningDockRevision,
            isPaused: isWindowPaused
        )
    }

    private var needsRunningDockScan: Bool {
        currentProfile.slotSource == .runningDockApps
            && (cachedRunningDockIDs == nil || scannedRunningDockRevision != runningDockRevision)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HaloSheetHeader(
                "Share Profile Card",
                subtitle: NSLocalizedString(
                    "Privacy-safe visual card — no bundle IDs, paths, or usage stats.",
                    comment: ""
                )
            ) {
                Image(systemName: "photo.artframe")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            } trailing: {
                Picker("Theme", selection: $theme) {
                    Text("Dark").tag(ProfileCardTheme.dark)
                    Text("Light").tag(ProfileCardTheme.light)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 148)
                .disabled(!canSwitchStyle)
            }

            Divider()

            previewStage
                .padding(18)

            Divider()

            HaloSheetFooter {
                Text("1200×760 @2x PNG")
                    .font(HaloFont.monoCaption)
                    .foregroundStyle(.secondary)
            } trailing: {
                HStack(spacing: 8) {
                    Button("Done") {
                        guard canDismissSheet else { return }
                        dismiss()
                    }
                    .compatGlassButtonStyle()
                    .disabled(!canDismissSheet)
                    .keyboardShortcut(canDismissSheet ? .cancelAction : nil)

                    Button {
                        copyCardToClipboard()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: copiedFeedback ? "checkmark.circle.fill" : "doc.on.doc")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(copiedFeedback ? SettingsLayout.successInk : Color.primary)
                                .accessibilityHidden(true)
                            Text(LocalizedStringKey(copiedFeedback ? "Copied" : "Copy Image"))
                        }
                    }
                    .compatGlassButtonStyle()
                    .disabled(!canInitiateCopyForUI)
                    .keyboardShortcut(canInitiateCopyForUI ? KeyboardShortcut("c", modifiers: .command) : nil)
                    .help(Text(verbatim: "\(NSLocalizedString("Copy Image", comment: "")) (⌘C)"))

                    Button {
                        saveCardAsPNG()
                    } label: {
                        HStack(spacing: 5) {
                            if savedFeedback {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 12, weight: .medium))
                                    .accessibilityHidden(true)
                            }
                            Text(LocalizedStringKey(savedFeedback ? "Saved" : "Save PNG…"))
                        }
                    }
                    .compatGlassProminentButtonStyle()
                    .disabled(!canInitiateSaveForUI)
                    .keyboardShortcut(canInitiateSaveForUI ? .defaultAction : nil)
                }
                .compatGlassEffectContainer(spacing: 8)
            }
        }
        .frame(width: previewWidth + 36)
        .interactiveDismissDisabled(!canDismissSheet)
        .onAppear {
            isSheetVisible = true
            isHostWindowOpen = isWindowOpen
            exportCoordinator.sheetDidAppear(id: sheetID)
            if isWindowOpen && !isWindowPaused {
                rebuildCardSnapshot()
            } else if isWindowOpen && isWindowPaused {
                needsSnapshotRefreshOnResume = true
            }
        }
        .compatOnChange(of: exportCoordinator.confirmationEvent) { event in
            guard let event, event.sheetID == sheetID else { return }
            switch event.kind {
            case .clipboardCopy:
                showCopiedConfirmation()
            case .savePNG:
                showSavedConfirmation()
            }
        }
        .compatOnChange(of: isWindowOpen) { open in
            isHostWindowOpen = open
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                needsSnapshotRefreshOnResume = false
                exportCoordinator.cancelActiveExport()
                copiedResetTask?.cancel()
                copiedResetTask = nil
                savedResetTask?.cancel()
                savedResetTask = nil
            }
        }
        .compatOnChange(of: isWindowPaused) { paused in
            if paused {
                exportCoordinator.handleHostPauseChange(
                    isMiniaturized: isWindowCurrentlyMiniaturized,
                    isSystemSuspended: isWindowCurrentlySystemSuspended
                )
                if isSheetVisible && isWindowOpen && inFlightWarmupCount > 0 {
                    needsSnapshotRefreshOnResume = true
                }
            } else if isSheetVisible && isWindowOpen && needsSnapshotRefreshOnResume {
                needsSnapshotRefreshOnResume = false
                rebuildCardSnapshot()
                runningDockRevision &+= 1
            }
        }
        .task(id: cardWarmupKey) {
            guard isSheetVisible && isWindowOpen && !isWindowPaused else { return }
            inFlightWarmupCount += 1
            defer { inFlightWarmupCount = max(0, inFlightWarmupCount - 1) }
            await warmupMissingSlotIcons(for: cardWarmupKey.slotBundleIDs)
        }
        .compatOnChange(of: currentProfile) { updated in
            if updated.slotSource != .runningDockApps {
                cachedRunningDockIDs = nil
                scannedRunningDockRevision = nil
            }
            if isSheetVisible && isWindowOpen && isWindowPaused {
                needsSnapshotRefreshOnResume = true
                return
            }
            rebuildCardSnapshot()
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.runningDockAppsDidChangeNotification)) { _ in
            guard ProfileCardModel.shouldRefreshRunningDockSnapshot(
                slotSource: currentProfile.slotSource,
                isVisible: isSheetVisible && isWindowOpen,
                isPaused: isWindowPaused
            ) else {
                if currentProfile.slotSource == .runningDockApps
                    && isSheetVisible
                    && isWindowOpen
                    && isWindowPaused {
                    needsSnapshotRefreshOnResume = true
                }
                return
            }
            runningDockRevision &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDelegate.usageHistoryDidResetNotification)) { _ in
            guard ProfileCardModel.shouldRefreshUsageSnapshot(
                slotSource: currentProfile.slotSource,
                isVisible: isSheetVisible && isWindowOpen,
                isPaused: isWindowPaused
            ) else {
                if currentProfile.slotSource == .usageAndPins
                    && isSheetVisible
                    && isWindowOpen
                    && isWindowPaused {
                    needsSnapshotRefreshOnResume = true
                }
                return
            }
            rebuildCardSnapshot()
        }
        .onDisappear {
            isSheetVisible = false
            exportCoordinator.sheetDidDisappear(id: sheetID)
            needsSnapshotRefreshOnResume = false
            inFlightWarmupCount = 0
            isHostWindowOpen = SettingsToastCenter.shared.isHostVisible
            copiedResetTask?.cancel()
            copiedResetTask = nil
            savedResetTask?.cancel()
            savedResetTask = nil
            if SettingsWindowVisibilityPolicy.shouldCancelExportOnSheetDisappear(
                isWindowOpen: isWindowCurrentlyOpen
            ) {
                exportCoordinator.cancelActiveExport()
            }
        }
    }

    // MARK: - Preview Stage

    private var previewStage: some View {
        let model = cardModel ?? makeFallbackModel()
        return ZStack {
            ProfileCardCanvas(
                model: model,
                slotIcons: slotIcons,
                theme: theme
            )
            .scaleEffect(previewScale, anchor: .center)
            .frame(width: previewWidth, height: previewHeight)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: SettingsRadius.secondaryCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SettingsRadius.secondaryCard, style: .continuous)
                    .strokeBorder(
                        theme == .dark ? Color.white.opacity(0.14) : SettingsLayout.groupStroke,
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(theme == .dark ? 0.34 : 0.14), radius: 18, x: 0, y: 8)
        }
        .frame(width: previewWidth, height: previewHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Profile Card Preview"))
    }

    // MARK: - Snapshot & Warmup

    private func rebuildCardSnapshot() {
        let built = ProfileCardExportCoordinator.buildCardData(
            for: currentProfile,
            runningDockIDs: cachedRunningDockIDs,
            fallbackExtractedColors: extractedColors,
            fallbackResolvedNames: fallbackResolvedNames
        )
        slotBundleIDs = built.bundleIDsBySlot
        slotIcons = built.iconsBySlot
        cardModel = built.model
    }

    private func applyExtractedColors(_ newlyExtracted: [String: IdentityColor?]) {
        guard !newlyExtracted.isEmpty else { return }
        for (bundleID, color) in newlyExtracted {
            extractedColors.updateValue(color, forKey: bundleID)
        }
        if let delegate = NSApp.delegate as? AppDelegate {
            delegate.seedIdentityColorCache(newlyExtracted)
        }
    }

    @discardableResult
    private func applyResolvedNames(_ newlyResolved: [String: String]) -> Bool {
        guard !newlyResolved.isEmpty else { return false }
        if let delegate = NSApp.delegate as? AppDelegate {
            let hasNewName = WheelSlotNameWarmupPolicy.hasNewNormalizedName(
                in: newlyResolved,
                hasCachedName: { delegate.hasCachedName(for: $0) }
            )
            delegate.seedNameCache(newlyResolved)
            return hasNewName
        } else {
            return WheelSlotNameWarmupPolicy.mergeNormalizedNames(
                newlyResolved,
                into: &fallbackResolvedNames
            )
        }
    }

    private func applyExportSyncUpdate(_ update: ProfileCardExportSyncUpdate) {
        guard isSheetVisible else { return }
        if !update.newlyExtractedColors.isEmpty {
            for (bundleID, color) in update.newlyExtractedColors {
                extractedColors.updateValue(color, forKey: bundleID)
            }
        }
        if !update.newlyResolvedNames.isEmpty {
            WheelSlotNameWarmupPolicy.mergeNormalizedNames(
                update.newlyResolvedNames,
                into: &fallbackResolvedNames
            )
        }
        if let scanned = update.scannedRunningDockIDs,
           currentProfile.id == update.profile.id,
           currentProfile.slotSource == .runningDockApps,
           update.scannedRunningDockRevision == nil || update.scannedRunningDockRevision == runningDockRevision {
            cachedRunningDockIDs = scanned
            scannedRunningDockRevision = runningDockRevision
        }
        if currentProfile == update.profile,
           let rebuiltModel = update.rebuiltModel,
           let rebuiltBundleIDs = update.rebuiltBundleIDsBySlot,
           let rebuiltIcons = update.rebuiltIconsBySlot {
            slotBundleIDs = rebuiltBundleIDs
            slotIcons = rebuiltIcons
            cardModel = rebuiltModel
        }
    }

    private func warmupMissingSlotIcons(for bundleIDsBySlot: [Int: String]) async {
        guard isSheetVisible && isWindowOpen && !isWindowPaused else { return }
        if needsRunningDockScan {
            let targetRevision = runningDockRevision
            let scanned = await ProfileCardExportCoordinator.scanRunningDockBundleIDsOffMain()
            guard !Task.isCancelled, isSheetVisible, isWindowOpen, !isWindowPaused else { return }
            guard runningDockRevision == targetRevision,
                  currentProfile.slotSource == .runningDockApps
            else { return }
            cachedRunningDockIDs = scanned
            scannedRunningDockRevision = targetRevision
            rebuildCardSnapshot()
            if slotBundleIDs != bundleIDsBySlot {
                return
            }
        }

        var seen = Set<String>()
        var coldBundleIDs: [String] = []
        for (_, bundleID) in bundleIDsBySlot.sorted(by: { $0.key < $1.key }) {
            if AppIconResolver.cachedIcon(for: bundleID) == nil,
               seen.insert(bundleID).inserted {
                coldBundleIDs.append(bundleID)
            }
        }
        let missingColors = ProfileCardExportCoordinator.missingColorBundleIDs(
            for: bundleIDsBySlot,
            profile: currentProfile,
            fallbackExtractedColors: extractedColors
        )
        let missingNames = ProfileCardExportCoordinator.missingNameBundleIDs(
            for: bundleIDsBySlot,
            fallbackResolvedNames: fallbackResolvedNames
        )
        guard !coldBundleIDs.isEmpty || !missingColors.isEmpty || !missingNames.isEmpty else { return }

        let warmed = await ProfileCardExportCoordinator.warmupIconsColorsAndNamesOffMain(
            coldIconBundleIDs: coldBundleIDs,
            missingColorBundleIDs: missingColors,
            missingNameBundleIDs: missingNames
        )
        guard !Task.isCancelled, isSheetVisible, isWindowOpen, !isWindowPaused else { return }

        var updatedIcons = slotIcons
        var iconsChanged = false
        for (position, bundleID) in slotBundleIDs where updatedIcons[position] == nil {
            if let icon = AppIconResolver.cachedIcon(for: bundleID) {
                updatedIcons[position] = icon
                iconsChanged = true
            }
        }
        if iconsChanged {
            slotIcons = updatedIcons
        }

        if !warmed.colors.isEmpty {
            applyExtractedColors(warmed.colors)
        }
        let didApplyNewNames = applyResolvedNames(warmed.names)
        let remainingMissingNames = ProfileCardExportCoordinator.missingNameBundleIDs(
            for: slotBundleIDs,
            fallbackResolvedNames: fallbackResolvedNames
        )
        let namesWarmedConcurrently = !missingNames.isEmpty
            && remainingMissingNames.count < missingNames.count
        if !warmed.colors.isEmpty || didApplyNewNames || namesWarmedConcurrently {
            rebuildCardSnapshot()
        }
    }

    private func makeFallbackModel() -> ProfileCardModel {
        let tagline = NSLocalizedString("Halo · Radial Launcher for macOS", comment: "")
        return ProfileCardModel.build(
            profile: currentProfile,
            displayNameForBundleID: { _ in nil },
            extractedColorForBundleID: { _ in nil },
            footerTagline: tagline
        )
    }

    private func makeExportSnapshot() -> ProfileCardExportSnapshot {
        if cardModel == nil {
            rebuildCardSnapshot()
        }
        let model = cardModel ?? makeFallbackModel()
        var resolvedIcons = slotIcons
        for (position, bundleID) in slotBundleIDs where resolvedIcons[position] == nil {
            if let icon = AppIconResolver.cachedIcon(for: bundleID) {
                resolvedIcons[position] = icon
            }
        }
        if resolvedIcons.count > slotIcons.count {
            slotIcons = resolvedIcons
        }
        let capturedRunningDockIDs = currentProfile.slotSource == .runningDockApps
            ? cachedRunningDockIDs
            : nil
        let capturedRunningDockRevision = currentProfile.slotSource == .runningDockApps
            ? runningDockRevision
            : nil
        let missingColorCount = ProfileCardExportCoordinator.missingColorBundleIDs(
            for: slotBundleIDs,
            profile: currentProfile,
            fallbackExtractedColors: extractedColors
        ).count
        let missingNameCount = ProfileCardExportCoordinator.missingNameBundleIDs(
            for: slotBundleIDs,
            fallbackResolvedNames: fallbackResolvedNames
        ).count
        return ProfileCardExportSnapshot(
            profile: currentProfile,
            model: model,
            bundleIDsBySlot: slotBundleIDs,
            cachedIcons: resolvedIcons,
            theme: theme,
            capturedRunningDockIDs: capturedRunningDockIDs,
            capturedRunningDockRevision: capturedRunningDockRevision,
            needsRunningDockScan: needsRunningDockScan,
            hadMissingColors: missingColorCount > 0,
            capturedMissingColorCount: missingColorCount,
            hadMissingNames: missingNameCount > 0,
            capturedMissingNameCount: missingNameCount,
            fallbackExtractedColors: extractedColors,
            fallbackResolvedNames: fallbackResolvedNames
        )
    }

    // MARK: - Coordinated Export Actions

    private func copyCardToClipboard() {
        let snapshot = makeExportSnapshot()
        exportCoordinator.copyCardToClipboard(
            originSheetID: sheetID,
            snapshot: snapshot,
            isWindowOpen: isWindowOpen && isHostWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            onWarmupSync: { update in
                applyExportSyncUpdate(update)
            }
        )
    }

    private func saveCardAsPNG() {
        exportCoordinator.saveCardAsPNG(
            originSheetID: sheetID,
            profileName: currentProfile.name,
            isWindowOpen: isWindowOpen && isHostWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            makeSnapshot: { makeExportSnapshot() },
            onWarmupSync: { update in
                applyExportSyncUpdate(update)
            }
        )
    }

    private func showCopiedConfirmation() {
        guard isWindowCurrentlyOpen && isSheetVisible else { return }
        copiedResetTask?.cancel()
        if reduceMotion {
            copiedFeedback = true
        } else {
            withAnimation(.easeOut(duration: 0.16)) {
                copiedFeedback = true
            }
        }
        copiedResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                copiedFeedback = false
            } else {
                withAnimation(.easeOut(duration: 0.2)) {
                    copiedFeedback = false
                }
            }
        }
    }

    private func showSavedConfirmation() {
        guard isWindowCurrentlyOpen && isSheetVisible else { return }
        savedResetTask?.cancel()
        if reduceMotion {
            savedFeedback = true
        } else {
            withAnimation(.easeOut(duration: 0.16)) {
                savedFeedback = true
            }
        }
        savedResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                savedFeedback = false
            } else {
                withAnimation(.easeOut(duration: 0.2)) {
                    savedFeedback = false
                }
            }
        }
    }
}

// MARK: - Profile Card Canvas (1200×760)

/// Pure SwiftUI vector & bitmap canvas rendered at `@2x` via `ImageRenderer`.
/// Avoids `NSVisualEffectView` / system materials so offscreen rasterization is
/// crisp and identical across macOS 13 through macOS 26.
struct ProfileCardCanvas: View {
    static let cardSize = CGSize(width: 1200, height: 760)

    let model: ProfileCardModel
    let slotIcons: [Int: NSImage]
    let theme: ProfileCardTheme

    private var palette: CardPalette {
        CardPalette(
            theme: theme,
            accent: resolvedAmbientColor,
            ambientTint: resolvedAmbientTint
        )
    }

    private var resolvedAmbientTint: IdentityColor? {
        if let tint = model.ambientTint {
            return tint
        }
        if let firstChromatic = model.slots.compactMap(\.identityColor).first(where: { $0.chroma > 0.02 }) {
            return firstChromatic
        }
        return nil
    }

    private var resolvedAmbientColor: Color {
        (resolvedAmbientTint ?? IdentityColor(lightness: 0.64, chroma: 0.16, hue: 256)).swiftUIColor
    }

    /// Non-empty slots (pinned, auto-filled, or open Dock apps) listed in the legend.
    private var populatedSlots: [ProfileCardSlot] {
        model.slots.filter { !$0.isEmpty }
    }

    private static let maxLegendCells = 12

    var body: some View {
        ZStack {
            backdropLayer
            contentLayer
            innerFrameHighlight
        }
        .frame(width: Self.cardSize.width, height: Self.cardSize.height)
        .clipped()
    }

    // MARK: - Atmospheric Backdrop

    private var backdropLayer: some View {
        ZStack {
            LinearGradient(
                colors: palette.backgroundGradient,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Primary OKLCH atmospheric wash behind the radial wheel.
            RadialGradient(
                colors: [
                    palette.accent.opacity(theme == .dark ? 0.28 : 0.20),
                    palette.accent.opacity(theme == .dark ? 0.10 : 0.06),
                    Color.clear,
                ],
                center: UnitPoint(x: 880.0 / Self.cardSize.width, y: 0.50),
                startRadius: 30,
                endRadius: 520
            )

            // Secondary studio key-light wash from upper-left.
            RadialGradient(
                colors: [
                    palette.secondaryGlow,
                    Color.clear,
                ],
                center: UnitPoint(x: 0.12, y: 0.14),
                startRadius: 10,
                endRadius: 460
            )

            // Subtle architectural concentric halo rings framing the wheel zone.
            ZStack {
                Circle()
                    .strokeBorder(palette.guideRing, lineWidth: 1)
                    .frame(width: 540, height: 540)
                Circle()
                    .strokeBorder(palette.guideRing.opacity(0.65), lineWidth: 1)
                    .frame(width: 650, height: 650)
            }
            .position(x: 880, y: Self.cardSize.height * 0.50)
        }
    }

    private var innerFrameHighlight: some View {
        Rectangle()
            .strokeBorder(
                LinearGradient(
                    colors: [
                        palette.frameHighlightTop,
                        palette.frameHighlightBottom,
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1.5
            )
    }

    // MARK: - Two-Column Layout

    private var contentLayer: some View {
        HStack(alignment: .center, spacing: 44) {
            leftColumn
                .frame(width: 516, alignment: .leading)
                .frame(maxHeight: .infinity)

            wheelShowcase
                .frame(width: 500, height: 540)
        }
        .padding(.horizontal, 68)
        .padding(.vertical, 56)
    }

    // MARK: - Left Column (Metadata & Legend)

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Eyebrow badge
            HStack(spacing: 8) {
                Circle()
                    .fill(palette.badgeIconAccent)
                    .frame(width: 9, height: 9)
                    .shadow(color: palette.badgeIconAccent.opacity(0.65), radius: 5)
                Text("HALO PROFILE")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .tracking(2.0)
                    .foregroundStyle(palette.eyebrowText)
            }
            .padding(.bottom, 14)

            // Profile title
            Text(model.profileName)
                .font(.system(size: 46, weight: .bold, design: .rounded))
                .tracking(-0.8)
                .foregroundStyle(palette.primaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.72)
                .padding(.bottom, 18)

            // Subtitle metadata pills
            FlowLayout(spacing: 8, lineSpacing: 8) {
                metadataBadge(
                    icon: "circle.grid.cross",
                    text: String(
                        format: NSLocalizedString(model.slotCount == 1 ? "%d slot" : "%d slots", comment: ""),
                        model.slotCount
                    )
                )
                metadataBadge(
                    icon: modeBadgeSymbol,
                    text: modeBadgeLabel
                )
                metadataBadge(
                    icon: "square.grid.2x2.fill",
                    text: String(
                        format: NSLocalizedString(model.populatedCount == 1 ? "%d app" : "%d apps", comment: ""),
                        model.populatedCount
                    )
                )
                if model.pinnedCount > 0 {
                    metadataBadge(
                        icon: "pin.fill",
                        text: String(format: NSLocalizedString("%d pinned", comment: ""), model.pinnedCount)
                    )
                }
            }
            .padding(.bottom, 30)

            // Populated slots legend
            legendSection

            Spacer(minLength: 18)

            // Footer brand mark
            footerMark
        }
    }

    private func metadataBadge(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(palette.badgeIconAccent)
            Text(text)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .foregroundStyle(palette.badgeText)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            Capsule(style: .circular)
                .fill(palette.badgeFill)
        )
        .overlay(
            Capsule(style: .circular)
                .strokeBorder(palette.badgeStroke, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var legendSection: some View {
        let legendSlots = populatedSlots
        if legendSlots.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: emptyLegendSymbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.badgeIconAccent)
                Text(emptyLegendMessage)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(palette.legendRowFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.legendRowStroke, lineWidth: 1)
            )
        } else if legendSlots.count > 6 {
            let columns = [
                GridItem(.flexible(minimum: 0), spacing: 12),
                GridItem(.flexible(minimum: 0), spacing: 12),
            ]
            let overflow = legendSlots.count > Self.maxLegendCells
            let visible = overflow ? Array(legendSlots.prefix(Self.maxLegendCells - 1)) : legendSlots
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                ForEach(visible) { slot in
                    legendRow(slot, compact: true)
                }
                if overflow {
                    legendOverflowRow(hiddenCount: legendSlots.count - visible.count)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(legendSlots) { slot in
                    legendRow(slot, compact: false)
                }
            }
        }
    }

    private func legendOverflowRow(hiddenCount: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.badgeIconAccent)
            Text(verbatim: "+\(hiddenCount)")
                .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                .foregroundStyle(palette.secondaryText)
            Spacer(minLength: 6)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.legendRowFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.legendRowStroke, lineWidth: 1)
        )
    }

    private func legendRow(_ slot: ProfileCardSlot, compact: Bool) -> some View {
        let dotColor = slotDotColor(for: slot)
        return HStack(spacing: compact ? 10 : 12) {
            Circle()
                .fill(dotColor)
                .frame(width: compact ? 10 : 11, height: compact ? 10 : 11)
                .shadow(color: dotColor.opacity(theme == .dark ? 0.55 : 0.28), radius: 4)

            Text(slot.displayName ?? "")
                .font(.system(size: compact ? 14.5 : 16, weight: .medium))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            if slot.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
                    .foregroundStyle(palette.slotNumberText)
            }

            Text(String(format: "%02d", slot.index + 1))
                .font(.system(size: compact ? 11 : 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(palette.slotNumberText)
        }
        .padding(.horizontal, compact ? 13 : 16)
        .padding(.vertical, compact ? 10 : 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.legendRowFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.legendRowStroke, lineWidth: 1)
        )
    }

    private func slotDotColor(for slot: ProfileCardSlot) -> Color {
        CardPalette.color(
            ProfileCardPaletteTokens.slotDotColor(for: slot.identityColor, theme: theme)
        )
    }

    private var footerMark: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [
                                palette.badgeIconAccent,
                                palette.badgeIconAccent.opacity(0.45),
                                palette.primaryText.opacity(0.45),
                                palette.badgeIconAccent,
                            ],
                            center: .center
                        ),
                        lineWidth: 2.2
                    )
                    .frame(width: 18, height: 18)
                Circle()
                    .fill(palette.badgeIconAccent.opacity(0.85))
                    .frame(width: 4.5, height: 4.5)
            }

            Text(model.footerTagline)
                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                .foregroundStyle(palette.footerText)
        }
    }

    // MARK: - Right Column (Vector Radial Halo Wheel)

    private let wheelDiameter: CGFloat = 456
    private let hubDiameter: CGFloat = 120

    private var iconOrbitRadius: CGFloat {
        let outerRim = wheelDiameter / 2 * 0.89
        let innerRim = hubDiameter / 2
        return (outerRim + innerRim) / 2
    }

    private var iconSize: CGFloat {
        switch model.slotCount {
        case ...6:  return 64
        case 7...8: return 56
        case 9...10: return 48
        default:    return 42
        }
    }

    /// Live concentric layout for multi-ring cards (13–36 slots), `nil` for single-ring cards.
    private var multiRingLayout: RadialRingLayout? {
        guard model.isMultiRing else { return nil }
        let layout = RadialGeometry.liveRingLayout(slotCount: model.slotCount)
        return layout.isMultiRing && layout.visibleOuterRadius > 0 ? layout : nil
    }

    /// Maps live wheel points onto the card disc, keeping the outer ring inside the rim.
    private func cardScale(for layout: RadialRingLayout) -> CGFloat {
        (wheelDiameter / 2 * 0.94) / layout.visibleOuterRadius
    }

    /// Hub lens diameter; shrinks on multi-ring cards so it never covers the innermost ring.
    private var effectiveHubDiameter: CGFloat {
        guard let layout = multiRingLayout, let innermost = layout.rings.first else {
            return hubDiameter
        }
        let innerEdge = innermost.innerRadius * cardScale(for: layout) * 2 - 6
        return max(64, min(hubDiameter, innerEdge))
    }

    private func glyphSize(for slot: ProfileCardSlot) -> CGFloat {
        guard let layout = multiRingLayout, let ring = layout.ring(forSlot: slot.index) else {
            return iconSize
        }
        let scale = cardScale(for: layout)
        let fitted = min(
            ring.iconSize * scale,
            ring.bandWidth * scale * 0.82,
            ring.iconChord * scale * 0.82
        )
        return max(14, fitted)
    }

    private var wheelShowcase: some View {
        ZStack {
            // Outer atmospheric halo ring glow
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            palette.accent.opacity(theme == .dark ? 0.30 : 0.22),
                            palette.accent.opacity(theme == .dark ? 0.08 : 0.05),
                            Color.clear,
                        ],
                        center: .center,
                        startRadius: wheelDiameter / 2 - 42,
                        endRadius: wheelDiameter / 2 + 44
                    )
                )
                .frame(width: wheelDiameter + 88, height: wheelDiameter + 88)

            // Wheel glass disc + sectors + specular highlight
            ZStack {
                // Base translucent glass disc
                Circle()
                    .fill(
                        RadialGradient(
                            colors: palette.wheelDiscGradient,
                            center: UnitPoint(x: 0.36, y: 0.28),
                            startRadius: 12,
                            endRadius: wheelDiameter / 2
                        )
                    )

                // Sector wedges softly lit by each app's resolved OKLCH identity color
                ForEach(model.slots) { slot in
                    sectorWedge(for: slot)
                }

                // Bottom weight shadow for physical depth
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.clear, palette.wheelWeightShadow],
                            startPoint: UnitPoint(x: 0.5, y: 0.56),
                            endPoint: .bottom
                        )
                    )

                // Outer rim stroke
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [palette.wheelRimTop, palette.wheelRimBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.4
                    )

                // 12 o'clock liquid-glass specular arc
                SpecularArc(startAngleDegrees: -138, endAngleDegrees: -42)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0),
                                palette.wheelSpecular,
                                Color.white.opacity(0),
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                    )
                    .padding(1.5)
            }
            .frame(width: wheelDiameter, height: wheelDiameter)
            .clipShape(Circle())
            .shadow(
                color: Color.black.opacity(theme == .dark ? 0.52 : 0.16),
                radius: 34,
                x: 0,
                y: 18
            )

            // App icons or empty slot markers positioned with RadialGeometry
            ForEach(model.slots) { slot in
                slotGlyph(for: slot)
                    .offset(slotOffset(for: slot.index))
            }

            // Center recessed glass hub lens
            centerHubLens
        }
    }

    private func sectorWedge(for slot: ProfileCardSlot) -> some View {
        let shape = SectorShape(
            index: slot.index,
            sectorCount: model.slotCount,
            gapDegrees: 1.4
        )
        let hasChromaticColor = !slot.isEmpty && (slot.identityColor?.chroma ?? 0) > 0.01
        let accent = slot.identityColor?.swiftUIColor ?? palette.neutralSectorTint

        let innerOpacity: Double = hasChromaticColor
            ? (theme == .dark ? 0.34 : 0.24)
            : (theme == .dark ? 0.05 : 0.04)
        let outerOpacity: Double = hasChromaticColor
            ? (theme == .dark ? 0.10 : 0.07)
            : (theme == .dark ? 0.02 : 0.015)

        let ring = multiRingLayout.flatMap { layout in
            layout.ring(forSlot: slot.index).map { (ring: $0, scale: cardScale(for: layout)) }
        }
        let fillStart = ring.map { $0.ring.innerRadius * $0.scale } ?? hubDiameter / 2
        let fillEnd = ring.map { $0.ring.outerRadius * $0.scale } ?? wheelDiameter / 2
        let gradient = RadialGradient(
            stops: [
                .init(color: accent.opacity(innerOpacity), location: 0.0),
                .init(color: accent.opacity(innerOpacity * 0.72), location: 0.42),
                .init(color: accent.opacity(outerOpacity), location: 1.0),
            ],
            center: .center,
            startRadius: fillStart,
            endRadius: fillEnd
        )

        if let ring {
            let annular = AnnularSectorShape(
                index: slot.index - ring.ring.startIndex,
                sectorCount: ring.ring.count,
                innerRadius: ring.ring.innerRadius * ring.scale,
                outerRadius: ring.ring.outerRadius * ring.scale,
                gapDegrees: max(0.8, ring.ring.gapDegrees)
            )
            return AnyView(
                annular
                    .fill(gradient)
                    .overlay(annular.stroke(palette.sectorDivider, lineWidth: 0.8))
            )
        }

        return AnyView(shape
            .fill(gradient)
            .overlay(
                shape.stroke(palette.sectorDivider, lineWidth: 0.8)
            ))
    }

    @ViewBuilder
    private func slotGlyph(for slot: ProfileCardSlot) -> some View {
        let iconSize = glyphSize(for: slot)
        if !slot.isEmpty {
            if let icon = slotIcons[slot.index] {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: iconSize, height: iconSize)
                    .shadow(
                        color: Color.black.opacity(theme == .dark ? 0.36 : 0.16),
                        radius: min(8, iconSize * 0.14),
                        x: 0,
                        y: min(4, iconSize * 0.07)
                    )
            } else {
                // Privacy-safe monogram fallback when an app's icon can't be resolved on this Mac
                let monogram = ProfileCardMonogramTokens.resolve(
                    tint: slot.identityColor,
                    theme: theme
                )
                let initial = String((slot.displayName ?? "A").prefix(1)).uppercased()
                ZStack {
                    RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    CardPalette.color(monogram.topFill),
                                    CardPalette.color(monogram.bottomFill),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous)
                        .strokeBorder(CardPalette.color(monogram.border), lineWidth: 1.2)
                    Text(initial)
                        .font(.system(size: iconSize * 0.42, weight: .bold, design: .rounded))
                        .foregroundStyle(CardPalette.color(monogram.glyphText))
                }
                .frame(width: iconSize * 0.86, height: iconSize * 0.86)
            }
        } else {
            // Subtle architectural empty/auto slot marker
            let markerSize = max(10, iconSize * 0.56)
            ZStack {
                Circle()
                    .strokeBorder(
                        palette.emptySlotStroke,
                        style: StrokeStyle(lineWidth: 1.3, dash: markerSize < 20 ? [2.5, 2.5] : [4, 4])
                    )
                Circle()
                    .fill(palette.emptySlotDot)
                    .frame(width: min(5, markerSize * 0.28), height: min(5, markerSize * 0.28))
            }
            .frame(width: markerSize, height: markerSize)
        }
    }

    private var centerHubLens: some View {
        let hubDiameter = effectiveHubDiameter
        let hubScale = hubDiameter / self.hubDiameter
        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: palette.hubGradient,
                        center: UnitPoint(x: 0.44, y: 0.34),
                        startRadius: 4,
                        endRadius: hubDiameter / 2
                    )
                )

            // Recessed inner rim shadow
            Circle()
                .stroke(
                    LinearGradient(
                        colors: [palette.hubInnerShadow, Color.clear],
                        startPoint: .top,
                        endPoint: .center
                    ),
                    lineWidth: 3.5
                )
                .blur(radius: 2.5)
                .clipShape(Circle())

            // Crisp lens rim
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [palette.hubRimTop, palette.hubRimBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.2
                )

            // Subtle specular crescent on the hub lens
            SpecularArc(startAngleDegrees: -135, endAngleDegrees: -45)
                .stroke(
                    LinearGradient(
                        colors: [Color.clear, palette.hubSpecular, Color.clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: 1.3, lineCap: .round)
                )
                .padding(3)

            VStack(spacing: 2) {
                Text("Halo")
                    .font(.system(size: 20 * hubScale, weight: .bold, design: .rounded))
                    .tracking(-0.3)
                    .foregroundStyle(palette.primaryText)
                Circle()
                    .fill(palette.badgeIconAccent)
                    .frame(width: 6 * hubScale, height: 6 * hubScale)
                    .shadow(color: palette.badgeIconAccent.opacity(0.7), radius: 4)
            }
        }
        .frame(width: hubDiameter, height: hubDiameter)
        .shadow(
            color: Color.black.opacity(theme == .dark ? 0.46 : 0.14),
            radius: 12,
            x: 0,
            y: 5
        )
    }

    private func slotOffset(for index: Int) -> CGSize {
        if let layout = multiRingLayout {
            let point = layout.iconCenter(forSlot: index)
            let scale = cardScale(for: layout)
            return CGSize(width: point.x * scale, height: -point.y * scale)
        }
        let point = RadialGeometry.center(
            of: index,
            sectorCount: model.slotCount,
            radius: iconOrbitRadius
        )
        return CGSize(width: point.x, height: -point.y)
    }

    private var modeBadgeLabel: String {
        if model.slotSource == .runningDockApps {
            return NSLocalizedString("Open apps", comment: "")
        }
        if model.isSpatialMemoryActive {
            return NSLocalizedString("Spatial memory mode", comment: "")
        }
        return frequencyLabel(model.frequencyProfile)
    }

    private var modeBadgeSymbol: String {
        if model.slotSource == .runningDockApps {
            return "dock.rectangle"
        }
        if model.isSpatialMemoryActive {
            return "scope"
        }
        return frequencySymbol(model.frequencyProfile)
    }

    private var emptyLegendSymbol: String {
        if model.slotSource == .runningDockApps {
            return "dock.rectangle"
        }
        if model.isSpatialMemoryActive {
            return "scope"
        }
        return "sparkles"
    }

    private var emptyLegendMessage: String {
        if model.slotSource == .runningDockApps {
            return NSLocalizedString(
                "Unpinned slots mirror apps currently open in the Dock in a stable order so positions don't jump.",
                comment: ""
            )
        }
        if model.isSpatialMemoryActive {
            return NSLocalizedString(
                "No pinned apps — unpinned slots stay open in spatial memory mode.",
                comment: ""
            )
        }
        return NSLocalizedString(
            "Dynamic wheel — empty slots adapt automatically by frequency.",
            comment: ""
        )
    }

    private func frequencyLabel(_ profile: FrequencyProfile) -> String {
        switch profile {
        case .mfuOnly:  return NSLocalizedString("MFU", comment: "")
        case .balanced: return NSLocalizedString("Balanced", comment: "")
        case .mruOnly:  return NSLocalizedString("MRU", comment: "")
        }
    }

    private func frequencySymbol(_ profile: FrequencyProfile) -> String {
        switch profile {
        case .mfuOnly:  return "flame.fill"
        case .balanced: return "circle.lefthalf.filled"
        case .mruOnly:  return "clock.arrow.circlepath"
        }
    }
}

// MARK: - Theme Palette

private struct CardPalette {
    let theme: ProfileCardTheme
    let accent: Color
    let tokens: ProfileCardPaletteTokens
    let badgeIconAccent: Color

    init(theme: ProfileCardTheme, accent: Color, ambientTint: IdentityColor? = nil) {
        self.theme = theme
        self.accent = accent
        self.tokens = ProfileCardPaletteTokens.resolve(for: theme)
        self.badgeIconAccent = Self.color(
            ProfileCardPaletteTokens.readableAccent(from: ambientTint, for: theme)
        )
    }

    var isDark: Bool { theme == .dark }

    static func color(_ rgba: ProfileCardRGBA) -> Color {
        Color(red: rgba.r, green: rgba.g, blue: rgba.b).opacity(rgba.a)
    }

    var backgroundGradient: [Color] {
        tokens.backgroundStops.map(Self.color)
    }

    var secondaryGlow: Color {
        isDark ? accent.opacity(0.14) : Color.white.opacity(0.90)
    }

    var guideRing: Color {
        isDark ? Color.white.opacity(0.055) : Color.black.opacity(0.055)
    }

    var frameHighlightTop: Color {
        isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.85)
    }

    var frameHighlightBottom: Color {
        isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.08)
    }

    var primaryText: Color {
        Self.color(tokens.primaryText)
    }

    var secondaryText: Color {
        Self.color(tokens.secondaryText)
    }

    var eyebrowText: Color {
        Self.color(tokens.eyebrowText)
    }

    var footerText: Color {
        Self.color(tokens.footerText)
    }

    var slotNumberText: Color {
        Self.color(tokens.slotNumberText)
    }

    var badgeText: Color {
        Self.color(tokens.badgeText)
    }

    var badgeFill: Color {
        Self.color(tokens.badgeFill)
    }

    var badgeStroke: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
    }

    var legendRowFill: Color {
        Self.color(tokens.legendRowFill)
    }

    var legendRowStroke: Color {
        isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.065)
    }

    var neutralDot: Color {
        Self.color(tokens.neutralDot)
    }

    var wheelDiscGradient: [Color] {
        if isDark {
            return [
                Color(red: 0.145, green: 0.165, blue: 0.235).opacity(0.88),
                Color(red: 0.086, green: 0.098, blue: 0.150).opacity(0.94),
                Color(red: 0.060, green: 0.068, blue: 0.108).opacity(0.96),
            ]
        }
        return [
            Color.white.opacity(0.92),
            Color(red: 0.945, green: 0.955, blue: 0.980).opacity(0.88),
            Color(red: 0.905, green: 0.920, blue: 0.955).opacity(0.86),
        ]
    }

    var wheelWeightShadow: Color {
        isDark ? Color.black.opacity(0.30) : Color.black.opacity(0.06)
    }

    var wheelRimTop: Color {
        isDark ? Color.white.opacity(0.28) : Color.white.opacity(0.95)
    }

    var wheelRimBottom: Color {
        isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.11)
    }

    var wheelSpecular: Color {
        isDark ? Color.white.opacity(0.62) : Color.white.opacity(0.95)
    }

    var sectorDivider: Color {
        isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05)
    }

    var neutralSectorTint: Color {
        isDark ? Color.white : Color.black
    }

    var emptySlotStroke: Color {
        isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.18)
    }

    var emptySlotDot: Color {
        isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.20)
    }

    var hubGradient: [Color] {
        if isDark {
            return [
                Color(red: 0.110, green: 0.125, blue: 0.185),
                Color(red: 0.062, green: 0.072, blue: 0.112),
            ]
        }
        return [
            Color.white,
            Color(red: 0.925, green: 0.938, blue: 0.968),
        ]
    }

    var hubInnerShadow: Color {
        isDark ? Color.black.opacity(0.55) : Color.black.opacity(0.12)
    }

    var hubRimTop: Color {
        isDark ? Color.white.opacity(0.30) : Color.white.opacity(0.95)
    }

    var hubRimBottom: Color {
        isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.12)
    }

    var hubSpecular: Color {
        isDark ? Color.white.opacity(0.42) : Color.white.opacity(0.90)
    }
}
