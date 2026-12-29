import AppKit
import SwiftUI
import UniformTypeIdentifiers
import HaloCore
import HaloUI

// MARK: - Shareable Profile Card Sheet

/// Interactive sheet that previews a privacy-safe, Retina-sharp Halo Profile Card
/// and exports it to the clipboard or a `@2x` PNG file (1200×760 pt / 2400×1520 px).
struct ProfileCardSheet: View {
    let profile: BindingProfile
    @ObservedObject var prefs: AppPreferences
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct CardWarmupKey: Equatable {
        let profileID: UUID
        let slotSource: ProfileSlotSource
        let slotBundleIDs: [Int: String]
        let runningDockRevision: Int
        let isPaused: Bool
    }

    private struct ExportSnapshot {
        let profile: BindingProfile
        let model: ProfileCardModel
        let bundleIDsBySlot: [Int: String]
        let cachedIcons: [Int: NSImage]
        let theme: ProfileCardTheme
        let capturedRunningDockIDs: [String]?
        let capturedRunningDockRevision: Int?
        let hadMissingColors: Bool
        let capturedMissingColorCount: Int
        let hadMissingNames: Bool
        let capturedMissingNameCount: Int
    }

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
    @State private var isCopying = false
    @State private var copyTask: Task<Void, Never>?
    @State private var copyTaskID = UUID()
    @State private var savedFeedback = false
    @State private var savedResetTask: Task<Void, Never>?
    @State private var isSaving = false
    @State private var saveTask: Task<Void, Never>?
    @State private var saveTaskID = UUID()
    @State private var isPresentingSavePanel = false
    @State private var isSheetVisible = true
    @State private var isHostWindowOpen = true
    @State private var needsSnapshotRefreshOnResume = false
    @State private var inFlightWarmupCount = 0

    private var isExportBusy: Bool { isCopying || isSaving }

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

    private var canDismissProfileCardSheet: Bool {
        ProfileCardModel.canDismissSheet(isPresentingSavePanel: isPresentingSavePanel)
    }

    private var canInitiateCopyForUI: Bool {
        ProfileCardModel.canInitiateClipboardCopy(
            isWindowOpen: isWindowOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isExportBusy: isExportBusy || isPresentingSavePanel
        )
    }

    private var canInitiateSaveForUI: Bool {
        ProfileCardModel.canInitiateSavePNG(
            isWindowOpen: isWindowOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            hasActiveModalWindow: false,
            isPresentingSavePanel: isPresentingSavePanel,
            isExportBusy: isExportBusy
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
                .disabled(!ProfileCardModel.canMutatePreviewOptions(isPresentingSavePanel: isPresentingSavePanel))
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
                        guard canDismissProfileCardSheet else { return }
                        dismiss()
                    }
                    .compatGlassButtonStyle()
                    .disabled(!canDismissProfileCardSheet)
                    .keyboardShortcut(canDismissProfileCardSheet ? .cancelAction : nil)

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
        .interactiveDismissDisabled(!canDismissProfileCardSheet)
        .onAppear {
            isSheetVisible = true
            isHostWindowOpen = isWindowOpen
            if isWindowOpen && !isWindowPaused {
                rebuildCardSnapshot()
            } else if isWindowOpen && isWindowPaused {
                needsSnapshotRefreshOnResume = true
            }
        }
        .compatOnChange(of: isWindowOpen) { open in
            isHostWindowOpen = open
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                needsSnapshotRefreshOnResume = false
                cancelInFlightExports()
            }
        }
        .compatOnChange(of: isWindowPaused) { paused in
            if paused {
                cancelInFlightClipboardCopy()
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
                cancelInFlightExports()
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

    // MARK: - Snapshot & Export

    private func buildCardData(
        for source: BindingProfile,
        runningDockIDs: [String]?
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

        let localColors = extractedColors
        let localNames = fallbackResolvedNames
        let built = ProfileCardModel.build(
            profile: source,
            displayNameForBundleID: { bundleID in
                localNames[bundleID] ?? bundleID
            },
            extractedColorForBundleID: { bundleID in
                localColors[bundleID] ?? nil
            },
            footerTagline: tagline
        )

        return (built, bundleIDsBySlot, iconsBySlot)
    }

    private func rebuildCardSnapshot() {
        let built = buildCardData(for: currentProfile, runningDockIDs: cachedRunningDockIDs)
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

    private func applyResolvedNames(_ newlyResolved: [String: String]) {
        guard !newlyResolved.isEmpty else { return }
        if let delegate = NSApp.delegate as? AppDelegate {
            delegate.seedNameCache(newlyResolved)
        } else {
            for (rawBundleID, rawName) in newlyResolved {
                let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !bundleID.isEmpty, !name.isEmpty, fallbackResolvedNames[bundleID] == nil else { continue }
                fallbackResolvedNames[bundleID] = name
            }
        }
    }

    private func missingColorBundleIDs(
        for bundleIDsBySlot: [Int: String],
        profile: BindingProfile
    ) -> [String] {
        let delegate = NSApp.delegate as? AppDelegate
        var seen = Set<String>()
        var missing: [String] = []
        for (_, bundleID) in bundleIDsBySlot.sorted(by: { $0.key < $1.key }) {
            guard profile.identityOverrides[bundleID] == nil,
                  extractedColors[bundleID] == nil,
                  delegate?.hasCachedIdentityColor(for: bundleID) != true,
                  seen.insert(bundleID).inserted
            else { continue }
            missing.append(bundleID)
        }
        return missing
    }

    private func missingNameBundleIDs(
        for bundleIDsBySlot: [Int: String]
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
                guard fallbackResolvedNames[bundleID] == nil else { continue }
            }
            guard seen.insert(bundleID).inserted else { continue }
            missing.append(bundleID)
        }
        return missing
    }

    private static func scanRunningDockBundleIDsOffMain() async -> [String] {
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

    private static func warmupIconsColorsAndNamesOffMain(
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
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !localizedName.isEmpty {
                        resolvedNames[bundleID] = localizedName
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

    private func warmupMissingSlotIcons(for bundleIDsBySlot: [Int: String]) async {
        guard isSheetVisible && isWindowOpen && !isWindowPaused else { return }
        if needsRunningDockScan {
            let targetRevision = runningDockRevision
            let scanned = await Self.scanRunningDockBundleIDsOffMain()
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
        let missingColors = missingColorBundleIDs(
            for: bundleIDsBySlot,
            profile: currentProfile
        )
        let missingNames = missingNameBundleIDs(for: bundleIDsBySlot)
        guard !coldBundleIDs.isEmpty || !missingColors.isEmpty || !missingNames.isEmpty else { return }

        let warmed = await Self.warmupIconsColorsAndNamesOffMain(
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
        if !warmed.names.isEmpty {
            applyResolvedNames(warmed.names)
        }
        if !warmed.colors.isEmpty || !warmed.names.isEmpty {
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

    private func makeExportSnapshot() -> ExportSnapshot {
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
            ? scannedRunningDockRevision
            : nil
        let missingColorCount = missingColorBundleIDs(
            for: slotBundleIDs,
            profile: currentProfile
        ).count
        let missingNameCount = missingNameBundleIDs(for: slotBundleIDs).count
        return ExportSnapshot(
            profile: currentProfile,
            model: model,
            bundleIDsBySlot: slotBundleIDs,
            cachedIcons: resolvedIcons,
            theme: theme,
            capturedRunningDockIDs: capturedRunningDockIDs,
            capturedRunningDockRevision: capturedRunningDockRevision,
            hadMissingColors: missingColorCount > 0,
            capturedMissingColorCount: missingColorCount,
            hadMissingNames: missingNameCount > 0,
            capturedMissingNameCount: missingNameCount
        )
    }

    private func coldBundleIDs(for snapshot: ExportSnapshot) -> [String] {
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

    private func cancelInFlightClipboardCopy() {
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: copyTaskID)
        copyTask?.cancel()
        copyTask = nil
        copyTaskID = UUID()
        isCopying = false
    }

    private func cancelInFlightExports() {
        cancelInFlightClipboardCopy()
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: saveTaskID)
        saveTask?.cancel()
        saveTask = nil
        saveTaskID = UUID()
        isSaving = false
        copiedResetTask?.cancel()
        copiedResetTask = nil
        savedResetTask?.cancel()
        savedResetTask = nil
    }

    private func resolveExportSnapshotOffMain(_ snapshot: ExportSnapshot) async -> ExportSnapshot {
        var workingSnapshot = snapshot
        guard !Task.isCancelled else { return workingSnapshot }
        var resolvedRunningDockIDs: [String]? = (workingSnapshot.profile.slotSource == .runningDockApps)
            ? cachedRunningDockIDs
            : nil
        var resolvedRunningDockRevision: Int? = (workingSnapshot.profile.slotSource == .runningDockApps)
            ? scannedRunningDockRevision
            : nil
        if workingSnapshot.profile.slotSource == .runningDockApps {
            if resolvedRunningDockIDs == nil || resolvedRunningDockRevision != runningDockRevision {
                let targetRevision = runningDockRevision
                let scanned = await Self.scanRunningDockBundleIDsOffMain()
                guard !Task.isCancelled else { return workingSnapshot }
                resolvedRunningDockIDs = scanned
                resolvedRunningDockRevision = targetRevision
                let rebuilt = buildCardData(for: workingSnapshot.profile, runningDockIDs: scanned)
                let rebuiltMissingColorCount = missingColorBundleIDs(
                    for: rebuilt.bundleIDsBySlot,
                    profile: workingSnapshot.profile
                ).count
                let rebuiltMissingNameCount = missingNameBundleIDs(for: rebuilt.bundleIDsBySlot).count
                workingSnapshot = ExportSnapshot(
                    profile: workingSnapshot.profile,
                    model: rebuilt.model,
                    bundleIDsBySlot: rebuilt.bundleIDsBySlot,
                    cachedIcons: rebuilt.iconsBySlot,
                    theme: workingSnapshot.theme,
                    capturedRunningDockIDs: scanned,
                    capturedRunningDockRevision: targetRevision,
                    hadMissingColors: rebuiltMissingColorCount > 0,
                    capturedMissingColorCount: rebuiltMissingColorCount,
                    hadMissingNames: rebuiltMissingNameCount > 0,
                    capturedMissingNameCount: rebuiltMissingNameCount
                )
                if runningDockRevision == targetRevision,
                   currentProfile.id == workingSnapshot.profile.id,
                   currentProfile.slotSource == .runningDockApps {
                    cachedRunningDockIDs = scanned
                    scannedRunningDockRevision = targetRevision
                    if isSheetVisible, currentProfile == workingSnapshot.profile {
                        slotBundleIDs = rebuilt.bundleIDsBySlot
                        slotIcons = rebuilt.iconsBySlot
                        cardModel = rebuilt.model
                    }
                }
            } else if resolvedRunningDockIDs != workingSnapshot.capturedRunningDockIDs
                || resolvedRunningDockRevision != workingSnapshot.capturedRunningDockRevision {
                // `.task` finished scanning running Dock apps between `makeExportSnapshot()`
                // and `resolveExportSnapshotOffMain(_:)`; rebuild `workingSnapshot` from the
                // fresh cache so the exported card includes all live Dock apps.
                let rebuilt = buildCardData(
                    for: workingSnapshot.profile,
                    runningDockIDs: resolvedRunningDockIDs
                )
                let rebuiltMissingColorCount = missingColorBundleIDs(
                    for: rebuilt.bundleIDsBySlot,
                    profile: workingSnapshot.profile
                ).count
                let rebuiltMissingNameCount = missingNameBundleIDs(for: rebuilt.bundleIDsBySlot).count
                workingSnapshot = ExportSnapshot(
                    profile: workingSnapshot.profile,
                    model: rebuilt.model,
                    bundleIDsBySlot: rebuilt.bundleIDsBySlot,
                    cachedIcons: rebuilt.iconsBySlot,
                    theme: workingSnapshot.theme,
                    capturedRunningDockIDs: resolvedRunningDockIDs,
                    capturedRunningDockRevision: resolvedRunningDockRevision,
                    hadMissingColors: rebuiltMissingColorCount > 0,
                    capturedMissingColorCount: rebuiltMissingColorCount,
                    hadMissingNames: rebuiltMissingNameCount > 0,
                    capturedMissingNameCount: rebuiltMissingNameCount
                )
            }
        }

        guard !Task.isCancelled else { return workingSnapshot }
        let coldIcons = coldBundleIDs(for: workingSnapshot)
        let missingColors = missingColorBundleIDs(
            for: workingSnapshot.bundleIDsBySlot,
            profile: workingSnapshot.profile
        )
        let missingNames = missingNameBundleIDs(for: workingSnapshot.bundleIDsBySlot)
        let newlyExtracted: [String: IdentityColor?]
        let newlyResolvedNames: [String: String]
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
                applyExtractedColors(newlyExtracted)
            }
            if !newlyResolvedNames.isEmpty {
                applyResolvedNames(newlyResolvedNames)
            }
        } else {
            newlyExtracted = [:]
            newlyResolvedNames = [:]
        }

        guard !Task.isCancelled else { return workingSnapshot }
        let remainingMissingColors = missingColorBundleIDs(
            for: workingSnapshot.bundleIDsBySlot,
            profile: workingSnapshot.profile
        )
        let remainingMissingNames = missingNameBundleIDs(for: workingSnapshot.bundleIDsBySlot)
        let colorsWarmedConcurrently = workingSnapshot.hadMissingColors
            && remainingMissingColors.count < workingSnapshot.capturedMissingColorCount
        let namesWarmedConcurrently = workingSnapshot.hadMissingNames
            && remainingMissingNames.count < workingSnapshot.capturedMissingNameCount
        if !newlyExtracted.isEmpty
            || !newlyResolvedNames.isEmpty
            || colorsWarmedConcurrently
            || namesWarmedConcurrently {
            let rebuilt = buildCardData(
                for: workingSnapshot.profile,
                runningDockIDs: resolvedRunningDockIDs
            )
            workingSnapshot = ExportSnapshot(
                profile: workingSnapshot.profile,
                model: rebuilt.model,
                bundleIDsBySlot: rebuilt.bundleIDsBySlot,
                cachedIcons: rebuilt.iconsBySlot,
                theme: workingSnapshot.theme,
                capturedRunningDockIDs: resolvedRunningDockIDs,
                capturedRunningDockRevision: resolvedRunningDockRevision,
                hadMissingColors: !remainingMissingColors.isEmpty,
                capturedMissingColorCount: remainingMissingColors.count,
                hadMissingNames: !remainingMissingNames.isEmpty,
                capturedMissingNameCount: remainingMissingNames.count
            )
            if isSheetVisible,
               currentProfile == workingSnapshot.profile,
               !needsRunningDockScan {
                slotBundleIDs = rebuilt.bundleIDsBySlot
                slotIcons = rebuilt.iconsBySlot
                cardModel = rebuilt.model
            }
        }
        return workingSnapshot
    }

    private func renderRetinaCard(using snapshot: ExportSnapshot) -> (image: NSImage, pngData: Data)? {
        var resolvedIcons = snapshot.cachedIcons
        for (position, bundleID) in snapshot.bundleIDsBySlot where resolvedIcons[position] == nil {
            if let icon = AppIconResolver.cachedIcon(for: bundleID) {
                resolvedIcons[position] = icon
            }
        }
        if isSheetVisible,
           slotBundleIDs == snapshot.bundleIDsBySlot,
           resolvedIcons.count > slotIcons.count {
            slotIcons = resolvedIcons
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

    private func writeRenderedCardToPasteboard(_ rendered: (image: NSImage, pngData: Data)) {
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

    private func copyCardToClipboard() {
        guard ProfileCardModel.canInitiateClipboardCopy(
            isWindowOpen: isWindowCurrentlyOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowCurrentlyMiniaturized,
            isSystemSuspended: isWindowCurrentlySystemSuspended,
            isExportBusy: isExportBusy || isPresentingSavePanel
        ) else { return }
        let snapshot = makeExportSnapshot()
        let needsRunningScan = needsRunningDockScan
        let cold = coldBundleIDs(for: snapshot)
        let missingColors = missingColorBundleIDs(
            for: snapshot.bundleIDsBySlot,
            profile: snapshot.profile
        )
        let missingNames = missingNameBundleIDs(for: snapshot.bundleIDsBySlot)

        // Fast path: all slot icons, running apps, OKLCH colors, and display
        // names are warm — render and copy synchronously so rapid ⌘C → Esc
        // never drops the clipboard write.
        if !needsRunningScan && cold.isEmpty && missingColors.isEmpty && missingNames.isEmpty {
            guard let rendered = renderRetinaCard(using: snapshot) else {
                HaloLog.settings.error("Failed to render profile card image for clipboard")
                presentErrorAlert(
                    title: NSLocalizedString("Could not export profile card", comment: ""),
                    message: NSLocalizedString("Could not render the profile card image.", comment: "")
                )
                return
            }
            guard ProfileCardModel.shouldApplyClipboardCopySideEffect(
                isTaskCancelled: false,
                isMatchingTaskID: true,
                isWindowOpen: isWindowCurrentlyOpen,
                isMiniaturized: isWindowCurrentlyMiniaturized,
                isSystemSuspended: isWindowCurrentlySystemSuspended
            ) else { return }
            writeRenderedCardToPasteboard(rendered)
            if isWindowCurrentlyOpen && isSheetVisible {
                showCopiedConfirmation()
            }
            return
        }

        // Slow path: warm running Dock apps, cold icons, and missing OKLCH
        // colors off-main, then complete the user-initiated copy onto
        // NSPasteboard while Settings remains open and active, or cancel
        // cleanly if Settings closes, minimizes, or the session suspends.
        let startEpoch = SettingsToastCenter.shared.hostSessionEpoch
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: copyTaskID)
        copyTask?.cancel()
        let taskID = UUID()
        copyTaskID = taskID
        isCopying = true
        let task = Task { @MainActor in
            defer {
                SettingsToastCenter.shared.unregisterWindowScopedTask(id: taskID)
                if copyTaskID == taskID {
                    isCopying = false
                    copyTask = nil
                }
            }
            guard ProfileCardModel.shouldApplyClipboardCopySideEffect(
                isTaskCancelled: Task.isCancelled,
                isMatchingTaskID: copyTaskID == taskID,
                isWindowOpen: isWindowCurrentlyOpen,
                isMiniaturized: isWindowCurrentlyMiniaturized,
                isSystemSuspended: isWindowCurrentlySystemSuspended
            ),
            SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                isWindowOpen: isWindowCurrentlyOpen,
                isTaskCancelled: Task.isCancelled,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
            ) else { return }

            let resolvedSnapshot = await resolveExportSnapshotOffMain(snapshot)
            guard ProfileCardModel.shouldApplyClipboardCopySideEffect(
                isTaskCancelled: Task.isCancelled,
                isMatchingTaskID: copyTaskID == taskID,
                isWindowOpen: isWindowCurrentlyOpen,
                isMiniaturized: isWindowCurrentlyMiniaturized,
                isSystemSuspended: isWindowCurrentlySystemSuspended
            ),
            SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                isWindowOpen: isWindowCurrentlyOpen,
                isTaskCancelled: Task.isCancelled,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
            ) else { return }

            guard let rendered = renderRetinaCard(using: resolvedSnapshot) else {
                guard ProfileCardModel.shouldApplyClipboardCopySideEffect(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: copyTaskID == taskID,
                    isWindowOpen: isWindowCurrentlyOpen,
                    isMiniaturized: isWindowCurrentlyMiniaturized,
                    isSystemSuspended: isWindowCurrentlySystemSuspended
                ),
                SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                    isWindowOpen: isWindowCurrentlyOpen,
                    isTaskCancelled: Task.isCancelled,
                    startEpoch: startEpoch,
                    currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
                ) else { return }
                HaloLog.settings.error("Failed to render profile card image for clipboard")
                presentErrorAlert(
                    title: NSLocalizedString("Could not export profile card", comment: ""),
                    message: NSLocalizedString("Could not render the profile card image.", comment: "")
                )
                return
            }

            guard ProfileCardModel.shouldApplyClipboardCopySideEffect(
                isTaskCancelled: Task.isCancelled,
                isMatchingTaskID: copyTaskID == taskID,
                isWindowOpen: isWindowCurrentlyOpen,
                isMiniaturized: isWindowCurrentlyMiniaturized,
                isSystemSuspended: isWindowCurrentlySystemSuspended
            ),
            SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                isWindowOpen: isWindowCurrentlyOpen,
                isTaskCancelled: Task.isCancelled,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
            ) else { return }
            writeRenderedCardToPasteboard(rendered)
            if isSheetVisible {
                showCopiedConfirmation()
            }
        }
        copyTask = task
        SettingsToastCenter.shared.registerWindowScopedTask(id: taskID) {
            task.cancel()
        }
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

    private func saveCardAsPNG() {
        guard ProfileCardModel.canInitiateSavePNG(
            isWindowOpen: isWindowCurrentlyOpen,
            isSheetVisible: isSheetVisible,
            isMiniaturized: isWindowCurrentlyMiniaturized,
            isSystemSuspended: isWindowCurrentlySystemSuspended,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isPresentingSavePanel: isPresentingSavePanel,
            isExportBusy: isExportBusy
        ) else { return }
        isSaving = true
        let startEpoch = SettingsToastCenter.shared.hostSessionEpoch

        let panel = NSSavePanel()
        panel.title = NSLocalizedString("Save Profile Card", comment: "")
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(sanitizedFilename(currentProfile.name))-halo-card.png"

        let modalResponse: NSApplication.ModalResponse = {
            isPresentingSavePanel = true
            defer { isPresentingSavePanel = false }
            return panel.runModal()
        }()
        guard modalResponse == .OK, let url = panel.url else {
            isSaving = false
            return
        }
        guard SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
            isWindowOpen: isWindowCurrentlyOpen,
            isTaskCancelled: false,
            startEpoch: startEpoch,
            currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
        ) else {
            isSaving = false
            return
        }

        // Capture an immutable snapshot up front so mid-warmup profile/theme
        // changes never produce mismatched theme or monogram placeholders.
        let snapshot = makeExportSnapshot()

        // Once the user confirms NSSavePanel, let warmup + render + atomic PNG
        // write finish cleanly while Settings remains open, or cancel cleanly
        // if Settings closes; gate in-sheet UI updates with `isSheetVisible`.
        SettingsToastCenter.shared.unregisterWindowScopedTask(id: saveTaskID)
        saveTask?.cancel()
        let taskID = UUID()
        saveTaskID = taskID
        let task = Task { @MainActor in
            defer {
                SettingsToastCenter.shared.unregisterWindowScopedTask(id: taskID)
                if saveTaskID == taskID {
                    isSaving = false
                    saveTask = nil
                }
            }
            guard ProfileCardModel.shouldApplyExportSideEffect(
                isTaskCancelled: Task.isCancelled,
                isMatchingTaskID: saveTaskID == taskID,
                isWindowOpen: isWindowCurrentlyOpen
            ),
            SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                isWindowOpen: isWindowCurrentlyOpen,
                isTaskCancelled: Task.isCancelled,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
            ) else { return }

            let resolvedSnapshot = await resolveExportSnapshotOffMain(snapshot)
            guard ProfileCardModel.shouldApplyExportSideEffect(
                isTaskCancelled: Task.isCancelled,
                isMatchingTaskID: saveTaskID == taskID,
                isWindowOpen: isWindowCurrentlyOpen
            ),
            SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                isWindowOpen: isWindowCurrentlyOpen,
                isTaskCancelled: Task.isCancelled,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
            ) else { return }

            guard let rendered = renderRetinaCard(using: resolvedSnapshot) else {
                guard ProfileCardModel.shouldApplyExportSideEffect(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: saveTaskID == taskID,
                    isWindowOpen: isWindowCurrentlyOpen
                ),
                SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                    isWindowOpen: isWindowCurrentlyOpen,
                    isTaskCancelled: Task.isCancelled,
                    startEpoch: startEpoch,
                    currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
                ) else { return }
                HaloLog.settings.error("Failed to render profile card PNG")
                presentErrorAlert(
                    title: NSLocalizedString("Could not export profile card", comment: ""),
                    message: NSLocalizedString("Could not render the profile card image.", comment: "")
                )
                return
            }

            guard ProfileCardModel.shouldApplyExportSideEffect(
                isTaskCancelled: Task.isCancelled,
                isMatchingTaskID: saveTaskID == taskID,
                isWindowOpen: isWindowCurrentlyOpen
            ),
            SettingsWindowVisibilityPolicy.shouldApplyWindowScopedSideEffect(
                isWindowOpen: isWindowCurrentlyOpen,
                isTaskCancelled: Task.isCancelled,
                startEpoch: startEpoch,
                currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
            ) else { return }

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
                guard ProfileCardModel.shouldApplyExportSideEffect(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: saveTaskID == taskID,
                    isWindowOpen: isWindowCurrentlyOpen
                ),
                SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: saveTaskID == taskID,
                    isWindowOpen: isWindowCurrentlyOpen,
                    startEpoch: startEpoch,
                    currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
                ) else { return }
                if isSheetVisible {
                    showSavedConfirmation()
                } else {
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
                }
            } catch is CancellationError {
                return
            } catch {
                guard ProfileCardModel.shouldApplyExportSideEffect(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: saveTaskID == taskID,
                    isWindowOpen: isWindowCurrentlyOpen
                ),
                SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: saveTaskID == taskID,
                    isWindowOpen: isWindowCurrentlyOpen,
                    startEpoch: startEpoch,
                    currentEpoch: SettingsToastCenter.shared.hostSessionEpoch
                ) else { return }
                let nsError = error as NSError
                HaloLog.settings.error(
                    "Failed to save profile card PNG (domain=\(nsError.domain) code=\(nsError.code))"
                )
                presentErrorAlert(
                    title: NSLocalizedString("Could not export profile card", comment: ""),
                    message: error.localizedDescription
                )
            }
        }
        saveTask = task
        SettingsToastCenter.shared.registerWindowScopedTask(id: taskID) {
            task.cancel()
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

    private func sanitizedFilename(_ raw: String) -> String {
        ProfileTransfer.sanitizedExportBasename(raw)
    }

    private func presentErrorAlert(title: String, message: String) {
        guard ModalAlertPresentationPolicy.shouldPresentModalAlert(
            isSheetVisible: isSheetVisible && isWindowCurrentlyOpen,
            isPresentingSavePanel: isPresentingSavePanel,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isMiniaturized: SettingsToastCenter.shared.isHostMiniaturized,
            isSystemSuspended: SettingsToastCenter.shared.isHostSystemSuspended
        ) else {
            if isWindowCurrentlyOpen {
                SettingsToastCenter.shared.show(
                    title.isEmpty ? message : title,
                    systemImage: "exclamationmark.triangle.fill",
                    tone: .warning,
                    duration: 3.5
                )
            }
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
        CardPalette(theme: theme, accent: resolvedAmbientColor)
    }

    private var resolvedAmbientColor: Color {
        if let tint = model.ambientTint {
            return tint.swiftUIColor
        }
        if let firstChromatic = model.slots.compactMap(\.identityColor).first(where: { $0.chroma > 0.02 }) {
            return firstChromatic.swiftUIColor
        }
        return IdentityColor(lightness: 0.64, chroma: 0.16, hue: 256).swiftUIColor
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
                    .fill(palette.accent)
                    .frame(width: 9, height: 9)
                    .shadow(color: palette.accent.opacity(0.65), radius: 5)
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
                .foregroundStyle(palette.accent)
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
                    .foregroundStyle(palette.accent)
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
                .foregroundStyle(palette.accent)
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
        if let color = slot.identityColor, color.chroma > 0.01 {
            return color.swiftUIColor
        }
        return palette.neutralDot
    }

    private var footerMark: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [
                                palette.accent,
                                palette.accent.opacity(0.45),
                                palette.primaryText.opacity(0.45),
                                palette.accent,
                            ],
                            center: .center
                        ),
                        lineWidth: 2.2
                    )
                    .frame(width: 18, height: 18)
                Circle()
                    .fill(palette.accent.opacity(0.85))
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
                let tint = slotDotColor(for: slot)
                let initial = String((slot.displayName ?? "A").prefix(1)).uppercased()
                ZStack {
                    RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.45), tint.opacity(0.22)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous)
                        .strokeBorder(tint.opacity(0.65), lineWidth: 1.2)
                    Text(initial)
                        .font(.system(size: iconSize * 0.42, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.primaryText)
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
                    .fill(palette.accent)
                    .frame(width: 6 * hubScale, height: 6 * hubScale)
                    .shadow(color: palette.accent.opacity(0.7), radius: 4)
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

    var isDark: Bool { theme == .dark }

    var backgroundGradient: [Color] {
        if isDark {
            return [
                Color(red: 0.055, green: 0.067, blue: 0.118),
                Color(red: 0.043, green: 0.051, blue: 0.094),
                Color(red: 0.031, green: 0.035, blue: 0.067),
            ]
        }
        return [
            Color(red: 0.976, green: 0.980, blue: 0.992),
            Color(red: 0.941, green: 0.953, blue: 0.976),
            Color(red: 0.914, green: 0.929, blue: 0.961),
        ]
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
        isDark ? Color.white.opacity(0.95) : Color(red: 0.09, green: 0.11, blue: 0.16)
    }

    var secondaryText: Color {
        isDark ? Color.white.opacity(0.68) : Color(red: 0.28, green: 0.32, blue: 0.42)
    }

    var eyebrowText: Color {
        isDark ? Color.white.opacity(0.62) : Color(red: 0.30, green: 0.34, blue: 0.45)
    }

    var footerText: Color {
        isDark ? Color.white.opacity(0.48) : Color(red: 0.36, green: 0.40, blue: 0.50)
    }

    var slotNumberText: Color {
        isDark ? Color.white.opacity(0.36) : Color.black.opacity(0.34)
    }

    var badgeText: Color {
        isDark ? Color.white.opacity(0.88) : Color(red: 0.16, green: 0.20, blue: 0.29)
    }

    var badgeFill: Color {
        isDark ? Color.white.opacity(0.075) : Color.white.opacity(0.74)
    }

    var badgeStroke: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
    }

    var legendRowFill: Color {
        isDark ? Color.white.opacity(0.052) : Color.white.opacity(0.68)
    }

    var legendRowStroke: Color {
        isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.065)
    }

    var neutralDot: Color {
        isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.30)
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
