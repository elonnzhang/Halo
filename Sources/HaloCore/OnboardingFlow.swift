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
}

/// Pure navigation state for the onboarding overlay. Kept UI-free so the
/// step rules (skip-when-granted, completion, bounds) are unit-testable.
public struct OnboardingFlow: Equatable, Sendable {
    /// Hits needed on the aim step before it counts as completed.
    public static let aimHitsRequired = 3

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
}
