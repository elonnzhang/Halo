import Foundation

/// Which physical key (or button) drives Halo's second, single-handed
/// trigger path. The chord registered with the global hotkey is unaffected;
/// this enum only controls the auxiliary double-tap detector.
///
/// All five cases are detectable via polling — `CGEventSource.flagsState`
/// for keyboard detection (its NX device-dependent bits give the L/R
/// Option distinction that `NSEvent.modifierFlags` doesn't carry) and
/// `NSEvent.pressedMouseButtons` bitmask for middle mouse. None of these
/// APIs require Accessibility permission.
public enum DoubleTapTrigger: String, Codable, Sendable, CaseIterable {
    case leftOption
    case rightOption
    case command
    case control
    case middleMouse

    public var displayLabel: String {
        switch self {
        case .leftOption:  return NSLocalizedString("⌥ Option (Left)", comment: "DoubleTapTrigger label")
        case .rightOption: return NSLocalizedString("⌥ Option (Right)", comment: "DoubleTapTrigger label")
        case .command:     return NSLocalizedString("⌘ Command", comment: "DoubleTapTrigger label")
        case .control:     return NSLocalizedString("⌃ Control", comment: "DoubleTapTrigger label")
        case .middleMouse: return NSLocalizedString("Mouse 3 (Middle)", comment: "DoubleTapTrigger label")
        }
    }

    /// Short key name used inside inline gesture instructions.
    public var shortKeyName: String {
        switch self {
        case .leftOption:  return NSLocalizedString("Left Option", comment: "Short trigger name")
        case .rightOption: return NSLocalizedString("Right Option", comment: "Short trigger name")
        case .command:     return NSLocalizedString("Command", comment: "Short trigger name")
        case .control:     return NSLocalizedString("Control", comment: "Short trigger name")
        case .middleMouse: return NSLocalizedString("Middle Mouse", comment: "Short trigger name")
        }
    }

    /// Explicit four-step gesture instruction emphasising that the second press
    /// must be held while pointing to an app.
    public var gestureFlowHint: String {
        String(
            format: NSLocalizedString(
                "Double-tap %@ → hold → select → release",
                comment: "Double-tap hold gesture flow"
            ),
            shortKeyName
        )
    }

    /// True when the trigger is a keyboard key polled via
    /// `CGEventSource.flagsState` / `NSEvent.modifierFlags`. The
    /// middle-mouse path polls `NSEvent.pressedMouseButtons` instead.
    public var isKeyboard: Bool {
        switch self {
        case .middleMouse: return false
        default:           return true
        }
    }
}
