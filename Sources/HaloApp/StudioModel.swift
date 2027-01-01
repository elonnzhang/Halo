import AppKit
import SwiftUI
import UniformTypeIdentifiers
import HaloCore
import HaloUI

extension StudioStorage {
    struct LoadedArtwork: Sendable {
        let artwork: StudioArtwork
        let missingPicture: Bool
        let missingTexture: Bool

        var hasVisibleMissingAssets: Bool {
            missingTexture || (artwork.theme.backdrop == .image && missingPicture)
        }
    }

    func loadArtwork(for theme: StudioTheme) -> LoadedArtwork {
        var picture: CGImage?
        var missingPicture = false
        if theme.backdrop == .image, let id = theme.picture {
            if let loaded = try? image(id) {
                picture = loaded
            } else {
                missingPicture = true
            }
        }
        var texture: CGImage?
        var missingTexture = false
        if let id = theme.texture {
            if let loaded = try? image(id) {
                texture = loaded
            } else {
                missingTexture = true
            }
        }
        return LoadedArtwork(
            artwork: StudioArtwork(theme: theme, image: picture, texture: texture),
            missingPicture: missingPicture,
            missingTexture: missingTexture
        )
    }

    func artwork(for theme: StudioTheme) throws -> StudioArtwork {
        loadArtwork(for: theme).artwork
    }

    nonisolated func readImport(_ url: URL, isTheme: Bool) async throws -> Data {
        try Task.checkCancellation()
        let limit = isTheme ? StudioThemePackage.maxPackageBytes : StudioThemePackage.maxImageBytes
        let fallbackError: StudioError = isTheme ? .invalidTheme : .invalidImage
        let worker = Task.detached(priority: .userInitiated) { () throws -> Data in
            try StudioThemePackage.readBoundedImportFile(
                at: url,
                maxBytes: limit,
                isCancelled: { Task.isCancelled }
            )
        }
        do {
            return try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw fallbackError
        }
    }
}

enum StudioPreset: CaseIterable {
    case pond, spring, night

    var theme: StudioTheme {
        var value = StudioTheme()
        value.clock.visible = true
        value.dim = 0.14
        switch self {
        case .pond:
            value.backdrop = .pond
            value.shape = .leaf
            value.color = "#50964D"
            value.agents.visible = true
        case .spring:
            value.backdrop = .dawn
            value.shape = .petal
            value.color = "#F392B4"
        case .night:
            value.backdrop = .night
            value.shape = .glass
            value.color = "#78A7E4"
            value.agents.visible = true
        }
        return value
    }
}

@MainActor
final class StudioModel: ObservableObject {
    enum Tab: CaseIterable { case wheel, petal, background, widgets }
    enum ImportKind { case theme, texture, picture }
    enum Target { case theme, picture, texture }

    /// One editor session per profile backed by `StudioHistory<StudioTheme>`.
    /// Locks apply to generation only; continuous gestures coalesce into one
    /// history step until `endGesture()`.
    struct Draft: Sendable {
        private(set) var theme: StudioTheme
        private(set) var applied: StudioTheme
        var locks: Set<StudioTheme.Layer> = []
        private(set) var history = StudioHistory<StudioTheme>()
        private(set) var continuousKey: String?

        var canUndo: Bool {
            continuousKey == nil ? history.canUndo : history.hasEffectiveUndo(from: theme)
        }
        var canRedo: Bool { history.canRedo }
        var modified: Bool { theme != applied }

        init(theme: StudioTheme) {
            self.theme = theme
            self.applied = theme
        }

        mutating func edit(_ next: StudioTheme, coalescing key: String? = nil) {
            guard theme != next else { return }
            if key == nil || key != continuousKey {
                history.record(theme)
            }
            continuousKey = key
            theme = next
        }

        @discardableResult
        mutating func endGesture() -> Bool {
            guard continuousKey != nil else { return false }
            continuousKey = nil
            return history.discardTopIfEqual(to: theme)
        }

        /// Replaces `theme` in place without recording an additional Undo
        /// snapshot, clears `continuousKey`, and discards matching top Undo
        /// and Redo snapshots if present, used when settling an interrupted
        /// widget drag so temporary wheel-overlapping coordinates never split
        /// Undo/Redo history.
        @discardableResult
        mutating func replaceCurrentWithoutHistory(_ next: StudioTheme) -> Bool {
            theme = next
            continuousKey = nil
            let discardedUndo = history.discardTopIfEqual(to: theme)
            _ = history.discardRedoTopIfEqual(to: theme)
            return discardedUndo
        }

        mutating func undo() {
            endGesture()
            guard let previous = history.undo(current: theme) else { return }
            theme = previous
        }

        mutating func redo() {
            endGesture()
            guard let next = history.redo(current: theme) else { return }
            theme = next
        }

        mutating func markApplied() {
            endGesture()
            applied = theme
        }

        mutating func replaceThemeAndMarkApplied(_ next: StudioTheme) {
            endGesture()
            theme = next
            applied = next
            _ = history.discardTopIfEqual(to: theme)
            _ = history.discardRedoTopIfEqual(to: theme)
        }

        mutating func clearHistory() {
            endGesture()
            history.clear()
        }

        var referencedAssetIDs: Set<UUID> {
            var ids = theme.referencedAssetIDs
            ids.formUnion(applied.referencedAssetIDs)
            for snapshot in history.allSnapshots {
                ids.formUnion(snapshot.referencedAssetIDs)
            }
            return ids
        }
    }

    let prefs: AppPreferences
    let storage: StudioStorage
    let activity: StudioActivity
    let wheel = HaloState()
    let tools = StudioTools()
    private let snapshot: (BindingProfile, [String]?) -> WheelSlotSnapshot
    private let applied: (UUID, StudioArtwork) -> Void

    /// Weak registry of live `@MainActor` editor models plus a single-flight
    /// coalescing prune scheduler so profile deletion, `apply()`, `importImage`,
    /// `importTheme`, and `generate` never overlap or prune with stale snapshots.
    private struct WeakModel { weak var value: StudioModel? }
    private static var activeModels: [WeakModel] = []
    private static var assetPruneTask: Task<Void, Never>?
    private static var assetPrunePending = false

    private var activeExportAssets: [UUID: Set<UUID>] = [:]
    private var activeExportID: UUID?
    private var exportFeedbackEpoch: UInt64 = 0

    private var isMutatingStorage: Bool {
        saving || importing || generating || exporting || !activeExportAssets.isEmpty
    }

    private static var hasActiveStorageMutation: Bool {
        activeModels.removeAll { $0.value == nil }
        return activeModels.contains { $0.value?.isMutatingStorage == true }
    }

    static func activeInMemoryReferencedAssetIDs() -> Set<UUID> {
        activeModels.removeAll { $0.value == nil }
        var ids: Set<UUID> = []
        for box in activeModels {
            if let model = box.value {
                ids.formUnion(model.inMemoryReferencedAssetIDs())
            }
        }
        return ids
    }

    static func requestAssetPrune(storage: StudioStorage, prefs: AppPreferences) {
        assetPrunePending = true
        drainAssetPruneIfIdle(storage: storage, prefs: prefs)
    }

    static func drainAssetPruneIfIdle(storage: StudioStorage, prefs: AppPreferences) {
        guard assetPrunePending, assetPruneTask == nil, !hasActiveStorageMutation else { return }
        assetPrunePending = false
        let liveProfileIDs = Set(prefs.profiles.map(\.id))
        let extraReferenced = activeInMemoryReferencedAssetIDs()
        assetPruneTask = Task { @MainActor in
            _ = await storage.pruneOrphanAssets(
                activeProfileIDs: liveProfileIDs,
                keeping: extraReferenced
            )
            assetPruneTask = nil
            if assetPrunePending {
                drainAssetPruneIfIdle(storage: storage, prefs: prefs)
            }
        }
    }

    static func waitForActiveAssetPrune() async {
        while !Task.isCancelled, let task = assetPruneTask {
            await task.value
        }
    }

    private var drafts: [UUID: Draft] = [:]
    private var selectedApps: [UUID: String] = [:]
    private var pendingReview: [UUID: (tool: String, theme: StudioTheme)] = [:]
    private var appliedByTool: [UUID: (tool: String, theme: StudioTheme)] = [:]

    private struct InFlightAssetRequest: Equatable {
        let profileID: UUID
        let picture: UUID?
        let texture: UUID?
    }

    private var revision = UUID()
    nonisolated(unsafe) private var job: Task<Void, Never>?
    nonisolated(unsafe) private var importTask: Task<Void, Never>?
    nonisolated(unsafe) private var exportTask: Task<Void, Never>?
    nonisolated(unsafe) private var assetTask: Task<Void, Never>?
    private var inFlightAssetRequest: InFlightAssetRequest?
    private var assetTaskGeneration: UInt64 = 0
    nonisolated(unsafe) private var pulseClearTask: Task<Void, Never>?
    nonisolated(unsafe) private var colorWarmupTask: Task<Void, Never>?
    private var colorWarmupGeneration: UInt64 = 0
    private var attemptedNameWarmupBundleIDs: Set<String> = []
    private var attemptedIconWarmupBundleIDs: Set<String> = []
    private var cachedRunningDockBundleIDs: [String]?
    nonisolated(unsafe) private var runningDockScanTask: Task<Void, Never>?
    private var runningDockScanGeneration: UInt64 = 0
    private var cachedRunningBundleIDs: Set<String> = []
    nonisolated(unsafe) private var runningStateRefreshTask: Task<Void, Never>?
    private var runningStateRefreshGeneration: UInt = 0
    private var sourceSlots: [HaloSlot] = []
    private var loadedProfiles: Set<UUID> = []
    private var failedAssetIDs: Set<UUID> = []
    private var loadedPictureID: UUID?
    private var loadedTextureID: UUID?

    @Published private(set) var profileID: UUID
    @Published private(set) var draft = Draft(theme: .init()) {
        didSet {
            if !draft.theme.ripple && (pulse != nil || pulseClearTask != nil) {
                clearPulse()
            }
        }
    }
    @Published private(set) var artwork = StudioArtwork()
    @Published private(set) var isWindowOpen = false
    @Published private(set) var isMiniaturized = false
    @Published private(set) var isSystemSuspended = false
    private var needsSlotRefreshOnResume = false
    @Published private(set) var loading = true
    @Published private(set) var saving = false
    @Published private(set) var generating = false
    private var generatingIsTest = false
    @Published private(set) var importing = false
    @Published private(set) var exporting = false
    @Published var tab: Tab = .wheel {
        didSet {
            if tab != .wheel && showHandles {
                showHandles = false
            }
        }
    }
    @Published private var selectedAppID: String?
    @Published var previewCount = 0
    @Published var target: Target = .theme
    @Published var prompt = ""
    @Published var message = ""
    @Published var immersive = false {
        didSet {
            if immersive != oldValue {
                wheel.phase = .idle
                if immersive {
                    invalidateActiveContourDrag()
                }
            }
        }
    }
    @Published var toolSheet = false {
        didSet {
            if oldValue, !toolSheet {
                recoverDeletedProfileAfterOverlayDismissal()
            }
        }
    }
    @Published var isPresentingModalPanel: Bool = false {
        didSet {
            if oldValue, !isPresentingModalPanel {
                recoverDeletedProfileAfterOverlayDismissal()
            }
        }
    }

    private func recoverDeletedProfileAfterOverlayDismissal() {
        guard !toolSheet,
              !isPresentingModalPanel,
              isWindowOpen,
              !saving,
              !prefs.profiles.contains(where: { $0.id == profileID })
        else { return }
        if isMiniaturized || isSystemSuspended {
            noteDeferredSlotRefresh()
        } else {
            selectProfile(prefs.activeProfileID)
        }
    }
    private struct ActiveWidgetDrag: Equatable {
        let profileID: UUID
        let kind: StudioWidgets.Kind
        let settled: StudioTheme.Widget
        let sessionToken: UInt64
    }

    private var activeWidgetDrag: ActiveWidgetDrag?
    @Published private(set) var widgetDragInvalidationToken: UInt64 = 0
    @Published private(set) var contourDragInvalidationToken: UInt64 = 0
    @Published private(set) var showHandles = false {
        didSet {
            if oldValue, !showHandles {
                invalidateActiveContourDrag()
            }
        }
    }
    @Published private(set) var pulse: RippleSignal?
    @Published private(set) var pulseID: UInt64 = 0
    @Published private(set) var stageFocusReset = 0

    init(prefs: AppPreferences, storage: StudioStorage, activity: StudioActivity,
         snapshot: @escaping (BindingProfile, [String]?) -> WheelSlotSnapshot,
         applied: @escaping (UUID, StudioArtwork) -> Void) {
        self.prefs = prefs
        self.storage = storage
        self.activity = activity
        self.snapshot = snapshot
        self.applied = applied
        self.profileID = prefs.activeProfileID
        Self.activeModels.removeAll { $0.value == nil }
        Self.activeModels.append(WeakModel(value: self))
        wheel.phase = .idle
        wheel.summonProgress = 1
        wheel.onCommit = { [weak self] in
            guard let self else { return }
            defer { self.wheel.phase = .idle }
            guard StudioWindowLifecyclePolicy.canInteractWithStageWheel(
                isImmersive: self.immersive,
                canEditDraft: self.canEditDraftLive,
                isLoading: self.loading,
                isSaving: self.saving,
                isPresentingModalPanel: self.isPresentingModalPanel || (NSApp?.modalWindow != nil),
                isToolSheetPresented: self.toolSheet,
                isWindowOpen: self.isWindowOpen,
                isMiniaturized: self.isMiniaturized,
                isSystemSuspended: self.isSystemSuspended
            ) else { return }
            guard let index = self.wheel.currentHoverSlot,
                  let slot = LauncherSlotLookupPolicy.slot(
                      withID: index,
                      in: self.wheel.slots,
                      slotCount: self.wheel.slotCount
                  ) else { return }
            self.triggerPulse(color: slot.identityColor)
            if !self.immersive {
                self.stageFocusReset &+= 1
                if let app = slot.app { self.selectPetal(app.bundleID) }
            }
        }
    }

    deinit {
        job?.cancel()
        importTask?.cancel()
        exportTask?.cancel()
        assetTask?.cancel()
        pulseClearTask?.cancel()
        colorWarmupTask?.cancel()
        runningDockScanTask?.cancel()
        runningStateRefreshTask?.cancel()
    }

    private func cancelAssetTask() {
        assetTask?.cancel()
        assetTask = nil
        inFlightAssetRequest = nil
        assetTaskGeneration &+= 1
    }

    private func setArtwork(
        _ next: StudioArtwork,
        pictureID: UUID?,
        textureID: UUID?
    ) {
        loadedPictureID = next.image != nil ? pictureID : nil
        loadedTextureID = next.texture != nil ? textureID : nil
        artwork = next
        wheel.artwork = next
    }

    private func syncFailedAssetIDs(for loaded: StudioStorage.LoadedArtwork) {
        let loadedTheme = loaded.artwork.theme
        if loadedTheme.backdrop == .image, let picID = loadedTheme.picture {
            if loaded.missingPicture {
                failedAssetIDs.insert(picID)
            } else {
                failedAssetIDs.remove(picID)
            }
        }
        if let texID = loadedTheme.texture {
            if loaded.missingTexture {
                failedAssetIDs.insert(texID)
            } else {
                failedAssetIDs.remove(texID)
            }
        }
    }

    private func cancelColorWarmup() {
        colorWarmupTask?.cancel()
        colorWarmupTask = nil
        colorWarmupGeneration &+= 1
    }

    private func cancelRunningDockScan() {
        runningDockScanTask?.cancel()
        runningDockScanTask = nil
        runningDockScanGeneration &+= 1
    }

    private func cancelRunningStateRefresh() {
        runningStateRefreshTask?.cancel()
        runningStateRefreshTask = nil
        runningStateRefreshGeneration &+= 1
    }

    private func triggerPulse(color: IdentityColor) {
        guard theme.ripple else {
            clearPulse()
            return
        }
        pulseClearTask?.cancel()
        pulseID &+= 1
        let firedID = pulseID
        pulse = RippleSignal(color: color)
        pulseClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(320))
            guard let self, !Task.isCancelled, self.pulseID == firedID else { return }
            self.pulse = nil
            self.pulseClearTask = nil
        }
    }

    private func clearPulse() {
        pulseClearTask?.cancel()
        pulseClearTask = nil
        pulse = nil
        pulseID &+= 1
    }

    var theme: StudioTheme { draft.theme }
    var actualSlotCount: Int { max(1, sourceSlots.count) }

    /// Full profile slot apps, always independent of temporary `previewCount`.
    var profileApps: [AppRef?] { sourceSlots.map(\.app) }

    /// Ordered unique apps in the active profile for per-app petal customization.
    var profileUniqueApps: [AppRef] {
        var seen: Set<String> = []
        return sourceSlots.compactMap(\.app).filter { seen.insert($0.bundleID).inserted }
    }

    var selectedID: String? {
        if let id = selectedAppID, profileUniqueApps.contains(where: { $0.bundleID == id }) {
            return id
        }
        return profileUniqueApps.first?.bundleID
    }

    /// True when the selected app occupies a slot of the current preview wheel.
    var selectedPetalIsVisible: Bool {
        guard let id = selectedID else { return true }
        return wheel.slots.contains { $0.app?.bundleID == id }
    }

    /// Explicit selection reveals an app outside a shortened preview. Resizing
    /// the preview itself keeps the current selection and the requested size.
    func selectPetal(_ id: String) {
        guard StudioWindowLifecyclePolicy.canNavigatePetal(
            isImmersive: immersive,
            canEditDraft: canEditDraftLive
        ), profileUniqueApps.contains(where: { $0.bundleID == id }) else { return }
        endNonWidgetGesture()
        showHandles = false
        selectedAppID = id
        selectedApps[profileID] = id
        tab = .petal
        wheel.phase = .idle
        if !selectedPetalIsVisible { resizePreview(0) }
    }

    /// Cycles through the profile's unique apps, wrapping at both ends.
    func stepPetal(forward: Bool) {
        guard StudioWindowLifecyclePolicy.canNavigatePetal(
            isImmersive: immersive,
            canEditDraft: canEditDraftLive
        ) else { return }
        let apps = profileUniqueApps
        guard apps.count > 1, let selectedID,
              let index = apps.firstIndex(where: { $0.bundleID == selectedID }) else { return }
        let step = forward ? 1 : -1
        selectPetal(apps[(index + step + apps.count) % apps.count].bundleID)
    }

    func finishPetalEditing() {
        guard StudioWindowLifecyclePolicy.canNavigatePetal(
            isImmersive: immersive,
            canEditDraft: canEditDraftLive
        ) else { return }
        endNonWidgetGesture()
        showHandles = false
        tab = .wheel
        wheel.phase = .idle
    }

    var hasNoApps: Bool { sourceSlots.allSatisfy { $0.app == nil } }

    func open(activeProfileID id: UUID) {
        let wasWindowOpen = isWindowOpen
        if !isWindowOpen {
            isWindowOpen = true
        }
        if isMiniaturized {
            isMiniaturized = false
        }
        if isSystemSuspended {
            isSystemSuspended = false
        }
        needsSlotRefreshOnResume = false
        if !wasWindowOpen {
            tools.cancelAllProbes(
                retainForResume: StudioToolProbePolicy.shouldRetainCancelledProbesForResume(
                    isWindowClosing: true
                )
            )
        } else if StudioToolProbePolicy.shouldResumeCancelledProbes(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended
        ) {
            tools.resumeCancelledProbes()
        }
        failedAssetIDs.removeAll()
        if loadedProfiles.contains(id), profileID == id, !loading {
            if let profile = prefs.profiles.first(where: { $0.id == id }) {
                refreshSlots(profile)
            }
            let plan = StudioArtworkHydrationPolicy.plan(
                for: draft.theme,
                cachedPictureID: loadedPictureID,
                hasCachedPicture: artwork.image != nil,
                cachedTextureID: loadedTextureID,
                hasCachedTexture: artwork.texture != nil,
                failedAssetIDs: failedAssetIDs
            )
            let dropUnusedPicture = artwork.image != nil
                && !StudioArtworkHydrationPolicy.shouldReuseCachedPicture(
                    for: draft.theme,
                    cachedPictureID: loadedPictureID,
                    hasCachedPicture: artwork.image != nil
                )
            if plan.needsLoad || dropUnusedPicture {
                hydrateArtwork(for: id, theme: draft.theme)
            }
            activity.selectProfile(id)
            syncActivityForCurrentDraft()
            return
        }
        selectProfile(id)
    }

    var canSelectProfile: Bool {
        StudioWindowLifecyclePolicy.canSelectProfile(
            isSaving: saving,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: false,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        )
    }

    private var canSelectProfileLive: Bool {
        StudioWindowLifecyclePolicy.canSelectProfile(
            isSaving: saving,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        )
    }

    func selectProfile(_ id: UUID) {
        guard canSelectProfileLive,
              let profile = prefs.profiles.first(where: { $0.id == id }) else { return }
        if profileID == id, loadedProfiles.contains(id), !loading {
            return
        }
        exportFeedbackEpoch &+= 1
        invalidateActiveContourDrag()
        if !loading, loadedProfiles.contains(profileID) {
            settleAndInvalidateActiveWidgetDrag(updateArtwork: false)
            draft.endGesture()
            drafts[profileID] = draft
            if let selectedAppID { selectedApps[profileID] = selectedAppID }
        } else if activeWidgetDrag != nil {
            activeWidgetDrag = nil
            widgetDragInvalidationToken &+= 1
        }
        cancelInFlightOperations(clearMessage: true)
        cancelAssetTask()
        cancelColorWarmup()
        cancelRunningStateRefresh()
        clearPulse()
        failedAssetIDs.removeAll()
        showHandles = false
        profileID = id
        previewCount = 0
        if StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended
        ) {
            needsSlotRefreshOnResume = false
        }
        refreshSlots(profile)
        selectedAppID = selectedApps[id].flatMap { saved in
            profileUniqueApps.contains(where: { $0.bundleID == saved }) ? saved : nil
        } ?? profileUniqueApps.first?.bundleID
        activity.selectProfile(id)

        if let existing = drafts[id], loadedProfiles.contains(id) {
            draft = existing
            loading = false
            hydrateArtwork(for: id, theme: existing.theme)
            syncActivityForCurrentDraft()
            return
        }

        // Clear the previous profile's draft and artwork before entering async
        // load so its "Edited" flag and backdrop/petals never leak onto the
        // newly selected profile while disk I/O is in flight.
        draft = Draft(theme: .init())
        setArtwork(StudioArtwork(), pictureID: nil, textureID: nil)
        loading = true
        cancelAssetTask()
        let generation = assetTaskGeneration
        assetTask = Task { [weak self, storage] in
            defer {
                if let self, self.assetTaskGeneration == generation {
                    self.assetTask = nil
                    self.inFlightAssetRequest = nil
                }
            }
            let value: StudioTheme
            do {
                value = try await storage.load(id)
            } catch {
                guard let self, !Task.isCancelled, self.profileID == id else { return }
                self.fallbackForCorruptProfile(id)
                return
            }
            let loaded = await storage.loadArtwork(for: value)
            guard let self, !Task.isCancelled, self.profileID == id else { return }
            self.syncFailedAssetIDs(for: loaded)
            let loadedDraft = Draft(theme: value)
            self.draft = loadedDraft
            self.drafts[id] = loadedDraft
            self.loadedProfiles.insert(id)
            self.syncHandlesVisibility(for: loadedDraft.theme.shape)
            self.setArtwork(
                loaded.artwork,
                pictureID: value.backdrop == .image ? value.picture : nil,
                textureID: value.texture
            )
            self.loading = false
            self.syncActivityForCurrentDraft()
            if loaded.hasVisibleMissingAssets {
                self.message = NSLocalizedString("Some saved image assets could not be loaded.", comment: "")
            }
            if self.needsSlotRefreshOnResume,
               StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
                   isWindowOpen: self.isWindowOpen,
                   isMiniaturized: self.isMiniaturized,
                   isSystemSuspended: self.isSystemSuspended
               ),
               let latestProfile = self.prefs.profiles.first(where: { $0.id == id }) {
                self.needsSlotRefreshOnResume = false
                self.refreshSlots(latestProfile)
            }
        }
    }

    private func suspendDisplayOnlyWork() {
        if runningDockScanTask != nil || runningStateRefreshTask != nil || colorWarmupTask != nil {
            needsSlotRefreshOnResume = true
        }
        cancelRunningDockScan()
        cancelRunningStateRefresh()
        cancelColorWarmup()
        tools.cancelAllProbes(
            retainForResume: StudioToolProbePolicy.shouldRetainCancelledProbesForResume(
                isWindowClosing: false
            )
        )
        if pulse != nil || pulseClearTask != nil {
            clearPulse()
        }
    }

    private func flushDeferredRefreshIfResumed() {
        guard StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended
        ) else { return }

        if StudioToolProbePolicy.shouldResumeCancelledProbes(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended
        ) {
            tools.resumeCancelledProbes()
        }

        let profileMissing = !prefs.profiles.contains(where: { $0.id == profileID })
        guard needsSlotRefreshOnResume || profileMissing else { return }

        if profileMissing {
            if canSelectProfileLive {
                needsSlotRefreshOnResume = false
                selectProfile(prefs.activeProfileID)
            }
            return
        }

        guard !loading else { return }
        needsSlotRefreshOnResume = false
        if let profile = prefs.profiles.first(where: { $0.id == profileID }) {
            refreshSlots(profile)
        }
    }

    func setMiniaturized(_ miniaturized: Bool) {
        if miniaturized {
            invalidateActiveContourDrag()
            if !isMiniaturized {
                isMiniaturized = true
            }
            suspendDisplayOnlyWork()
            return
        }

        if isMiniaturized {
            isMiniaturized = false
        }
        flushDeferredRefreshIfResumed()
    }

    func setSystemSuspended(_ suspended: Bool) {
        if suspended {
            guard isWindowOpen, !isSystemSuspended else { return }
            invalidateActiveContourDrag()
            endNonWidgetGesture()
            isSystemSuspended = true
            suspendDisplayOnlyWork()
            return
        }

        guard isSystemSuspended else { return }
        isSystemSuspended = false
        flushDeferredRefreshIfResumed()
    }

    func noteDeferredSlotRefresh() {
        needsSlotRefreshOnResume = true
    }

    func prepareForClose() {
        exportFeedbackEpoch &+= 1
        invalidateActiveContourDrag()
        let preserveTheme = StudioWindowLifecyclePolicy.shouldPreserveDraftThemeArtworkOnClose(
            isLoading: loading,
            isProfileLoaded: loadedProfiles.contains(profileID)
        )
        if preserveTheme {
            settleAndInvalidateActiveWidgetDrag(updateArtwork: false)
            draft.endGesture()
            drafts[profileID] = draft
            if let selectedAppID { selectedApps[profileID] = selectedAppID }
        } else {
            if activeWidgetDrag != nil {
                activeWidgetDrag = nil
                widgetDragInvalidationToken &+= 1
            }
            draft = Draft(theme: .init())
        }
        if isWindowOpen {
            isWindowOpen = false
        }
        attemptedNameWarmupBundleIDs.removeAll()
        attemptedIconWarmupBundleIDs.removeAll()
        if isMiniaturized {
            isMiniaturized = false
        }
        if isSystemSuspended {
            isSystemSuspended = false
        }
        needsSlotRefreshOnResume = false
        loading = false
        toolSheet = false
        immersive = false
        showHandles = false
        clearPulse()
        cancelColorWarmup()
        cancelRunningDockScan()
        cancelRunningStateRefresh()
        cancelAssetTask()
        tools.cancelAllProbes(
            retainForResume: StudioToolProbePolicy.shouldRetainCancelledProbesForResume(
                isWindowClosing: true
            )
        )
        cancelInFlightOperations(clearMessage: true)
        cancelInFlightExport()
        if StudioWindowLifecyclePolicy.shouldReleaseDecodedArtworkOnClose() {
            setArtwork(
                preserveTheme ? StudioArtwork(theme: draft.theme) : StudioArtwork(),
                pictureID: nil,
                textureID: nil
            )
        }
    }

    private func pruneDeletedProfileState(keeping liveIDs: Set<UUID>) {
        drafts = drafts.filter { liveIDs.contains($0.key) }
        selectedApps = selectedApps.filter { liveIDs.contains($0.key) }
        pendingReview = pendingReview.filter { liveIDs.contains($0.key) }
        appliedByTool = appliedByTool.filter { liveIDs.contains($0.key) }
        loadedProfiles = loadedProfiles.intersection(liveIDs)
        activity.prune(keeping: liveIDs)
    }

    private func resetForDeletedProfileWhileClosed() {
        pruneDeletedProfileState(keeping: Set(prefs.profiles.map(\.id)))
        cancelColorWarmup()
        cancelRunningDockScan()
        cancelRunningStateRefresh()
        cancelAssetTask()
        clearPulse()
        failedAssetIDs.removeAll()
        profileID = prefs.activeProfileID
        draft = Draft(theme: .init())
        setArtwork(StudioArtwork(), pictureID: nil, textureID: nil)
        selectedAppID = nil
        showHandles = false
        loading = true
    }

    func syncProfiles(
        _ profiles: [BindingProfile],
        isWindowOpen: Bool = true,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) {
        let liveIDs = Set(profiles.map(\.id))
        pruneDeletedProfileState(keeping: liveIDs)

        guard isWindowOpen else {
            if !liveIDs.contains(profileID) {
                resetForDeletedProfileWhileClosed()
            }
            return
        }

        let effectiveMiniaturized = isMiniaturized || self.isMiniaturized
        let effectiveSystemSuspended = isSystemSuspended || self.isSystemSuspended
        guard StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
            isWindowOpen: isWindowOpen,
            isMiniaturized: effectiveMiniaturized,
            isSystemSuspended: effectiveSystemSuspended
        ) else {
            noteDeferredSlotRefresh()
            return
        }

        if let selected = profiles.first(where: { $0.id == profileID }) {
            refreshSlots(selected)
        } else {
            selectProfile(prefs.activeProfileID)
        }
    }

    func refreshSlots(_ profile: BindingProfile, triggerDockScan: Bool = true) {
        cancelColorWarmup()
        cancelRunningStateRefresh()
        let canRunLiveRefresh = StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
        let current: WheelSlotSnapshot
        if profile.slotSource == .runningDockApps {
            current = snapshot(profile, cachedRunningDockBundleIDs ?? [])
            if triggerDockScan {
                if canRunLiveRefresh {
                    scheduleRunningDockScan(for: profile)
                } else if isWindowOpen && (isMiniaturized || isSystemSuspended) {
                    noteDeferredSlotRefresh()
                }
            }
        } else {
            cancelRunningDockScan()
            current = snapshot(profile, nil)
        }
        var seenSlotBundleIDs = Set<String>()
        var distinctSlotBundleIDs: [String] = []
        for slot in current.slots {
            guard let bundleID = slot.app?.bundleID, !bundleID.isEmpty else { continue }
            if seenSlotBundleIDs.insert(bundleID).inserted {
                distinctSlotBundleIDs.append(bundleID)
            }
        }
        let runningBundleIDs = StudioSlotRunStatePolicy.seededRunningBundleIDs(
            slotSource: profile.slotSource,
            cachedRunningDockBundleIDs: cachedRunningDockBundleIDs,
            cachedRunningBundleIDs: cachedRunningBundleIDs
        )
        sourceSlots = current.slots.map { slot in
            let runState: HaloSlot.RunState
            if let bundleID = slot.app?.bundleID {
                runState = runningBundleIDs.contains(bundleID) ? .running : .launchable
            } else {
                runState = .empty
            }
            return HaloSlot(
                id: slot.index,
                app: slot.app,
                identityColor: slot.identityColor,
                runState: runState,
                isPinned: slot.isPinned
            )
        }
        wheel.profileTint = profile.tint
        resizePreview(previewCount, cancelTasks: false)
        if let currentID = selectedAppID, !profileUniqueApps.contains(where: { $0.bundleID == currentID }) {
            selectedAppID = profileUniqueApps.first?.bundleID
        } else if selectedAppID == nil {
            selectedAppID = profileUniqueApps.first?.bundleID
        }

        if !distinctSlotBundleIDs.isEmpty {
            if canRunLiveRefresh {
                scheduleRunningStateRefresh(for: profile.id, bundleIDs: distinctSlotBundleIDs)
            } else if isWindowOpen && (isMiniaturized || isSystemSuspended) {
                noteDeferredSlotRefresh()
            }
        }

        guard canRunLiveRefresh else {
            if isWindowOpen && (isMiniaturized || isSystemSuspended) {
                noteDeferredSlotRefresh()
            }
            return
        }

        guard let delegate = NSApp?.delegate as? AppDelegate else { return }
        let overrides = profile.identityOverrides
        let missingColorBundleIDs = distinctSlotBundleIDs.filter { bid in
            !overrides.keys.contains(bid) && !delegate.hasCachedIdentityColor(for: bid)
        }
        let missingNameBundleIDs = WheelSlotNameWarmupPolicy.missingNameBundleIDs(
            in: current,
            hasCachedName: { [self] bid in
                self.attemptedNameWarmupBundleIDs.contains(bid) || delegate.hasCachedName(for: bid)
            }
        )
        let coldIconBundleIDs = distinctSlotBundleIDs.filter { bid in
            !attemptedIconWarmupBundleIDs.contains(bid) && AppIconResolver.cachedIcon(for: bid) == nil
        }
        guard !coldIconBundleIDs.isEmpty || !missingColorBundleIDs.isEmpty || !missingNameBundleIDs.isEmpty else {
            return
        }

        let generation = colorWarmupGeneration
        let targetProfileID = profile.id
        let colorsToWarm = missingColorBundleIDs
        let namesToWarm = missingNameBundleIDs
        let iconsToWarm = coldIconBundleIDs
        colorWarmupTask = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> (colors: [String: IdentityColor?], names: [String: String]) in
                var extracted: [String: IdentityColor?] = [:]
                if !colorsToWarm.isEmpty {
                    let extractor = DominantColorExtractor()
                    extracted.reserveCapacity(colorsToWarm.count)
                    for bundleID in colorsToWarm {
                        if Task.isCancelled { return (extracted, [:]) }
                        guard let cg = AppIconResolver.cachedCGIcon(for: bundleID)
                            ?? AppIconResolver.cgIcon(for: bundleID)
                        else { continue }
                        extracted.updateValue(extractor.extract(from: cg), forKey: bundleID)
                    }
                }
                var resolvedNames: [String: String] = [:]
                if !namesToWarm.isEmpty {
                    resolvedNames.reserveCapacity(namesToWarm.count)
                    for bundleID in namesToWarm {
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
                for bundleID in iconsToWarm {
                    if Task.isCancelled { return (extracted, resolvedNames) }
                    if AppIconResolver.cachedIcon(for: bundleID) == nil {
                        AppIconResolver.prefetchIcon(bundleID: bundleID)
                    }
                }
                return (extracted, resolvedNames)
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self,
                  !Task.isCancelled,
                  self.colorWarmupGeneration == generation,
                  StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
                      isWindowOpen: self.isWindowOpen,
                      isMiniaturized: self.isMiniaturized,
                      isSystemSuspended: self.isSystemSuspended
                  ),
                  self.profileID == targetProfileID
            else { return }
            self.colorWarmupTask = nil
            self.attemptedNameWarmupBundleIDs.formUnion(namesToWarm)
            self.attemptedIconWarmupBundleIDs.formUnion(iconsToWarm)
            let extracted = result.colors
            let resolvedNames = result.names
            guard !extracted.isEmpty || !resolvedNames.isEmpty else { return }
            let liveDelegate = NSApp?.delegate as? AppDelegate
            if !extracted.isEmpty {
                liveDelegate?.seedIdentityColorCache(extracted)
                self.applyResolvedColorsInPlace(
                    extracted: extracted,
                    profileID: targetProfileID,
                    delegate: liveDelegate
                )
            }
            if !resolvedNames.isEmpty {
                liveDelegate?.seedNameCache(resolvedNames)
                self.applyResolvedNamesInPlace(resolvedNames)
            }
        }
    }

    private func scheduleRunningDockScan(for profile: BindingProfile) {
        cancelRunningDockScan()
        let generation = runningDockScanGeneration
        let targetProfileID = profile.id
        runningDockScanTask = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                AppDelegate.orderedRunningDockBundleIDs()
            }
            let scanned = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self,
                  !Task.isCancelled,
                  self.runningDockScanGeneration == generation,
                  StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
                      isWindowOpen: self.isWindowOpen,
                      isMiniaturized: self.isMiniaturized,
                      isSystemSuspended: self.isSystemSuspended
                  ),
                  self.profileID == targetProfileID
            else { return }
            self.runningDockScanTask = nil
            let wasInitialNil = self.cachedRunningDockBundleIDs == nil
            let previousScanned = self.cachedRunningDockBundleIDs
            self.cachedRunningDockBundleIDs = scanned
            guard let latestProfile = self.prefs.profiles.first(where: { $0.id == targetProfileID }),
                  latestProfile.slotSource == .runningDockApps
            else { return }
            if wasInitialNil || scanned != previousScanned {
                self.refreshSlots(latestProfile, triggerDockScan: false)
            }
        }
    }

    func refreshRunningStatesForCurrentSlots() {
        guard StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended
        ) else {
            if isWindowOpen && (isMiniaturized || isSystemSuspended) {
                noteDeferredSlotRefresh()
            }
            return
        }
        var seen = Set<String>()
        var distinctIDs: [String] = []
        for slot in sourceSlots {
            guard let bundleID = slot.app?.bundleID, !bundleID.isEmpty else { continue }
            if seen.insert(bundleID).inserted {
                distinctIDs.append(bundleID)
            }
        }
        guard !distinctIDs.isEmpty else { return }
        scheduleRunningStateRefresh(for: profileID, bundleIDs: distinctIDs)
    }

    private func scheduleRunningStateRefresh(for targetProfileID: UUID, bundleIDs: [String]) {
        cancelRunningStateRefresh()
        let generation = runningStateRefreshGeneration
        runningStateRefreshTask = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .utility) { () -> Set<String> in
                var live = Set<String>()
                live.reserveCapacity(bundleIDs.count)
                for bundleID in bundleIDs {
                    if Task.isCancelled { return live }
                    if NSRunningApplication.haloLiveInstance(forBundleID: bundleID) != nil {
                        live.insert(bundleID)
                    }
                }
                return live
            }
            let liveInBatch = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self,
                  !Task.isCancelled,
                  self.runningStateRefreshGeneration == generation,
                  StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
                      isWindowOpen: self.isWindowOpen,
                      isMiniaturized: self.isMiniaturized,
                      isSystemSuspended: self.isSystemSuspended
                  ),
                  self.profileID == targetProfileID
            else { return }
            self.runningStateRefreshTask = nil
            self.cachedRunningBundleIDs.subtract(bundleIDs)
            self.cachedRunningBundleIDs.formUnion(liveInBatch)
            if let nextSource = self.applyRunningBundleIDs(self.cachedRunningBundleIDs, to: self.sourceSlots) {
                self.sourceSlots = nextSource
            }
            if let nextWheel = self.applyRunningBundleIDs(self.cachedRunningBundleIDs, to: self.wheel.slots) {
                self.wheel.slots = nextWheel
            }
        }
    }

    private static func policyRunState(_ state: HaloSlot.RunState) -> StudioSlotRunStatePolicy.RunState {
        switch state {
        case .empty: return .empty
        case .running: return .running
        case .launchable: return .launchable
        case .launching: return .launching
        case .failed: return .failed
        }
    }

    private static func haloRunState(_ state: StudioSlotRunStatePolicy.RunState) -> HaloSlot.RunState {
        switch state {
        case .empty: return .empty
        case .running: return .running
        case .launchable: return .launchable
        case .launching: return .launching
        case .failed: return .failed
        }
    }

    private func applyRunningBundleIDs(_ runningIDs: Set<String>, to slots: [HaloSlot]) -> [HaloSlot]? {
        let entries = slots.map {
            StudioSlotRunStatePolicy.SlotEntry(
                bundleID: $0.app?.bundleID,
                runState: Self.policyRunState($0.runState)
            )
        }
        guard let updated = StudioSlotRunStatePolicy.applyRunningBundleIDs(runningIDs, to: entries) else {
            return nil
        }
        return zip(slots, updated).map { slot, entry in
            var copy = slot
            copy.runState = Self.haloRunState(entry.runState)
            return copy
        }
    }

    private func applyResolvedColorsInPlace(
        extracted: [String: IdentityColor?],
        profileID targetProfileID: UUID,
        delegate: AppDelegate?
    ) {
        var resolvedBySlot: [Int: IdentityColor] = [:]
        if let delegate,
           let profile = prefs.profiles.first(where: { $0.id == targetProfileID }) {
            let currentBundleIDs = sourceSlots.compactMap { $0.app?.bundleID }
            let refreshed = delegate.wheelSnapshot(
                profile: profile,
                runningDockBundleIDs: profile.slotSource == .runningDockApps ? currentBundleIDs : nil,
                cachedColorsOnly: true
            )
            let byIndex = Dictionary(
                refreshed.slots.map { ($0.index, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            for slot in sourceSlots {
                guard let bundleID = slot.app?.bundleID else { continue }
                if let fresh = byIndex[slot.id], fresh.app?.bundleID == bundleID {
                    resolvedBySlot[slot.id] = fresh.identityColor
                } else if let raw = extracted[bundleID], let color = raw {
                    resolvedBySlot[slot.id] = color.sanitized()
                }
            }
        } else {
            for slot in sourceSlots {
                guard let bundleID = slot.app?.bundleID,
                      let raw = extracted[bundleID],
                      let color = raw
                else { continue }
                resolvedBySlot[slot.id] = color.sanitized()
            }
        }
        guard !resolvedBySlot.isEmpty else { return }

        var nextSourceSlots = sourceSlots
        var didUpdateSource = false
        for index in nextSourceSlots.indices {
            let slotID = nextSourceSlots[index].id
            if let color = resolvedBySlot[slotID],
               nextSourceSlots[index].identityColor != color {
                nextSourceSlots[index].identityColor = color
                didUpdateSource = true
            }
        }
        if didUpdateSource {
            sourceSlots = nextSourceSlots
        }

        var nextWheelSlots = wheel.slots
        var didUpdateWheel = false
        for index in nextWheelSlots.indices {
            let slotID = nextWheelSlots[index].id
            if let color = resolvedBySlot[slotID],
               nextWheelSlots[index].app != nil,
               nextWheelSlots[index].identityColor != color {
                nextWheelSlots[index].identityColor = color
                didUpdateWheel = true
            }
        }
        if didUpdateWheel {
            wheel.slots = nextWheelSlots
        }
    }

    private func applyResolvedNamesInPlace(_ resolvedNames: [String: String]) {
        guard !resolvedNames.isEmpty else { return }
        let currentSourceStates = sourceSlots.map {
            WheelSlotNameWarmupPolicy.SlotNameState(
                slotID: $0.id,
                bundleID: $0.app?.bundleID,
                appName: $0.app?.name
            )
        }
        let sourceUpdates = WheelSlotNameWarmupPolicy.resolvedNameUpdates(
            currentSlots: currentSourceStates,
            resolvedNames: resolvedNames
        )
        if !sourceUpdates.isEmpty {
            var nextSourceSlots = sourceSlots
            var didUpdateSource = false
            for index in nextSourceSlots.indices {
                let slotID = nextSourceSlots[index].id
                if let updatedName = sourceUpdates[slotID],
                   let app = nextSourceSlots[index].app,
                   app.name != updatedName {
                    nextSourceSlots[index].app = AppRef(bundleID: app.bundleID, name: updatedName)
                    didUpdateSource = true
                }
            }
            if didUpdateSource {
                objectWillChange.send()
                sourceSlots = nextSourceSlots
            }
        }

        let currentWheelStates = wheel.slots.map {
            WheelSlotNameWarmupPolicy.SlotNameState(
                slotID: $0.id,
                bundleID: $0.app?.bundleID,
                appName: $0.app?.name
            )
        }
        let wheelUpdates = WheelSlotNameWarmupPolicy.resolvedNameUpdates(
            currentSlots: currentWheelStates,
            resolvedNames: resolvedNames
        )
        if !wheelUpdates.isEmpty {
            var nextWheelSlots = wheel.slots
            var didUpdateWheel = false
            for index in nextWheelSlots.indices {
                let slotID = nextWheelSlots[index].id
                if let updatedName = wheelUpdates[slotID],
                   let app = nextWheelSlots[index].app,
                   app.name != updatedName {
                    nextWheelSlots[index].app = AppRef(bundleID: app.bundleID, name: updatedName)
                    didUpdateWheel = true
                }
            }
            if didUpdateWheel {
                wheel.slots = nextWheelSlots
            }
        }
    }

    /// Resizes only the temporary visual preview wheel without altering full
    /// profile slot mappings used by per-app petals, import/export, or agents.
    func resizePreview(_ count: Int, cancelTasks: Bool = false) {
        if cancelTasks { invalidate() }
        previewCount = count
        let countToDisplay = count == 0 ? actualSlotCount : count
        wheel.phase = .idle
        wheel.slotCount = countToDisplay
        wheel.slots = (0..<countToDisplay).map { index in
            if index < sourceSlots.count { return sourceSlots[index] }
            return HaloSlot.emptySlot(id: index, fallback: IdentityConflictResolver.neutral)
        }
    }

    func invalidate() {
        cancelRunningStateRefresh()
        cancelInFlightOperations(clearMessage: true)
    }

    private func cancelInFlightOperations(clearMessage: Bool) {
        revision = UUID()
        var clearedMutation = false
        if generating {
            let wasTest = generatingIsTest
            job?.cancel()
            job = nil
            generating = false
            generatingIsTest = false
            clearedMutation = true
            if StudioActivity.shouldReport(isTest: wasTest) {
                syncActivityForCurrentDraft()
            }
        }
        if importing {
            importTask?.cancel()
            importTask = nil
            importing = false
            clearedMutation = true
        }
        if clearMessage { message = "" }
        if clearedMutation {
            Self.drainAssetPruneIfIdle(storage: storage, prefs: prefs)
        }
    }

    private func cancelInFlightExport() {
        let shouldCancel = StudioExportLifecyclePolicy.shouldCancelExportOnClose(
            isExporting: exporting,
            hasActiveExportTask: exportTask != nil
        )
        guard shouldCancel || !activeExportAssets.isEmpty || activeExportID != nil else { return }
        let clearedMutation = exporting || !activeExportAssets.isEmpty
        exportTask?.cancel()
        exportTask = nil
        activeExportID = nil
        exporting = false
        activeExportAssets.removeAll()
        if clearedMutation {
            Self.drainAssetPruneIfIdle(storage: storage, prefs: prefs)
        }
    }

    private func syncHandlesVisibility(for shape: StudioTheme.Shape) {
        if shape != .leaf && shape != .petal {
            showHandles = false
        }
    }

    private func invalidateActiveContourDrag() {
        contourDragInvalidationToken &+= 1
        if StudioContourHandleDragPolicy.isContourHandleGestureKey(draft.continuousKey) {
            endGesture()
        }
    }

    /// Settles any in-progress widget drag in place onto its last legal
    /// wheel-avoiding coordinates (without adding a second Undo step) and
    /// bumps `widgetDragInvalidationToken` so `StudioWidgets` immediately drops
    /// its active drag `origin` and rejects trailing frames from that gesture.
    /// Returns `true` when settling collapsed the active drag's own undo entry
    /// (because the settled theme matched the pre-drag snapshot).
    @discardableResult
    private func settleAndInvalidateActiveWidgetDrag(updateArtwork: Bool = true) -> Bool {
        let activeForCurrent = activeWidgetDrag.flatMap {
            ($0.profileID == profileID && loadedProfiles.contains(profileID)) ? $0 : nil
        }
        let resolution = StudioWidgetDragPolicy.preActionDragResolution(
            hasActiveWidgetDrag: activeWidgetDrag != nil,
            hasPendingSettledPlacement: activeForCurrent != nil,
            activeGestureKey: draft.continuousKey
        )
        guard resolution != .none else { return false }

        activeWidgetDrag = nil
        widgetDragInvalidationToken &+= 1

        switch resolution {
        case .none:
            return false
        case .invalidateOnly:
            return endGesture()
        case .settleInPlaceAndInvalidate:
            guard let active = activeForCurrent else {
                return endGesture()
            }
            var next = theme
            if active.kind == .clock { next.clock = active.settled } else { next.agents = active.settled }
            let changed = next != theme
            let didCollapseDragUndo = draft.replaceCurrentWithoutHistory(next)
            drafts[profileID] = draft
            if changed && updateArtwork {
                hydrateArtwork(for: profileID, theme: next)
                syncActivityForCurrentDraft(clearingFailed: true)
            }
            return didCollapseDragUndo
        }
    }

    var canEditDraft: Bool {
        StudioWindowLifecyclePolicy.canEditDraft(
            isLoading: loading,
            isSaving: saving,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: false,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        )
    }

    private var canEditDraftLive: Bool {
        StudioWindowLifecyclePolicy.canEditDraft(
            isLoading: loading,
            isSaving: saving,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        )
    }

    @discardableResult
    func set(_ next: StudioTheme, gesture: String? = nil) -> Bool {
        guard canEditDraftLive else { return false }
        if !StudioWidgetDragPolicy.isWidgetMoveGestureKey(gesture) {
            settleAndInvalidateActiveWidgetDrag()
        }
        if !StudioContourHandleDragPolicy.isContourHandleGestureKey(gesture) {
            invalidateActiveContourDrag()
        }
        guard next != theme else { return true }
        cancelInFlightOperations(clearMessage: true)
        draft.edit(next, coalescing: gesture)
        drafts[profileID] = draft
        syncHandlesVisibility(for: next.shape)
        hydrateArtwork(for: profileID, theme: next)
        syncActivityForCurrentDraft(clearingFailed: true)
        return true
    }

    func setShowHandles(_ visible: Bool) {
        if visible {
            let hasContour = theme.shape == .leaf || theme.shape == .petal
            guard StudioWindowLifecyclePolicy.canEnterContourHandles(
                canEditDraft: canEditDraftLive,
                hasContour: hasContour
            ) else { return }
            showHandles = true
        } else {
            showHandles = false
        }
    }

    @discardableResult
    func endGesture() -> Bool {
        let didDiscard = draft.endGesture()
        if !loading, loadedProfiles.contains(profileID) { drafts[profileID] = draft }
        return didDiscard
    }

    func endNonWidgetGesture() {
        guard StudioWidgetDragPolicy.shouldEndGestureOnInterruption(
            activeGestureKey: draft.continuousKey
        ) else { return }
        endGesture()
    }

    func moveWidget(
        _ kind: StudioWidgets.Kind,
        to value: StudioTheme.Widget,
        settled: StudioTheme.Widget,
        finished: Bool,
        for targetProfileID: UUID,
        sessionToken: UInt64
    ) {
        guard canEditDraftLive,
        StudioWidgetDragPolicy.shouldAcceptMove(
            targetProfileID: targetProfileID,
            currentProfileID: profileID,
            isProfileLoaded: loadedProfiles.contains(targetProfileID),
            isLoading: loading,
            isSaving: saving
        ),
        StudioWidgetDragPolicy.shouldAcceptDragSession(
            sessionToken: sessionToken,
            currentToken: widgetDragInvalidationToken
        ) else { return }
        if finished {
            activeWidgetDrag = nil
        } else {
            activeWidgetDrag = ActiveWidgetDrag(
                profileID: targetProfileID,
                kind: kind,
                settled: settled,
                sessionToken: sessionToken
            )
        }
        var next = theme
        if kind == .clock { next.clock = value } else { next.agents = value }
        set(next, gesture: StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: kind == .clock))
        if finished { endGesture() }
    }

    func settleInterruptedWidgetMove(
        _ kind: StudioWidgets.Kind,
        to value: StudioTheme.Widget,
        for targetProfileID: UUID,
        sessionToken: UInt64
    ) {
        guard StudioWidgetDragPolicy.shouldAcceptDragSession(
            sessionToken: sessionToken,
            currentToken: widgetDragInvalidationToken
        ) else { return }
        let action = StudioWidgetDragPolicy.interruptedSettleAction(
            targetProfileID: targetProfileID,
            currentProfileID: profileID,
            isProfileLoaded: loadedProfiles.contains(targetProfileID),
            isLoading: loading,
            isSaving: saving,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
        guard action != .ignore else { return }

        activeWidgetDrag = nil
        var next = theme
        if kind == .clock { next.clock = value } else { next.agents = value }
        let changed = next != theme

        switch action {
        case .ignore:
            return
        case .settleLive:
            if changed {
                cancelInFlightOperations(clearMessage: true)
                draft.replaceCurrentWithoutHistory(next)
                drafts[targetProfileID] = draft
                syncHandlesVisibility(for: next.shape)
                hydrateArtwork(for: targetProfileID, theme: next)
                syncActivityForCurrentDraft(clearingFailed: true)
            } else {
                endGesture()
            }
        case .settleSuspendedInPlace:
            draft.replaceCurrentWithoutHistory(next)
            drafts[targetProfileID] = draft
            if changed {
                let updated = StudioArtwork(
                    theme: next,
                    image: artwork.image,
                    texture: artwork.texture
                )
                setArtwork(
                    updated,
                    pictureID: loadedPictureID,
                    textureID: loadedTextureID
                )
                syncActivityForCurrentDraft()
            }
        case .settleClosedInPlace:
            draft.replaceCurrentWithoutHistory(next)
            drafts[targetProfileID] = draft
            if changed {
                setArtwork(StudioArtwork(theme: next), pictureID: nil, textureID: nil)
                syncActivityForCurrentDraft()
            }
        }
    }

    @discardableResult
    func edit(gesture: String? = nil, _ body: (inout StudioTheme) -> Void) -> Bool {
        guard canEditDraftLive else { return false }
        if !StudioWidgetDragPolicy.isWidgetMoveGestureKey(gesture) {
            settleAndInvalidateActiveWidgetDrag()
        }
        var value = theme
        body(&value)
        return set(value, gesture: gesture)
    }

    @discardableResult
    func editContourHandle(
        gesture: String,
        for targetProfileID: UUID,
        sessionToken: UInt64,
        _ mutate: (inout StudioTheme) -> Void
    ) -> Bool {
        guard StudioContourHandleDragPolicy.shouldAcceptHandleEdit(
            targetProfileID: targetProfileID,
            currentProfileID: profileID,
            isProfileLoaded: loadedProfiles.contains(targetProfileID),
            canEditDraft: canEditDraftLive,
            sessionToken: sessionToken,
            currentToken: contourDragInvalidationToken
        ) else { return false }
        return edit(gesture: gesture, mutate)
    }

    func binding<Value>(_ key: WritableKeyPath<StudioTheme, Value>, gesture: String? = nil) -> Binding<Value> {
        Binding(get: { self.theme[keyPath: key] }, set: { value in
            guard self.canEditDraftLive else { return }
            if !StudioWidgetDragPolicy.isWidgetMoveGestureKey(gesture) {
                self.settleAndInvalidateActiveWidgetDrag()
            }
            var next = self.theme
            next[keyPath: key] = value
            self.set(next, gesture: gesture)
        })
    }

    func history(redo: Bool) {
        guard canEditDraftLive, (redo ? draft.canRedo : draft.canUndo) else { return }
        invalidateActiveContourDrag()
        let didCollapseDragUndo = settleAndInvalidateActiveWidgetDrag(updateArtwork: false)
        cancelInFlightOperations(clearMessage: true)
        if StudioWidgetDragPolicy.shouldExecuteHistoryStep(
            redo: redo,
            didSettleCollapseDragUndo: didCollapseDragUndo
        ) {
            if redo { draft.redo() } else { draft.undo() }
        }
        drafts[profileID] = draft
        syncHandlesVisibility(for: theme.shape)
        hydrateArtwork(for: profileID, theme: theme)
        syncActivityForCurrentDraft(clearingFailed: true)
    }

    func toggleLock(_ layer: StudioTheme.Layer) {
        guard canEditDraftLive, loadedProfiles.contains(profileID) else { return }
        cancelInFlightOperations(clearMessage: true)
        if !draft.locks.insert(layer).inserted { draft.locks.remove(layer) }
        drafts[profileID] = draft
    }

    private func fallbackForCorruptProfile(_ id: UUID) {
        let fresh = Draft(theme: .init())
        draft = fresh
        drafts[id] = fresh
        loadedProfiles.insert(id)
        syncHandlesVisibility(for: fresh.theme.shape)
        setArtwork(StudioArtwork(), pictureID: nil, textureID: nil)
        loading = false
        syncActivityForCurrentDraft(clearingFailed: true)
        message = NSLocalizedString("Could not load this theme. Using the built-in style.", comment: "")
        if needsSlotRefreshOnResume,
           StudioWindowLifecyclePolicy.shouldProcessLiveRefresh(
               isWindowOpen: isWindowOpen,
               isMiniaturized: isMiniaturized,
               isSystemSuspended: isSystemSuspended
           ),
           let latestProfile = prefs.profiles.first(where: { $0.id == id }) {
            needsSlotRefreshOnResume = false
            refreshSlots(latestProfile)
        }
    }

    /// Updates preview artwork immediately when image IDs are unchanged without
    /// locking the editor or wiping draft state; resolves changed asset IDs from
    /// `StudioStorage`'s single bounded cache in the background without restarting
    /// an identical in-flight decode during high-frequency slider drags.
    private func hydrateArtwork(for targetProfile: UUID, theme targetTheme: StudioTheme) {
        let reusePicture = StudioArtworkHydrationPolicy.shouldReuseCachedPicture(
            for: targetTheme,
            cachedPictureID: loadedPictureID,
            hasCachedPicture: artwork.image != nil
        ) ? artwork.image : nil
        let reuseTexture = StudioArtworkHydrationPolicy.shouldReuseCachedTexture(
            for: targetTheme,
            cachedTextureID: loadedTextureID,
            hasCachedTexture: artwork.texture != nil
        ) ? artwork.texture : nil
        let immediate = StudioArtwork(theme: targetTheme, image: reusePicture, texture: reuseTexture)
        setArtwork(
            immediate,
            pictureID: reusePicture != nil ? targetTheme.picture : nil,
            textureID: reuseTexture != nil ? targetTheme.texture : nil
        )

        let plan = StudioArtworkHydrationPolicy.plan(
            for: targetTheme,
            cachedPictureID: loadedPictureID,
            hasCachedPicture: artwork.image != nil,
            cachedTextureID: loadedTextureID,
            hasCachedTexture: artwork.texture != nil,
            failedAssetIDs: failedAssetIDs
        )
        guard isWindowOpen, plan.needsLoad else {
            cancelAssetTask()
            return
        }

        let request = InFlightAssetRequest(
            profileID: targetProfile,
            picture: plan.pictureToLoad,
            texture: plan.textureToLoad
        )
        if assetTask != nil, inFlightAssetRequest == request {
            return
        }

        cancelAssetTask()
        inFlightAssetRequest = request
        let generation = assetTaskGeneration
        assetTask = Task { [weak self, storage] in
            defer {
                if let self, self.assetTaskGeneration == generation {
                    self.assetTask = nil
                    self.inFlightAssetRequest = nil
                }
            }
            var pic: CGImage?
            var tex: CGImage?
            var missingPicture = false
            var missingTexture = false
            if let id = request.picture {
                if let img = try? await storage.image(id) { pic = img } else { missingPicture = true }
            }
            if let id = request.texture {
                if let img = try? await storage.image(id) { tex = img } else { missingTexture = true }
            }
            guard let self, !Task.isCancelled,
                  self.assetTaskGeneration == generation,
                  self.profileID == targetProfile
            else { return }
            if let id = request.picture {
                if missingPicture {
                    self.failedAssetIDs.insert(id)
                } else {
                    self.failedAssetIDs.remove(id)
                }
            }
            if let id = request.texture {
                if missingTexture {
                    self.failedAssetIDs.insert(id)
                } else {
                    self.failedAssetIDs.remove(id)
                }
            }
            guard request.picture == nil || (self.theme.backdrop == .image && self.theme.picture == request.picture),
                  request.texture == nil || self.theme.texture == request.texture
            else { return }
            let resolvedPicture: CGImage?
            if request.picture != nil {
                resolvedPicture = pic
            } else {
                resolvedPicture = StudioArtworkHydrationPolicy.shouldReuseCachedPicture(
                    for: self.theme,
                    cachedPictureID: self.loadedPictureID,
                    hasCachedPicture: self.artwork.image != nil
                ) ? self.artwork.image : nil
            }
            let resolvedTexture: CGImage?
            if request.texture != nil {
                resolvedTexture = tex
            } else {
                resolvedTexture = StudioArtworkHydrationPolicy.shouldReuseCachedTexture(
                    for: self.theme,
                    cachedTextureID: self.loadedTextureID,
                    hasCachedTexture: self.artwork.texture != nil
                ) ? self.artwork.texture : nil
            }
            let hydrated = StudioArtwork(theme: self.theme, image: resolvedPicture, texture: resolvedTexture)
            self.setArtwork(
                hydrated,
                pictureID: resolvedPicture != nil ? self.theme.picture : nil,
                textureID: resolvedTexture != nil ? self.theme.texture : nil
            )
            if missingTexture || (self.theme.backdrop == .image && missingPicture) {
                self.message = NSLocalizedString("Some saved image assets could not be loaded.", comment: "")
            }
        }
    }

    private func syncActivityForCurrentDraft(clearingFailed: Bool = false) {
        guard !generating else { return }
        if draft.modified, let pending = pendingReview[profileID], draft.theme == pending.theme {
            activity.report(.needsInput, tool: pending.tool, for: profileID)
        } else if !draft.modified, let done = appliedByTool[profileID], draft.theme == done.theme {
            activity.report(.done, tool: done.tool, for: profileID)
        } else {
            let current = activity.entry(for: profileID)?.status
            if current == .needsInput || current == .done || current == .running
                || (clearingFailed && current == .failed) {
                activity.report(nil, tool: "", for: profileID)
            }
        }
    }

    private func isCurrentMutation(profile targetProfile: UUID, revision expectedRevision: UUID) -> Bool {
        profileID == targetProfile
            && revision == expectedRevision
            && prefs.profiles.contains(where: { $0.id == targetProfile })
    }

    var canApplyTheme: Bool {
        StudioWindowLifecyclePolicy.canApplyTheme(
            isLoading: loading,
            isSaving: saving,
            isGenerating: generating,
            isImporting: importing,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: false,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        )
    }

    func apply() {
        guard StudioWindowLifecyclePolicy.canApplyTheme(
            isLoading: loading,
            isSaving: saving,
            isGenerating: generating,
            isImporting: importing,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        ) else { return }
        let targetProfile = profileID
        guard prefs.profiles.contains(where: { $0.id == targetProfile }) else { return }
        invalidateActiveContourDrag()
        settleAndInvalidateActiveWidgetDrag()
        cancelInFlightOperations(clearMessage: true)
        saving = true
        let targetTheme = theme
        Task { [weak self, storage, prefs] in
            var shouldRequestPrune = false
            defer {
                if let self {
                    self.saving = false
                    if !prefs.profiles.contains(where: { $0.id == self.profileID }) {
                        switch StudioWindowLifecyclePolicy.postApplyDeletedProfileAction(
                            isWindowOpen: self.isWindowOpen,
                            isMiniaturized: self.isMiniaturized,
                            isSystemSuspended: self.isSystemSuspended
                        ) {
                        case .selectFallback:
                            self.selectProfile(prefs.activeProfileID)
                        case .deferRefresh:
                            self.noteDeferredSlotRefresh()
                        case .resetClosed:
                            self.resetForDeletedProfileWhileClosed()
                        }
                    }
                }
                if shouldRequestPrune {
                    Self.requestAssetPrune(storage: storage, prefs: prefs)
                } else {
                    Self.drainAssetPruneIfIdle(storage: storage, prefs: prefs)
                }
            }
            do {
                await Self.waitForActiveAssetPrune()
                guard !Task.isCancelled,
                      self?.prefs.profiles.contains(where: { $0.id == targetProfile }) == true
                else { return }
                let loaded = await storage.loadArtwork(for: targetTheme)
                var themeToSave = targetTheme
                // Clear a dangling unused picture reference when a non-image
                // backdrop is active so switching away from a missing PNG saves
                // cleanly without decoding valid photos or evicting the LRU cache.
                if themeToSave.backdrop != .image,
                   let picID = themeToSave.picture,
                   !(await storage.assetExists(picID)) {
                    themeToSave.picture = nil
                }
                let freshArtwork = StudioArtwork(
                    theme: themeToSave,
                    image: themeToSave.backdrop == .image ? loaded.artwork.image : nil,
                    texture: loaded.artwork.texture
                )
                let stillMissingAssets = (themeToSave.backdrop == .image && loaded.missingPicture)
                    || loaded.missingTexture
                guard !Task.isCancelled,
                      self?.prefs.profiles.contains(where: { $0.id == targetProfile }) == true
                else { return }
                try await storage.save(themeToSave, for: targetProfile)
                shouldRequestPrune = true
                guard let self else { return }
                let liveProfileIDs = Set(self.prefs.profiles.map(\.id))
                guard liveProfileIDs.contains(targetProfile) else { return }
                guard self.profileID == targetProfile else { return }
                self.cancelAssetTask()
                self.failedAssetIDs.removeAll()
                self.syncFailedAssetIDs(for: loaded)
                if StudioWindowLifecyclePolicy.shouldRetainDecodedArtworkAfterApply(
                    isWindowOpen: self.isWindowOpen
                ) {
                    self.setArtwork(
                        freshArtwork,
                        pictureID: themeToSave.backdrop == .image ? themeToSave.picture : nil,
                        textureID: themeToSave.texture
                    )
                } else {
                    self.setArtwork(
                        StudioArtwork(theme: themeToSave),
                        pictureID: nil,
                        textureID: nil
                    )
                }
                let reviewTool = self.pendingReview[targetProfile].flatMap {
                    $0.theme == targetTheme ? $0.tool : nil
                }
                if themeToSave != self.draft.theme {
                    self.draft.replaceThemeAndMarkApplied(themeToSave)
                } else {
                    self.draft.markApplied()
                }
                self.drafts[targetProfile] = self.draft
                self.pendingReview.removeValue(forKey: targetProfile)
                if let reviewTool {
                    self.appliedByTool[targetProfile] = (tool: reviewTool, theme: themeToSave)
                    self.activity.report(.done, tool: reviewTool, for: targetProfile)
                } else {
                    self.appliedByTool.removeValue(forKey: targetProfile)
                    self.activity.report(nil, tool: "", for: targetProfile)
                }
                self.applied(targetProfile, freshArtwork)
                if StudioWindowLifecyclePolicy.shouldPublishApplyMessage(isWindowOpen: self.isWindowOpen) {
                    self.message = stillMissingAssets
                        ? NSLocalizedString("Some saved image assets could not be loaded.", comment: "")
                        : NSLocalizedString("Theme applied to this profile.", comment: "")
                }
            } catch {
                guard let self, self.prefs.profiles.contains(where: { $0.id == targetProfile }) else { return }
                if StudioWindowLifecyclePolicy.shouldPublishApplyMessage(isWindowOpen: self.isWindowOpen) {
                    self.message = NSLocalizedString("Could not save this theme. Your draft is still here.", comment: "")
                }
            }
        }
    }

    func inMemoryReferencedAssetIDs() -> Set<UUID> {
        let liveIDs = Set(prefs.profiles.map(\.id))
        var ids: Set<UUID> = []
        if !loading, loadedProfiles.contains(profileID), liveIDs.contains(profileID) {
            ids.formUnion(draft.referencedAssetIDs)
            ids.formUnion(artwork.theme.referencedAssetIDs)
        }
        for (id, sessionDraft) in drafts where liveIDs.contains(id) {
            ids.formUnion(sessionDraft.referencedAssetIDs)
        }
        for assetIDs in activeExportAssets.values {
            ids.formUnion(assetIDs)
        }
        return ids
    }

    static var haloThemeType: UTType {
        UTType(filenameExtension: "halotheme", conformingTo: .json) ?? .json
    }

    static var allowedThemeImportTypes: [UTType] {
        var types: [UTType] = [haloThemeType]
        if haloThemeType != .json {
            types.append(.json)
        }
        return types
    }

    var canImport: Bool {
        !loading
            && !saving
            && !generating
            && !importing
            && StudioWindowLifecyclePolicy.canPresentModalPanel(
                isPresentingModalPanel: isPresentingModalPanel,
                hasActiveModalWindow: false,
                isWindowOpen: isWindowOpen,
                isMiniaturized: isMiniaturized,
                isSystemSuspended: isSystemSuspended,
                isToolSheetPresented: toolSheet
            )
    }

    func importFile(_ kind: ImportKind) {
        guard canImport,
              StudioWindowLifecyclePolicy.canPresentModalPanel(
                  isPresentingModalPanel: isPresentingModalPanel,
                  hasActiveModalWindow: NSApp?.modalWindow != nil,
                  isWindowOpen: isWindowOpen,
                  isMiniaturized: isMiniaturized,
                  isSystemSuspended: isSystemSuspended,
                  isToolSheetPresented: toolSheet
              ) else { return }
        invalidateActiveContourDrag()
        settleAndInvalidateActiveWidgetDrag()
        let targetProfile = profileID
        let feedbackEpoch = exportFeedbackEpoch
        let panel = NSOpenPanel()
        panel.allowedContentTypes = kind == .theme ? Self.allowedThemeImportTypes : [.png, .jpeg, .webP]
        let response: NSApplication.ModalResponse = {
            isPresentingModalPanel = true
            defer { isPresentingModalPanel = false }
            return panel.runModal()
        }()
        guard response == .OK,
              let url = panel.url,
              StudioWindowLifecyclePolicy.shouldContinueAfterProfileFilePanel(
                  isWindowOpen: isWindowOpen,
                  isSameProfile: profileID == targetProfile,
                  profileExists: prefs.profiles.contains(where: { $0.id == targetProfile }),
                  isSameEpoch: exportFeedbackEpoch == feedbackEpoch
              )
        else { return }
        importFromURL(url, kind: kind)
    }

    func importFromURL(_ url: URL, kind: ImportKind) {
        guard canImport else { return }
        let targetProfile = profileID
        guard prefs.profiles.contains(where: { $0.id == targetProfile }) else { return }
        invalidateActiveContourDrag()
        settleAndInvalidateActiveWidgetDrag()
        cancelInFlightOperations(clearMessage: true)
        let token = UUID()
        revision = token
        importing = true
        let baseTheme = theme
        let ids = profileApps.map { $0?.bundleID }
        importTask = Task { [weak self, storage, prefs] in
            var wroteAssets = false
            var committedToDraft = false
            defer {
                var isCurrentRevision = true
                if let self {
                    isCurrentRevision = self.revision == token
                    if isCurrentRevision {
                        self.importing = false
                        self.importTask = nil
                    }
                }
                if wroteAssets && !committedToDraft {
                    Self.requestAssetPrune(storage: storage, prefs: prefs)
                } else if isCurrentRevision {
                    Self.drainAssetPruneIfIdle(storage: storage, prefs: prefs)
                }
            }
            do {
                let data = try await storage.readImport(url, isTheme: kind == .theme)
                try Task.checkCancellation()
                await Self.waitForActiveAssetPrune()
                guard !Task.isCancelled,
                      self?.isCurrentMutation(profile: targetProfile, revision: token) == true
                else { return }
                var next = baseTheme
                switch kind {
                case .theme:
                    next = try await storage.importTheme(data, apps: ids)
                    wroteAssets = !next.referencedAssetIDs.isEmpty
                case .picture:
                    let id = try await storage.importImage(data)
                    wroteAssets = true
                    next.picture = id
                    next.backdrop = .image
                case .texture:
                    next.texture = try await storage.importImage(data)
                    wroteAssets = true
                }
                guard !Task.isCancelled,
                      self?.isCurrentMutation(profile: targetProfile, revision: token) == true
                else { return }
                let imported = await storage.loadArtwork(for: next)
                guard let self, !Task.isCancelled,
                      self.isCurrentMutation(profile: targetProfile, revision: token)
                else { return }
                self.draft.edit(next)
                self.drafts[targetProfile] = self.draft
                committedToDraft = true
                self.syncHandlesVisibility(for: next.shape)
                self.cancelAssetTask()
                if kind == .theme {
                    self.failedAssetIDs.removeAll()
                }
                self.syncFailedAssetIDs(for: imported)
                self.setArtwork(
                    imported.artwork,
                    pictureID: next.backdrop == .image ? next.picture : nil,
                    textureID: next.texture
                )
                self.syncActivityForCurrentDraft(clearingFailed: true)
                self.message = NSLocalizedString("Imported into preview. Apply when ready.", comment: "")
            } catch {
                guard let self, !Task.isCancelled,
                      self.isCurrentMutation(profile: targetProfile, revision: token)
                else { return }
                self.message = NSLocalizedString("Could not import. Check the file type and size.", comment: "")
            }
        }
    }

    func exportTheme(includeImages: Bool) {
        guard StudioWindowLifecyclePolicy.canExportTheme(
            isLoading: loading,
            isSaving: saving,
            isGenerating: generating,
            isImporting: importing,
            isExporting: exporting,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        ) else { return }
        let targetProfile = profileID
        guard let profile = prefs.profiles.first(where: { $0.id == targetProfile }) else { return }
        invalidateActiveContourDrag()
        settleAndInvalidateActiveWidgetDrag()
        let feedbackEpoch = exportFeedbackEpoch
        let exportSource = theme
        let ids = profileApps.map { $0?.bundleID }
        var exportAssetIDs: Set<UUID> = []
        if includeImages {
            if exportSource.backdrop == .image, let picture = exportSource.picture {
                exportAssetIDs.insert(picture)
            }
            if let texture = exportSource.texture {
                exportAssetIDs.insert(texture)
            }
        }
        let exportID = UUID()
        activeExportAssets[exportID] = exportAssetIDs
        var handedOffToTask = false
        defer {
            if !handedOffToTask {
                activeExportAssets.removeValue(forKey: exportID)
                Self.drainAssetPruneIfIdle(storage: storage, prefs: prefs)
            }
        }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = ProfileTransfer.sanitizedExportBasename(profile.name, fallback: "Halo") + ".halotheme"
        panel.allowedContentTypes = [Self.haloThemeType]
        panel.allowsOtherFileTypes = true
        let response: NSApplication.ModalResponse = {
            isPresentingModalPanel = true
            defer { isPresentingModalPanel = false }
            return panel.runModal()
        }()
        guard response == .OK,
              let url = panel.url,
              StudioWindowLifecyclePolicy.shouldContinueAfterProfileFilePanel(
                  isWindowOpen: isWindowOpen,
                  isSameProfile: profileID == targetProfile,
                  profileExists: prefs.profiles.contains(where: { $0.id == targetProfile }),
                  isSameEpoch: exportFeedbackEpoch == feedbackEpoch
              )
        else { return }

        handedOffToTask = true
        exporting = true
        activeExportID = exportID
        exportTask = Task { [weak self, storage, prefs] in
            defer {
                if let self {
                    if self.activeExportID == exportID {
                        self.activeExportID = nil
                        self.exportTask = nil
                        self.exporting = false
                    }
                    self.activeExportAssets.removeValue(forKey: exportID)
                }
                Self.drainAssetPruneIfIdle(storage: storage, prefs: prefs)
            }
            do {
                await Self.waitForActiveAssetPrune()
                try Task.checkCancellation()
                try await storage.exportTheme(exportSource, apps: ids, includeImages: includeImages, to: url)
                guard !Task.isCancelled,
                      let self,
                      StudioExportFeedbackPolicy.shouldPublishCompletionMessage(
                          isWindowOpen: self.isWindowOpen,
                          isSameProfile: self.profileID == targetProfile,
                          isSameFeedbackEpoch: self.exportFeedbackEpoch == feedbackEpoch
                      )
                else { return }
                self.message = NSLocalizedString("Theme exported.", comment: "")
            } catch is CancellationError {
                return
            } catch {
                guard let self,
                      StudioExportLifecyclePolicy.shouldPublishExportFailure(
                          isCancellationError: error is CancellationError,
                          isWindowOpen: self.isWindowOpen,
                          isSameProfile: self.profileID == targetProfile,
                          isSameFeedbackEpoch: self.exportFeedbackEpoch == feedbackEpoch
                      )
                else { return }
                self.message = NSLocalizedString("Could not export theme.", comment: "")
            }
        }
    }

    func cancel() {
        guard StudioWindowLifecyclePolicy.canCancelGeneration(isGenerating: generating) else { return }
        cancelInFlightOperations(clearMessage: false)
        message = NSLocalizedString("Generation cancelled.", comment: "")
    }

    var canOpenToolSheet: Bool {
        StudioWindowLifecyclePolicy.canOpenToolSheet(
            isLoading: loading,
            isSaving: saving,
            isGenerating: generating,
            isImporting: importing,
            isExporting: exporting,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: false,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        )
    }

    var canEditComposer: Bool {
        StudioWindowLifecyclePolicy.canEditComposerControls(
            isLoading: loading,
            isSaving: saving,
            isGenerating: generating,
            isImporting: importing,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: false,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        )
    }

    func openToolSheet() {
        guard StudioWindowLifecyclePolicy.canOpenToolSheet(
            isLoading: loading,
            isSaving: saving,
            isGenerating: generating,
            isImporting: importing,
            isExporting: exporting,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        ) else { return }
        invalidateActiveContourDrag()
        settleAndInvalidateActiveWidgetDrag()
        endNonWidgetGesture()
        StudioWindowLifecyclePolicy.dismissSharedColorPanelIfVisible()
        toolSheet = true
    }

    func canStartGeneration(isTest: Bool) -> Bool {
        StudioWindowLifecyclePolicy.canStartGeneration(
            isTest: isTest,
            isLoading: loading,
            isSaving: saving,
            isGenerating: generating,
            isImporting: importing,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: false,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        )
    }

    func generate(test: Bool = false) {
        guard StudioWindowLifecyclePolicy.canStartGeneration(
            isTest: test,
            isLoading: loading,
            isSaving: saving,
            isGenerating: generating,
            isImporting: importing,
            isPresentingModalPanel: isPresentingModalPanel,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isWindowOpen: isWindowOpen,
            isMiniaturized: isMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isToolSheetPresented: toolSheet
        ) else { return }
        let target: Target = test ? .theme : self.target
        let layer: StudioTheme.Layer = target == .picture ? .background : .wheel
        guard target == .theme || !draft.locks.contains(layer) else {
            message = NSLocalizedString("Unlock this layer to generate an image.", comment: "")
            return
        }
        let input = test ? "Set wheel shape to leaf." : prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        let config = tools.configuration
        let tool = target == .theme ? config.provider.title : "sd-cli"
        let targetProfile = profileID
        guard prefs.profiles.contains(where: { $0.id == targetProfile }) else { return }
        invalidateActiveContourDrag()
        settleAndInvalidateActiveWidgetDrag()
        let requestID = UUID()
        let shouldReportActivity = StudioActivity.shouldReport(isTest: test)
        revision = requestID
        generating = true
        generatingIsTest = test
        if shouldReportActivity {
            activity.report(.running, tool: tool, for: targetProfile)
        }
        message = NSLocalizedString("Generating…", comment: "")
        job = Task { [weak self, draft, profileApps, storage, prefs] in
            var wroteAssets = false
            var committedToDraft = false
            defer {
                var isCurrentRevision = true
                if let self {
                    isCurrentRevision = self.revision == requestID
                    if isCurrentRevision, self.generating {
                        self.generating = false
                        self.generatingIsTest = false
                        self.job = nil
                        if shouldReportActivity {
                            self.syncActivityForCurrentDraft()
                        }
                    }
                }
                if wroteAssets && !committedToDraft {
                    Self.requestAssetPrune(storage: storage, prefs: prefs)
                } else if isCurrentRevision {
                    Self.drainAssetPruneIfIdle(storage: storage, prefs: prefs)
                }
            }
            do {
                var value = draft.theme
                var report = NSLocalizedString("Image ready for review.", comment: "")
                if target == .theme {
                    let request = try StudioRequest(text: input, theme: value, locked: draft.locks, apps: profileApps)
                    let response = try await StudioCLI.generate(config.provider, path: config.path,
                        model: config.model, prompt: request.prompt, schema: StudioRequest.schema())
                    let result = try request.applying(response)
                    value = result.theme
                    report = Self.changeSummary(result)
                } else {
                    guard let modelURL = StudioCLI.resolvedLocalModelFileURL(config.modelFile) else {
                        throw StudioCLIError.invalidModelFile
                    }
                    let data = try await StudioCLI.renderImage(path: config.imageTool,
                        modelFile: modelURL, prompt: input)
                    try Task.checkCancellation()
                    await Self.waitForActiveAssetPrune()
                    guard !Task.isCancelled,
                          self?.isCurrentMutation(profile: targetProfile, revision: requestID) == true
                    else { return }
                    let id = try await storage.importImage(data)
                    wroteAssets = true
                    if target == .picture {
                        value.picture = id
                        value.backdrop = .image
                    } else { value.texture = id }
                }
                if !test {
                    await Self.waitForActiveAssetPrune()
                    guard !Task.isCancelled,
                          self?.isCurrentMutation(profile: targetProfile, revision: requestID) == true
                    else { return }
                }
                let generated = !test ? await storage.loadArtwork(for: value) : nil
                guard let self, !Task.isCancelled,
                      self.isCurrentMutation(profile: targetProfile, revision: requestID)
                else { return }
                self.generating = false
                self.generatingIsTest = false
                self.job = nil
                if test {
                    self.message = NSLocalizedString("Test succeeded. Your draft is unchanged.", comment: "")
                    return
                }
                if value != self.theme {
                    self.draft.edit(value)
                    self.drafts[targetProfile] = self.draft
                    committedToDraft = true
                    self.syncHandlesVisibility(for: value.shape)
                    if let generated {
                        self.cancelAssetTask()
                        self.syncFailedAssetIDs(for: generated)
                        self.setArtwork(
                            generated.artwork,
                            pictureID: value.backdrop == .image ? value.picture : nil,
                            textureID: value.texture
                        )
                    } else {
                        self.hydrateArtwork(for: targetProfile, theme: value)
                    }
                    self.pendingReview[targetProfile] = (tool: tool, theme: value)
                    self.activity.report(.needsInput, tool: tool, for: targetProfile)
                } else {
                    self.syncActivityForCurrentDraft()
                }
                self.message = report
            } catch {
                guard let self, !Task.isCancelled,
                      self.isCurrentMutation(profile: targetProfile, revision: requestID)
                else { return }
                self.generating = false
                self.generatingIsTest = false
                self.job = nil
                if shouldReportActivity {
                    self.activity.report(.failed, tool: tool, for: targetProfile)
                }
                let key: String
                if let cliError = error as? StudioCLIError {
                    key = cliError.localizationKey
                } else if case StudioError.invalidImage = error {
                    key = StudioCLIError.invalidImageOutput.localizationKey
                } else if target != .theme {
                    key = "Could not import. Check the file type and size."
                } else {
                    key = "Invalid theme response. Try a simpler request."
                }
                self.message = NSLocalizedString(key, comment: "")
            }
        }
    }

    private static func changeSummary(_ result: StudioRequest.Result) -> String {
        func layers(_ set: Set<StudioTheme.Layer>) -> String {
            StudioTheme.Layer.allCases.filter { set.contains($0) }.map(\.title).joined(separator: ", ")
        }
        var parts: [String] = []
        if !result.changed.isEmpty {
            parts.append(String(format: NSLocalizedString("Updated %@", comment: ""), layers(result.changed)))
        }
        if !result.skipped.isEmpty {
            parts.append(String(format: NSLocalizedString("Locked %@", comment: ""), layers(result.skipped)))
        }
        return parts.isEmpty ? NSLocalizedString("No changes suggested.", comment: "") : parts.joined(separator: " · ")
    }
}
