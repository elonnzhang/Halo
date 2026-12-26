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

    private let isEnabled: () -> Bool
    private let loadSound: (String) -> AnyObject?
    private let playSound: (AnyObject) -> Void
    private var cache: [HaloSoundEffect: AnyObject] = [:]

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
            }
        )
    }

    internal init(
        isEnabled: @escaping () -> Bool,
        loadSound: @escaping (String) -> AnyObject?,
        playSound: @escaping (AnyObject) -> Void
    ) {
        self.isEnabled = isEnabled
        self.loadSound = loadSound
        self.playSound = playSound
    }

    public func play(_ effect: HaloSoundEffect) {
        guard isEnabled() else { return }
        let template: AnyObject
        if let cached = cache[effect] {
            template = cached
        } else if let sound = loadSound(effect.systemSoundName) {
            cache[effect] = sound
            template = sound
        } else {
            return
        }
        playSound(template)
    }
}
