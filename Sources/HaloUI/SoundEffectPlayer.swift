import AppKit
import HaloCore

/// Plays the three UX sounds. Reads the live `AppPreferences.shared` toggle
/// on every call so flipping it in Settings takes effect immediately.
///
/// `NSSound.play()` is fire-and-forget; we copy the cached instance per call
/// so rapid `.slide` ticks during a fast scroll overlap naturally instead of
/// the second tick silently aborting because the previous play is still in
/// flight.
@MainActor
public final class SoundEffectPlayer {
    public static let shared = SoundEffectPlayer()

    /// Minimum spacing between `.slide` ticks in production so a fast sweep
    /// across a dense wheel doesn't spam overlapping `NSSound` copies.
    public static let defaultSlideMinInterval: TimeInterval = 0.030

    private let isEnabled: () -> Bool
    private let loadSound: (String) -> AnyObject?
    private let playSound: (AnyObject) -> Void
    private let slideMinInterval: TimeInterval
    private let clock: () -> TimeInterval
    private var cache: [HaloSoundEffect: AnyObject] = [:]
    private var missing: Set<HaloSoundEffect> = []
    private var lastSlideTime: TimeInterval?

    public convenience init() {
        self.init(
            isEnabled: { AppPreferences.shared.soundEffectsEnabled },
            loadSound: { name in NSSound(named: NSSound.Name(name)) },
            playSound: { raw in
                guard let template = raw as? NSSound else { return }
                // Copy so the next tick of the same effect can overlap without the
                // currently-playing instance cutting itself off mid-decay.
                let instance = (template.copy() as? NSSound) ?? template
                instance.play()
            },
            slideMinInterval: Self.defaultSlideMinInterval,
            clock: { ProcessInfo.processInfo.systemUptime }
        )
    }

    internal init(
        isEnabled: @escaping () -> Bool,
        loadSound: @escaping (String) -> AnyObject?,
        playSound: @escaping (AnyObject) -> Void,
        slideMinInterval: TimeInterval = 0,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.isEnabled = isEnabled
        self.loadSound = loadSound
        self.playSound = playSound
        self.slideMinInterval = slideMinInterval.isFinite ? max(0, slideMinInterval) : 0
        self.clock = clock
    }

    public func play(_ effect: HaloSoundEffect) {
        guard isEnabled() else { return }
        guard !missing.contains(effect) else { return }

        let slideTimestamp: TimeInterval?
        if effect == .slide, slideMinInterval > 0 {
            let now = clock()
            guard now.isFinite else { return }
            if let last = lastSlideTime, now >= last, now - last < slideMinInterval {
                return
            }
            slideTimestamp = now
        } else {
            slideTimestamp = nil
        }

        let template: AnyObject
        if let cached = cache[effect] {
            template = cached
        } else if let sound = loadSound(effect.systemSoundName) {
            cache[effect] = sound
            template = sound
        } else {
            missing.insert(effect)
            return
        }

        if let slideTimestamp {
            lastSlideTime = slideTimestamp
        }
        playSound(template)
    }
}
