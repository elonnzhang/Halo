import Foundation

/// Only drawing parameters live here. Bindings, app identity colours and the
/// Agent's process configuration are deliberately outside the theme format.
public struct StudioTheme: Codable, Equatable, Sendable {
    public enum Shape: String, Codable, CaseIterable, Sendable {
        case classic, leaf, petal, glass, bubble
    }
    public enum Backdrop: String, Codable, CaseIterable, Sendable {
        case transparent, dim, blur, gradient, pond, dawn, night, image
    }
    public enum Mount: String, Codable, CaseIterable, Sendable {
        case none, drop, tile
    }
    public enum Layer: String, CaseIterable, Sendable {
        case wheel, background, widgets
    }

    public struct Petal: Codable, Equatable, Sendable {
        public var color: String?
        public var length = 1.0
        public var iconScale = 1.0
        public var mount = Mount.none

        public init() {}

        public var isDefault: Bool { self == Self() }

        var valid: Bool {
            (color.map(StudioTheme.validColor) ?? true) && (0.84...1.02).contains(length)
                && (0.74...1.10).contains(iconScale)
        }
    }

    public struct Widget: Codable, Equatable, Sendable {
        public var visible = false
        public var x: Double
        public var y: Double
        public var scale = 1.0

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }

        var valid: Bool {
            (0...1).contains(x) && (0...1).contains(y) && (0.6...1.6).contains(scale)
        }
    }

    public var shape = Shape.classic
    public var color = "#50964D"
    public var scale = 1.0
    public var opacity = 0.95
    public var curve = 0.54
    public var shoulder = 0.75
    public var texture: UUID?
    public var petals: [String: Petal] = [:]
    public var backdrop = Backdrop.transparent
    public var backgroundColor = "#254766"
    public var dim = 0.25
    public var picture: UUID?
    public var cropX = 0.5
    public var cropY = 0.5
    public var clock = Widget(x: 0.04, y: 0.06)
    public var agents = Widget(x: 0.96, y: 0.06)
    public var waitingOnly = false
    public var ripple = true

    public init() {}

    public static let maxPetalKeyUTF8Bytes = 255

    /// Normalizes a petal dictionary key (bundle identifier) by trimming
    /// surrounding whitespace/newlines and enforcing non-empty, `<= 255` UTF-8
    /// byte bounds. Returns `nil` when invalid.
    public static func normalizedPetalKey(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxPetalKeyUTF8Bytes else {
            return nil
        }
        return trimmed
    }

    private func resolvedPetalKey(for normalizedKey: String) -> String? {
        if petals[normalizedKey] != nil {
            return normalizedKey
        }
        return ProfileTransfer.canonicalFirstKeys(in: petals).first {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(normalizedKey) == .orderedSame
        }
    }

    /// Writes a non-default petal customization for `bundleID`, or removes the
    /// key when `petal` is `nil` or equals the all-default `Petal()`.
    /// Normalizes `bundleID` via `normalizedPetalKey(_:)` and ignores invalid
    /// (blank or oversized) keys without polluting `petals`.
    public mutating func setPetal(_ petal: Petal?, for bundleID: String) {
        guard let key = Self.normalizedPetalKey(bundleID) else {
            petals.removeValue(forKey: bundleID)
            return
        }
        var matchingKeys = petals.keys.filter {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(key) == .orderedSame
        }
        if key != bundleID, petals[bundleID] != nil, !matchingKeys.contains(bundleID) {
            matchingKeys.append(bundleID)
        }
        if let petal, !petal.isDefault {
            let targetKey: String
            if petals[key] != nil {
                targetKey = key
            } else if let existingCanonical = matchingKeys
                .filter({ Self.normalizedPetalKey($0) == $0 })
                .sorted()
                .first
            {
                targetKey = existingCanonical
            } else {
                targetKey = key
            }
            for existingKey in matchingKeys where existingKey != targetKey {
                petals.removeValue(forKey: existingKey)
            }
            petals[targetKey] = petal
        } else {
            for existingKey in matchingKeys {
                petals.removeValue(forKey: existingKey)
            }
        }
    }

    /// Returns the stored per-app petal customization for `bundleID` using
    /// normalized key lookup (exact match first, then deterministic
    /// case-insensitive fallback), or `nil` when `bundleID` is invalid or
    /// uncustomized.
    public func petal(for bundleID: String) -> Petal? {
        guard let key = Self.normalizedPetalKey(bundleID),
              let resolved = resolvedPetalKey(for: key)
        else { return nil }
        return petals[resolved]
    }

    /// True when `bundleID` has a non-default per-app petal customization.
    public func hasCustomPetal(for bundleID: String) -> Bool {
        guard let petal = petal(for: bundleID) else {
            return false
        }
        return !petal.isDefault
    }

    public var needsBackdrop: Bool {
        backdrop != .transparent || clock.visible || agents.visible
    }

    /// Whether the active backdrop uses `color` as the gradient end stop, so
    /// the Background inspector exposes both gradient stops even when the
    /// `.classic` wheel hides `"Wheel color"`.
    public var usesGradientEndColor: Bool {
        backdrop == .gradient
    }

    public var assets: Set<UUID> { referencedAssetIDs }

    /// Asset UUIDs directly referenced by this theme (`picture` and `texture`).
    public var referencedAssetIDs: Set<UUID> {
        Set([picture, texture].compactMap { $0 })
    }

    /// Computes on-disk asset UUIDs that are no longer referenced by any saved
    /// theme or active in-memory session state.
    public static func orphanAssetIDs(onDisk: Set<UUID>, referenced: Set<UUID>) -> Set<UUID> {
        onDisk.subtracting(referenced)
    }

    public func validated() throws -> Self {
        guard Self.validColor(color), Self.validColor(backgroundColor),
              (0.75...1.25).contains(scale), (0.15...1).contains(opacity),
              (0...1).contains(curve), (0...1).contains(shoulder),
              (0...0.85).contains(dim), (0...1).contains(cropX), (0...1).contains(cropY),
              clock.valid, agents.valid, backdrop != .image || picture != nil,
              petals.count <= 512,
              petals.allSatisfy({
                  Self.normalizedPetalKey($0.key) == $0.key
                      && $0.value.valid
              })
        else { throw StudioError.invalidTheme }
        return self
    }

    static func validColor(_ value: String) -> Bool {
        value.utf8.count == 7 && value.first == "#" && value.dropFirst().allSatisfy { $0.isASCII && $0.isHexDigit }
    }
}

public enum StudioError: Error, Equatable {
    case invalidTheme, invalidImage, invalidResponse, unknownSlot, missingAsset
}

/// Pure hydration decision produced by `StudioArtworkHydrationPolicy` describing
/// which image assets must be decoded for a `StudioTheme`.
public struct StudioArtworkHydrationPlan: Equatable, Sendable {
    public let pictureToLoad: UUID?
    public let textureToLoad: UUID?
    public var needsLoad: Bool { pictureToLoad != nil || textureToLoad != nil }

    public init(pictureToLoad: UUID?, textureToLoad: UUID?) {
        self.pictureToLoad = pictureToLoad
        self.textureToLoad = textureToLoad
    }
}

/// Pure policy gating Studio artwork reuse and decoding on backdrop visibility
/// and known-failed asset IDs so unused photo bitmaps are not decoded/retained
/// and missing assets do not trigger repeated disk retries during slider drags.
public enum StudioArtworkHydrationPolicy {
    public static func shouldReuseCachedPicture(
        for theme: StudioTheme,
        cachedPictureID: UUID?,
        hasCachedPicture: Bool
    ) -> Bool {
        theme.backdrop == .image
            && theme.picture != nil
            && cachedPictureID == theme.picture
            && hasCachedPicture
    }

    public static func shouldReuseCachedTexture(
        for theme: StudioTheme,
        cachedTextureID: UUID?,
        hasCachedTexture: Bool
    ) -> Bool {
        theme.texture != nil
            && cachedTextureID == theme.texture
            && hasCachedTexture
    }

    public static func plan(
        for theme: StudioTheme,
        cachedPictureID: UUID?,
        hasCachedPicture: Bool,
        cachedTextureID: UUID?,
        hasCachedTexture: Bool,
        failedAssetIDs: Set<UUID>
    ) -> StudioArtworkHydrationPlan {
        let pictureToLoad: UUID?
        if theme.backdrop == .image,
           let id = theme.picture,
           !(cachedPictureID == id && hasCachedPicture),
           !failedAssetIDs.contains(id) {
            pictureToLoad = id
        } else {
            pictureToLoad = nil
        }

        let textureToLoad: UUID?
        if let id = theme.texture,
           !(cachedTextureID == id && hasCachedTexture),
           !failedAssetIDs.contains(id) {
            textureToLoad = id
        } else {
            textureToLoad = nil
        }

        return StudioArtworkHydrationPlan(
            pictureToLoad: pictureToLoad,
            textureToLoad: textureToLoad
        )
    }
}

/// Pure policy for seeding and applying running-app states to Studio wheel slots
/// without blocking `@MainActor` on synchronous `NSRunningApplication` IPC.
public enum StudioSlotRunStatePolicy {
    public enum RunningNotificationAction: Equatable, Sendable {
        case refreshSlotsAndDock
        case refreshRunningStatesOnly
    }

    public static func runningNotificationAction(
        for slotSource: ProfileSlotSource
    ) -> RunningNotificationAction {
        switch slotSource {
        case .runningDockApps: return .refreshSlotsAndDock
        case .usageAndPins: return .refreshRunningStatesOnly
        }
    }

    public enum RunState: Equatable, Sendable {
        case empty
        case running
        case launchable
        case launching
        case failed
    }

    public struct SlotEntry: Equatable, Sendable {
        public var bundleID: String?
        public var runState: RunState

        public init(bundleID: String?, runState: RunState) {
            self.bundleID = bundleID
            self.runState = runState
        }
    }

    public static func seededRunningBundleIDs(
        slotSource: ProfileSlotSource,
        cachedRunningDockBundleIDs: [String]?,
        cachedRunningBundleIDs: Set<String>
    ) -> Set<String> {
        switch slotSource {
        case .runningDockApps:
            return cachedRunningBundleIDs.union(cachedRunningDockBundleIDs ?? [])
        case .usageAndPins:
            return cachedRunningBundleIDs
        }
    }

    /// Normalizes running bundle IDs into trimmed, lowercased lookup keys,
    /// discarding blank or whitespace-only entries.
    public static func normalizedRunningKeys(
        _ runningIDs: some Sequence<String>
    ) -> Set<String> {
        var keys = Set<String>()
        for raw in runningIDs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            keys.insert(trimmed.lowercased())
        }
        return keys
    }

    /// Returns `true` when `bundleID` (trimmed, non-empty, case-insensitive)
    /// matches an entry in pre-normalized `runningKeys`.
    public static func isRunning(
        _ bundleID: String,
        inNormalizedKeys runningKeys: Set<String>
    ) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return runningKeys.contains(trimmed.lowercased())
    }

    /// Updates `.running` / `.launchable` states from `runningIDs` while
    /// preserving `.empty`, `.launching`, `.failed`, and slots without a bundle
    /// identifier. Returns `nil` if no slot changed so callers can avoid
    /// redundant `@Published` SwiftUI redraws.
    public static func applyRunningBundleIDs(
        _ runningIDs: Set<String>,
        to slots: [SlotEntry]
    ) -> [SlotEntry]? {
        let runningKeys = normalizedRunningKeys(runningIDs)
        var updated = slots
        var changed = false
        for index in updated.indices {
            let slot = updated[index]
            guard let rawBundleID = slot.bundleID else { continue }
            let trimmed = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard slot.runState == .running || slot.runState == .launchable else { continue }
            let nextState: RunState = runningKeys.contains(trimmed.lowercased()) ? .running : .launchable
            if nextState != slot.runState {
                updated[index].runState = nextState
                changed = true
            }
        }
        return changed ? updated : nil
    }
}

/// Pure policy deciding whether an async Studio theme export completion may
/// publish its status banner message to `StudioModel.message`.
public enum StudioExportFeedbackPolicy {
    public static func shouldPublishCompletionMessage(
        isWindowOpen: Bool,
        isSameProfile: Bool,
        isSameFeedbackEpoch: Bool
    ) -> Bool {
        isWindowOpen && isSameProfile && isSameFeedbackEpoch
    }
}

/// Pure policy governing Studio theme export task cancellation when Halo Studio
/// closes and suppressing cancellation or stale errors from `StudioModel.message`.
public enum StudioExportLifecyclePolicy {
    public static func shouldCancelExportOnClose(
        isExporting: Bool,
        hasActiveExportTask: Bool
    ) -> Bool {
        isExporting || hasActiveExportTask
    }

    public static func shouldPublishExportFailure(
        isCancellationError: Bool,
        isWindowOpen: Bool,
        isSameProfile: Bool,
        isSameFeedbackEpoch: Bool
    ) -> Bool {
        guard !isCancellationError else { return false }
        return StudioExportFeedbackPolicy.shouldPublishCompletionMessage(
            isWindowOpen: isWindowOpen,
            isSameProfile: isSameProfile,
            isSameFeedbackEpoch: isSameFeedbackEpoch
        )
    }
}

/// Pure policy gating Studio CLI subprocess probes and resumption of cancelled
/// probes on window visibility and system-active state so probes never spawn
/// or continue while Halo Studio is closed, Dock-miniaturized, or
/// system-suspended/screen-locked.
public enum StudioToolProbePolicy {
    public static func shouldRunToolProbe(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    public static func shouldResumeCancelledProbes(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    public static func shouldRetainCancelledProbesForResume(
        isWindowClosing: Bool
    ) -> Bool {
        !isWindowClosing
    }

    public static func shouldApplyProbeResult(
        isTaskCancelled: Bool,
        probeGeneration: UInt64,
        currentGeneration: UInt64
    ) -> Bool {
        !isTaskCancelled && probeGeneration == currentGeneration
    }
}

/// One editor session per profile. Locks apply to generation only. History
/// contains asset IDs rather than image data, even for continuous drags.
public struct StudioDraft: Sendable {
    public private(set) var theme: StudioTheme
    public private(set) var applied: StudioTheme
    public var locks: Set<StudioTheme.Layer> = []
    private var history = StudioHistory<StudioTheme>()
    private var continuousKey: String?
    public var canUndo: Bool {
        continuousKey == nil ? history.canUndo : history.hasEffectiveUndo(from: theme)
    }
    public var canRedo: Bool { history.canRedo }
    public var modified: Bool { theme != applied }

    public init(theme: StudioTheme) {
        self.theme = theme
        self.applied = theme
    }

    public mutating func edit(_ next: StudioTheme, coalescing key: String? = nil) {
        guard theme != next else { return }
        if key == nil || key != continuousKey {
            history.record(theme)
        }
        continuousKey = key
        theme = next
    }

    @discardableResult
    public mutating func endGesture() -> Bool {
        guard continuousKey != nil else { return false }
        continuousKey = nil
        return history.discardTopIfEqual(to: theme)
    }

    @discardableResult
    public mutating func replaceCurrentWithoutHistory(_ next: StudioTheme) -> Bool {
        theme = next
        continuousKey = nil
        let discardedUndo = history.discardTopIfEqual(to: theme)
        _ = history.discardRedoTopIfEqual(to: theme)
        return discardedUndo
    }

    public mutating func undo() {
        endGesture()
        guard let previous = history.undo(current: theme) else { return }
        theme = previous
    }

    public mutating func redo() {
        endGesture()
        guard let next = history.redo(current: theme) else { return }
        theme = next
    }

    public mutating func markApplied() {
        endGesture()
        applied = theme
    }

    public mutating func replaceThemeAndMarkApplied(_ next: StudioTheme) {
        endGesture()
        theme = next
        applied = next
        _ = history.discardTopIfEqual(to: theme)
        _ = history.discardRedoTopIfEqual(to: theme)
    }
}
