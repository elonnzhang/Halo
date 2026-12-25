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

    private var cache: [HaloSoundEffect: NSSound] = [:]

    public init() {}

    public func play(_ effect: HaloSoundEffect) {
        guard AppPreferences.shared.soundEffectsEnabled else { return }
        let template: NSSound
        if let cached = cache[effect] {
            template = cached
        } else if let sound = NSSound(named: NSSound.Name(effect.systemSoundName)) {
            cache[effect] = sound
            template = sound
        } else {
            return
        }
        // Copy so the next tick of the same effect can overlap without the
        // currently-playing instance cutting itself off mid-decay.
        let instance = (template.copy() as? NSSound) ?? template
        instance.play()
    }
}
