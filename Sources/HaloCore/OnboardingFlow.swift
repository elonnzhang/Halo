import Foundation

/// One page of the first-launch onboarding. Order is the presentation
/// order; `OnboardingFlow` drops `.permission` when Accessibility is
/// already granted at the time the flow starts.
public enum OnboardingStep: Int, CaseIterable, Sendable {
    /// Real wheel icons fly in and assemble into the glowing ring.
    case intro
    /// Pick the double-tap trigger (keyboard modifier or middle mouse).
    case trigger
    /// Live detection of the summon gesture or the hotkey chord.
    case summon
    /// Interactive wheel: "the direction is the shortcut".
    case aim
    /// Animated illustration of Tab → ALL and ⇧ → Action Arc.
    case tour
    /// Optional Accessibility grant for the Action Arc's AX chips.
    case permission
    /// Recap and hand-off.
    case finish

    /// Steps the user has to *do* something on. Next stays available on
    /// them (nothing is mandatory) but reads as "Skip" until completed.
    public var isInteractive: Bool {
        switch self {
        case .summon, .aim: return true
        default:            return false
        }
    }

    /// Steps that listen for the live double-tap summon gesture. Static
    /// steps keep the 25 Hz polling monitor stopped.
    public var usesDoubleTapMonitor: Bool {
        switch self {
        case .summon, .aim:
            return true
        case .intro, .trigger, .tour, .permission, .finish:
            return false
        }
    }
}

/// Pure snapshot of a key-down event and wheel state needed to decide how
/// onboarding should handle the key.
public struct OnboardingKeyInput: Equatable, Sendable {
    public var keyCode: Int
    public var hasCommand: Bool
    public var hasOtherModifiers: Bool
    public var hasShift: Bool
    public var matchesSummonChord: Bool
    public var numberKeyCommitEnabled: Bool
    public var slotCount: Int
    public var currentHoverSlot: Int?
    public var digitSlot: Int?
    public var isRepeat: Bool

    public init(
        keyCode: Int,
        hasCommand: Bool = false,
        hasOtherModifiers: Bool = false,
        hasShift: Bool = false,
        matchesSummonChord: Bool = false,
        numberKeyCommitEnabled: Bool = false,
        slotCount: Int = 0,
        currentHoverSlot: Int? = nil,
        digitSlot: Int? = nil,
        isRepeat: Bool = false
    ) {
        self.keyCode = keyCode
        self.hasCommand = hasCommand
        self.hasOtherModifiers = hasOtherModifiers
        self.hasShift = hasShift
        self.matchesSummonChord = matchesSummonChord
        self.numberKeyCommitEnabled = numberKeyCommitEnabled
        self.slotCount = slotCount
        self.currentHoverSlot = currentHoverSlot
        self.digitSlot = digitSlot
        self.isRepeat = isRepeat
    }
}

/// Pure routing outcome for an onboarding key event.
public enum OnboardingKeyAction: Equatable, Sendable {
    case ignore
    case swallow
    case skipAll
    case chordPressed
    case advanceSelection(Int)
    case chooseHoveredSlot
    case commitHighlighted
    case chooseDigitSlot(Int)
    case next
    case back
}

/// Pure navigation state for the onboarding overlay. Kept UI-free so the
/// step rules (skip-when-granted, completion, bounds) are unit-testable.
public struct OnboardingFlow: Equatable, Sendable {
    /// Hits needed on the aim step before it counts as completed.
    public static let aimHitsRequired = 3

    private static let aimKeyLabels = [
        "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "="
    ]

    public let steps: [OnboardingStep]
    public private(set) var index: Int = 0
    public private(set) var completed: Set<OnboardingStep> = []
    public private(set) var aimHits: Int = 0

    public init(accessibilityTrusted: Bool) {
        steps = OnboardingStep.allCases.filter {
            !(accessibilityTrusted && $0 == .permission)
        }
    }

    public var step: OnboardingStep { steps[index] }
    public var isFirst: Bool { index == 0 }
    public var isLast: Bool { index == steps.count - 1 }
    public var stepCount: Int { steps.count }

    /// True when the current interactive step hasn't been done yet; the UI
    /// labels the forward button "Skip" in that case.
    public var isCurrentStepPending: Bool {
        step.isInteractive && !completed.contains(step)
    }

    /// Advance one step. Returns false at the end (caller finishes the flow).
    @discardableResult
    public mutating func next() -> Bool {
        guard !isLast else { return false }
        index += 1
        return true
    }

    @discardableResult
    public mutating func back() -> Bool {
        guard !isFirst else { return false }
        index -= 1
        return true
    }

    /// Jump straight to `step` if it is part of this flow.
    @discardableResult
    public mutating func go(to step: OnboardingStep) -> Bool {
        guard let i = steps.firstIndex(of: step) else { return false }
        index = i
        return true
    }

    public mutating func markCompleted(_ step: OnboardingStep) {
        completed.insert(step)
    }

    /// Undo a completion, e.g. the summon step after the user picks a
    /// different trigger. Resetting `.aim` also clears its hit count.
    public mutating func resetCompletion(_ step: OnboardingStep) {
        completed.remove(step)
        if step == .aim { aimHits = 0 }
    }

    public func isCompleted(_ step: OnboardingStep) -> Bool {
        completed.contains(step)
    }

    /// Count one correct hit on the aim step. Completes the step once
    /// `aimHitsRequired` is reached; further hits are ignored.
    public mutating func recordAimHit() {
        guard aimHits < Self.aimHitsRequired else { return }
        aimHits += 1
        if aimHits >= Self.aimHitsRequired {
            completed.insert(.aim)
        }
    }

    /// Route a key event for the current onboarding step without touching UI state.
    public func routeKey(
        _ input: OnboardingKeyInput,
        hasHighlightedAimSlot: Bool = false,
        isAimSettling: Bool = false
    ) -> OnboardingKeyAction {
        let action = routeRawKey(
            input,
            hasHighlightedAimSlot: hasHighlightedAimSlot,
            isAimSettling: isAimSettling
        )
        guard input.isRepeat else { return action }
        switch action {
        case .ignore, .swallow, .advanceSelection:
            return action
        case .next, .back, .skipAll, .chordPressed,
             .chooseHoveredSlot, .commitHighlighted, .chooseDigitSlot:
            return .swallow
        }
    }

    private func routeRawKey(
        _ input: OnboardingKeyInput,
        hasHighlightedAimSlot: Bool,
        isAimSettling: Bool
    ) -> OnboardingKeyAction {
        // The chord only means something on the summon step; check it first
        // so chords with ⌃/⌥/⇧/⌘ (e.g. ⌃Space, ⌥Space, ⇧⌘…) still complete
        // the Summon step, while letting them through elsewhere.
        if step == .summon, input.matchesSummonChord {
            return .chordPressed
        }
        guard !input.hasCommand && !input.hasOtherModifiers else {
            return .ignore
        }
        if input.hasShift {
            // Pure ⇧ is only allowed for top-row digit slot commit on active
            // `.aim` (international layouts such as AZERTY where digits sit on
            // the shifted layer). Every other shifted key passes through.
            if step == .aim && (isAimSettling || !isCompleted(.aim)),
               input.numberKeyCommitEnabled,
               let slot = input.digitSlot,
               slot >= 0,
               slot < input.slotCount {
                return isAimSettling ? .swallow : .chooseDigitSlot(slot)
            }
            return .ignore
        }
        if input.keyCode == 53 { // Esc
            return .skipAll
        }

        if step == .aim && (isAimSettling || !isCompleted(.aim)) {
            if isAimSettling {
                switch input.keyCode {
                case 123, 124, 125, 126, 49: // arrows, Space
                    return .swallow
                case 36, 76: // Return, Enter
                    return isCompleted(.aim) ? .next : .swallow
                default:
                    if input.numberKeyCommitEnabled,
                       let slot = input.digitSlot,
                       slot >= 0,
                       slot < input.slotCount {
                        return .swallow
                    }
                    return .ignore
                }
            }
            switch input.keyCode {
            case 123, 126: // ←, ↑
                return .advanceSelection(-1)
            case 124, 125: // →, ↓
                return .advanceSelection(1)
            case 49: // Space (consumed even when no slot is hovered)
                return .chooseHoveredSlot
            case 36, 76: // Return, Enter
                return hasHighlightedAimSlot ? .commitHighlighted : .next
            default:
                if input.numberKeyCommitEnabled,
                   let slot = input.digitSlot,
                   slot >= 0,
                   slot < input.slotCount {
                    return .chooseDigitSlot(slot)
                }
                return .ignore
            }
        }

        switch input.keyCode {
        case 36, 76, 124: // Return, Enter, →
            return .next
        case 123: // ←
            return .back
        default:
            return .ignore
        }
    }

    /// 1-based digit (or `0`/`-`/`=`) that commits `slot`, or `nil` when
    /// `slot` has no single-key label.
    public static func aimTargetKeyLabel(forSlot slot: Int) -> String? {
        aimKeyLabels.indices.contains(slot) ? aimKeyLabels[slot] : nil
    }

    /// Candidate aim target slots, excluding `previous` whenever multiple
    /// slots exist so consecutive targets don't repeat.
    public static func candidateAimSlots(from slots: [Int], avoiding previous: Int?) -> [Int] {
        guard slots.count > 1, let previous else { return slots }
        let filtered = slots.filter { $0 != previous }
        return filtered.isEmpty ? slots : filtered
    }

    /// Pure focus/window-occlusion gate for onboarding's `DoubleTapMonitor`.
    /// Returns `true` only on double-tap steps while the host window exists,
    /// is key, and has no attached sheet or interactive child window covering it.
    public static func allowsDoubleTapGesture(
        step: OnboardingStep,
        hasHostWindow: Bool,
        isKeyWindow: Bool,
        hasAttachedSheet: Bool,
        hasInteractiveChild: Bool
    ) -> Bool {
        step.usesDoubleTapMonitor
            && hasHostWindow
            && isKeyWindow
            && !hasAttachedSheet
            && !hasInteractiveChild
    }

    /// Whether onboarding's 25 Hz `DoubleTapMonitor` should actively poll.
    /// Runs only while onboarding is active, the system is awake/unlocked,
    /// and the current step listens for double-tap gestures (`.summon`, `.aim`).
    public static func shouldRunDoubleTapMonitor(
        isRunning: Bool,
        step: OnboardingStep,
        isSystemSuspended: Bool
    ) -> Bool {
        isRunning && !isSystemSuspended && step.usesDoubleTapMonitor
    }

    /// Whether onboarding's 1 Hz Accessibility trust polling timer should run.
    /// Runs only while onboarding is active, the system is awake/unlocked,
    /// the user is on `.permission`, and Accessibility is not yet granted.
    public static func shouldRunAXPolling(
        isRunning: Bool,
        step: OnboardingStep,
        accessibilityGranted: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        isRunning && !isSystemSuspended && step == .permission && !accessibilityGranted
    }

    /// Whether animated step demos (`SummonStep.keyDemo`, `SummonStep.statusPill`
    /// pulse, and `TourStep`'s `AllGridDemo` / `ActionArcDemo`) should run.
    /// Pauses under Reduce Motion, while the system is sleeping or locked, or
    /// while the Welcome overlay is inactive so zero wakeups occur in the
    /// background.
    public static func shouldAnimateStepDemos(
        reduceMotion: Bool,
        isSystemSuspended: Bool,
        isWindowActive: Bool
    ) -> Bool {
        !reduceMotion && !isSystemSuspended && isWindowActive
    }

    /// Whether `OnboardingModel` should actively process background refresh
    /// events (running Dock apps, usage resets, Studio artwork, and preference
    /// edits). Returns `false` when stopped or while the system is sleeping /
    /// locked so background IPC and decodes are deferred until wake.
    public static func shouldProcessBackgroundRefresh(
        isRunning: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        isRunning && !isSystemSuspended
    }

    /// Whether `OnboardingModel` may launch or commit asynchronous background
    /// work (Studio artwork disk decodes, icon/color warmup, running Dock
    /// scans, and running-state probes). Returns `false` before `start()`,
    /// after `stop()`, or while the system is sleeping / locked so `init()`
    /// performs zero background I/O and stopped sessions never write back
    /// stale results.
    public static func shouldStartBackgroundWork(
        isRunning: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        isRunning && !isSystemSuspended
    }

    /// Whether `OnboardingModel.start()` needs to start a Studio artwork load
    /// for `targetProfileID`. Returns `false` when artwork for
    /// `targetProfileID` is already loaded or an artwork load task is already
    /// in flight, preventing redundant disk reads and 2048px decodes.
    public static func shouldReloadArtworkOnStart(
        loadedArtworkProfileID: UUID?,
        targetProfileID: UUID,
        hasInFlightArtworkTask: Bool
    ) -> Bool {
        loadedArtworkProfileID != targetProfileID && !hasInFlightArtworkTask
    }

    /// Whether `OnboardingModel` should post a VoiceOver announcement.
    /// Suppresses announcements when stopped, while the system is sleeping /
    /// locked, or while the Welcome Guide host window or app is inactive so
    /// delayed timers and background refreshes never speak over another app
    /// or a locked screen.
    public static func shouldAnnounce(
        isRunning: Bool,
        isSystemSuspended: Bool,
        isHostWindowKey: Bool,
        isAppActive: Bool
    ) -> Bool {
        isRunning && !isSystemSuspended && isHostWindowKey && isAppActive
    }

    /// Whether onboarding may process user-triggered actions (navigation,
    /// trigger selection, wheel hits, or launching Practice / Accessibility
    /// flows). Returns `false` before `start()`, after `stop()` (including
    /// during the fade-out window), or when an app-modal window is open.
    public static func canHandleUserAction(
        isRunning: Bool,
        hasActiveModalWindow: Bool = false
    ) -> Bool {
        isRunning && !hasActiveModalWindow
    }

    /// Whether the embedded Aim-step wheel should accept interactive pointer or
    /// accessibility input. Disables interaction once `stop()` runs, when the
    /// step isn't interactive, while an aim hit is settling, or while the
    /// system is sleeping / locked.
    public static func allowsAimWheelInteraction(
        isRunning: Bool,
        interactive: Bool,
        isAimSettling: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        isRunning && interactive && !isAimSettling && !isSystemSuspended
    }

    /// Whether leaving the permission step should raise the fullscreen welcome
    /// overlay back to `.modalPanel`. Returns `false` once dismissal has begun
    /// so the fading overlay never flashes back over System Settings.
    public static func shouldRestoreOverlayLevel(isDismissing: Bool) -> Bool {
        !isDismissing
    }

    /// Running bundle IDs to hand to `PracticeArenaModel.buildVisuals` so
    /// `.runningDockApps` profiles never fall back to synchronous
    /// `NSRunningApplication`/`NSWorkspace.runningApplications` IPC on
    /// `@MainActor`. Returns `nil` for other slot sources.
    public static func precomputedRunningBundleIDs(
        slotSource: ProfileSlotSource,
        cachedRunningDockBundleIDs: [String]?
    ) -> Set<String>? {
        slotSource == .runningDockApps ? Set(cachedRunningDockBundleIDs ?? []) : nil
    }

    /// Seeded running bundle IDs to hand to `PracticeArenaModel.buildVisuals`
    /// so neither `.runningDockApps` nor `.usageAndPins` falls back to
    /// synchronous `NSRunningApplication` IPC on `@MainActor`.
    public static func seededRunningBundleIDs(
        slotSource: ProfileSlotSource,
        cachedRunningDockBundleIDs: [String]?,
        cachedRunningBundleIDs: Set<String>
    ) -> Set<String> {
        StudioSlotRunStatePolicy.seededRunningBundleIDs(
            slotSource: slotSource,
            cachedRunningDockBundleIDs: cachedRunningDockBundleIDs,
            cachedRunningBundleIDs: cachedRunningBundleIDs
        )
    }
}
