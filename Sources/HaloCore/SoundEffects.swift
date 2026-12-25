import Foundation

/// The three UX moments Halo plays a sound for.
///
/// Names match the user-visible feature ("召唤 / 切换 / 滑动") rather than the
/// macOS system sound they map to internally, so we can swap in custom
/// `.aiff` assets later without renaming the call sites.
public enum HaloSoundEffect: String, Sendable, CaseIterable {
    /// Halo appears on screen.
    case summon
    /// User commits a slot — the actual app switch fires.
    case commit
    /// Highlighted slot moves (scroll wheel or arrow key tick).
    case slide

    /// macOS built-in sound name. Cheap, no resources to ship.
    public var systemSoundName: String {
        switch self {
        case .summon: return "Glass"
        case .commit: return "Pop"
        case .slide:  return "Tink"
        }
    }
}
