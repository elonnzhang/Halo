import Foundation
import CoreGraphics

/// Well-known macOS system or ubiquitous app shortcuts that conflict with a
/// global summon chord. Used by Settings to show a non-blocking advisory.
public enum SummonHotkeyConflict: Equatable, Sendable {
    /// `⌘Space` — Spotlight Search.
    case spotlight
    /// `⌃Space` — Switch Input Source.
    case inputSource
    /// `⌘Tab` — macOS App Switcher.
    case appSwitcher
    /// Common single-⌘ app shortcuts (`⌘Q/W/H/M/C/V/X/Z/A/S/N`).
    case systemShortcut
}

/// Parsed representation of a user-typed key combo like `"cmd+shift+n"`,
/// `"⌃⌥F"`, or `"ctrl+space"`. The executor pipes this to `CGEvent.post`
/// to send the keystroke to a target app.
public struct KeyboardShortcut: Equatable, Sendable {
    /// `CGKeyCode` (== UInt16). Stored unbridged so the type stays Sendable
    /// without importing CoreGraphics in tests that only consume the value.
    public let keyCode: UInt16
    /// `CGEventFlags.rawValue`. Bit 17 = Command, bit 18 = Shift,
    /// bit 19 = Option/Alt, bit 20 = Control. Constants:
    /// `.maskCommand` = 0x100000, `.maskShift` = 0x20000,
    /// `.maskAlternate` = 0x80000, `.maskControl` = 0x40000.
    public let modifierMask: UInt64

    public init(keyCode: UInt16, modifierMask: UInt64) {
        self.keyCode = keyCode
        self.modifierMask = modifierMask
    }

    /// Permissive parser. Accepts:
    ///   - `cmd+shift+n` — English tokens with `+` / `-` / space separators
    ///   - `⌃⌥F`, `⌘-`, `⌘Page Up` — symbol modifiers packed against the key
    ///   - mixed forms like `cmd+⇧+n`, `cmd+⇧n`, and literal ANSI punctuation like `cmd+-`
    /// Returns nil for empty input, unknown key glyphs, dangling separators,
    /// a bare `"-"` without modifiers, or multiple non-modifier tokens that do
    /// not form a multi-word key name.
    public static func parse(_ input: String) -> KeyboardShortcut? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var flags: UInt64 = 0
        var rest = Substring(trimmed)
        var hasLeadingSymbolModifier = false

        // Peel symbol-form modifier glyphs off the front. `⌃⌥F` becomes
        // flags = ctrl|opt with rest = "F".
        while let first = rest.first, let mask = symbolMask(first) {
            flags |= mask
            hasLeadingSymbolModifier = true
            rest = rest.dropFirst()
        }

        guard !rest.isEmpty else { return nil }

        // Packed symbol modifiers immediately followed by literal `"-"`
        // (e.g. `"⌘-"`, `"⇧⌘-"`). Note `"⌘-n"` continues below because
        // `rest` has more than one character.
        if hasLeadingSymbolModifier && rest == "-" {
            return KeyboardShortcut(keyCode: 27, modifierMask: flags)
        }

        // Allow a single separator right after leading symbol modifiers
        // (e.g. `"⌘+opt+enter"`, `"⌘+-"`, `"⌘ -"`, `"⌘--"`, `"⌘-n"`).
        if hasLeadingSymbolModifier, consumeSeparator(from: &rest) != nil {
            guard !rest.isEmpty else { return nil }
        }

        var keyTokens: [String] = []
        var lastSeparator: TokenSeparator?

        while !rest.isEmpty {
            let token: String
            if rest == "-" {
                // Literal `"-"` key requires at least one modifier so a bare
                // `"-"` is rejected rather than accepted as an unmodified key.
                guard flags != 0 else { return nil }
                token = "-"
                rest = rest.dropFirst()
            } else {
                let end = rest.firstIndex(where: { $0 == "+" || $0 == "-" || $0 == " " || $0 == "\t" }) ?? rest.endIndex
                guard end > rest.startIndex else { return nil }
                token = String(rest[..<end])
                rest = rest[end...]
            }

            let lower = token.lowercased()
            if keyTokens.isEmpty, let mod = modifierMask(for: lower) {
                flags |= mod
            } else if keyTokens.isEmpty {
                var remaining = Substring(token)
                var peeledCount = 0
                while let first = remaining.first, let mask = symbolMask(first) {
                    flags |= mask
                    peeledCount += 1
                    remaining = remaining.dropFirst()
                }
                if peeledCount > 0 {
                    if remaining.isEmpty {
                        // Packed inline symbol modifier(s) immediately followed by
                        // literal `"-"` (e.g. `"cmd+⇧-"`, `"ctrl+⇧⌥-"`).
                        if rest == "-" {
                            return KeyboardShortcut(keyCode: 27, modifierMask: flags)
                        }
                    } else {
                        let suffixLower = remaining.lowercased()
                        if let mod = modifierMask(for: suffixLower) {
                            flags |= mod
                        } else {
                            keyTokens.append(suffixLower)
                        }
                    }
                } else {
                    keyTokens.append(lower)
                }
            } else if lastSeparator == .space {
                // Multi-word key names emitted by `displaySymbols` /
                // `displayKeyName` (`"Page Up"`, `"Page Down"`, `"Forward Delete"`).
                keyTokens.append(lower)
            } else {
                return nil
            }

            if !rest.isEmpty {
                guard let sep = consumeSeparator(from: &rest), !rest.isEmpty else {
                    return nil
                }
                lastSeparator = sep
            }
        }

        guard !keyTokens.isEmpty else { return nil }
        let keyName = keyTokens.joined(separator: " ")
        guard let kc = keyCode(for: keyName) else { return nil }
        return KeyboardShortcut(keyCode: kc, modifierMask: flags)
    }

    private enum TokenSeparator {
        case plus
        case hyphen
        case space
    }

    /// Consumes a single separator (`+`, `-`, or one-or-more horizontal spaces)
    /// from the start of `rest`, allowing optional spaces around `+` or `-`.
    /// Returns `nil` when `rest` does not begin with a separator.
    private static func consumeSeparator(from rest: inout Substring) -> TokenSeparator? {
        var sawSpace = false
        while rest.first == " " || rest.first == "\t" {
            sawSpace = true
            rest = rest.dropFirst()
        }

        if rest.first == "+" {
            rest = rest.dropFirst()
            while rest.first == " " || rest.first == "\t" {
                rest = rest.dropFirst()
            }
            return .plus
        }

        if rest.first == "-" {
            // If whitespace already separated the previous token and `"-"` is
            // the final character (e.g. `"cmd -"` or `"⌘ -"`), keep `"-"` as
            // the literal minus key token instead of eating it as a separator.
            if sawSpace && rest.count == 1 {
                return .space
            }
            rest = rest.dropFirst()
            while rest.first == " " || rest.first == "\t" {
                rest = rest.dropFirst()
            }
            return .hyphen
        }

        return sawSpace ? .space : nil
    }

    private static func symbolMask(_ glyph: Character) -> UInt64? {
        switch glyph {
        case "⌘": return 0x100000
        case "⇧": return 0x020000
        case "⌥": return 0x080000
        case "⌃": return 0x040000
        default: return nil
        }
    }

    private static func modifierMask(for token: String) -> UInt64? {
        switch token {
        case "cmd", "command": return 0x100000
        case "shift":          return 0x020000
        case "opt", "option", "alt": return 0x080000
        case "ctrl", "control": return 0x040000
        default: return nil
        }
    }

    /// Maps a single-character, compact symbol, or named key to a virtual key
    /// code. Covers the ASCII alphabet, digit row, all 11 US ANSI punctuation
    /// keys, ISO `§`, `Help`, standard HIToolbox numeric keypad keys,
    /// navigation/special keys (including compact `displaySymbols` glyphs),
    /// and F1..F20 so every key supported by `displayKeyName` /
    /// `displaySymbols` round-trips cleanly through `parse(_:)`.
    private static func keyCode(for token: String) -> UInt16? {
        switch token {
        // Letters (US layout virtual codes)
        case "a": return 0;  case "b": return 11; case "c": return 8;  case "d": return 2
        case "e": return 14; case "f": return 3;  case "g": return 5;  case "h": return 4
        case "i": return 34; case "j": return 38; case "k": return 40; case "l": return 37
        case "m": return 46; case "n": return 45; case "o": return 31; case "p": return 35
        case "q": return 12; case "r": return 15; case "s": return 1;  case "t": return 17
        case "u": return 32; case "v": return 9;  case "w": return 13; case "x": return 7
        case "y": return 16; case "z": return 6
        // Digits
        case "1": return 18; case "2": return 19; case "3": return 20; case "4": return 21
        case "5": return 23; case "6": return 22; case "7": return 26; case "8": return 28
        case "9": return 25; case "0": return 29
        // Named & compact-symbol special keys
        case "space": return 49
        case "return", "enter", "↩": return 36
        case "tab", "⇥": return 48
        case "escape", "esc", "⎋": return 53
        case "delete", "backspace", "⌫": return 51
        case "forwarddelete", "forward delete", "fwddelete", "fdel", "⌦": return 117
        // Arrows
        case "left",  "←": return 123
        case "right", "→": return 124
        case "down",  "↓": return 125
        case "up",    "↑": return 126
        // Navigation
        case "home", "↖": return 115
        case "end",  "↘": return 119
        case "pageup", "page up", "pgup", "⇞": return 116
        case "pagedown", "page down", "pgdn", "⇟": return 121
        // ANSI punctuation (named + literal US ANSI characters)
        case "comma", ",": return 43
        case "period", "dot", ".": return 47
        case "slash", "/": return 44
        case "backslash", "\\": return 42
        case "semicolon", ";": return 41
        case "quote", "'": return 39
        case "leftbracket", "[": return 33
        case "rightbracket", "]": return 30
        case "minus", "-": return 27
        case "equal", "=": return 24
        case "grave", "`": return 50
        // F1..F20
        case "f1": return 122; case "f2": return 120; case "f3": return 99
        case "f4": return 118; case "f5": return 96;  case "f6": return 97
        case "f7": return 98;  case "f8": return 100; case "f9": return 101
        case "f10": return 109; case "f11": return 103; case "f12": return 111
        case "f13": return 105; case "f14": return 107; case "f15": return 113
        case "f16": return 106; case "f17": return 64;  case "f18": return 79
        case "f19": return 80;  case "f20": return 90
        // ISO section & Help
        case "§", "section": return 10
        case "help": return 114
        // Numeric keypad (HIToolbox kVK_ANSI_Keypad*)
        case "keypad 0", "keypad0", "kp0", "num0": return 82
        case "keypad 1", "keypad1", "kp1", "num1": return 83
        case "keypad 2", "keypad2", "kp2", "num2": return 84
        case "keypad 3", "keypad3", "kp3", "num3": return 85
        case "keypad 4", "keypad4", "kp4", "num4": return 86
        case "keypad 5", "keypad5", "kp5", "num5": return 87
        case "keypad 6", "keypad6", "kp6", "num6": return 88
        case "keypad 7", "keypad7", "kp7", "num7": return 89
        case "keypad 8", "keypad8", "kp8", "num8": return 91
        case "keypad 9", "keypad9", "kp9", "num9": return 92
        case "keypad enter", "keypadenter", "kpenter", "numenter", "⌤": return 76
        case "keypad plus", "keypadplus", "kpplus", "numplus": return 69
        case "keypad minus", "keypadminus", "kpminus", "numminus": return 78
        case "keypad multiply", "keypadmultiply", "kpmultiply", "kp*", "num*": return 67
        case "keypad divide", "keypaddivide", "kpdivide", "kp/", "num/": return 75
        case "keypad decimal", "keypaddecimal", "kpdecimal", "kp.", "num.": return 65
        case "keypad equals", "keypadequals", "kpequals", "kp=", "num=": return 81
        case "keypad clear", "keypadclear", "kpclear", "clear": return 71
        default: return nil
        }
    }

    /// Human-readable key label for Settings hotkey chips and shortcut references
    /// (for example `"Space"`, `"Forward Delete"`, `"Page Up"`, `"F12"`, or
    /// `"key:200"` for unmapped virtual key codes).
    public static func displayKeyName(for keyCode: UInt32) -> String {
        mappedKeyName(for: keyCode) ?? "key:\(keyCode)"
    }

    private static func mappedKeyName(for keyCode: UInt32) -> String? {
        switch keyCode {
        // Letters (US ANSI virtual key codes)
        case 0: return "A";  case 11: return "B"; case 8: return "C";  case 2: return "D"
        case 14: return "E"; case 3: return "F";  case 5: return "G";  case 4: return "H"
        case 34: return "I"; case 38: return "J"; case 40: return "K"; case 37: return "L"
        case 46: return "M"; case 45: return "N"; case 31: return "O"; case 35: return "P"
        case 12: return "Q"; case 15: return "R"; case 1: return "S";  case 17: return "T"
        case 32: return "U"; case 9: return "V";  case 13: return "W"; case 7: return "X"
        case 16: return "Y"; case 6: return "Z"
        // Digits
        case 29: return "0"; case 18: return "1"; case 19: return "2"; case 20: return "3"
        case 21: return "4"; case 23: return "5"; case 22: return "6"; case 26: return "7"
        case 28: return "8"; case 25: return "9"
        // Special keys
        case 49: return "Space"
        case 36: return "Return"
        case 48: return "Tab"
        case 51: return "Delete"
        case 117: return "Forward Delete"
        case 53: return "Escape"
        // Arrows
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        // Navigation
        case 115: return "Home"
        case 119: return "End"
        case 116: return "Page Up"
        case 121: return "Page Down"
        // ANSI punctuation
        case 27: return "-"
        case 24: return "="
        case 33: return "["
        case 30: return "]"
        case 42: return "\\"
        case 41: return ";"
        case 39: return "'"
        case 43: return ","
        case 47: return "."
        case 44: return "/"
        case 50: return "`"
        // Function keys F1–F20
        case 122: return "F1";  case 120: return "F2";  case 99: return "F3"
        case 118: return "F4";  case 96: return "F5";   case 97: return "F6"
        case 98: return "F7";   case 100: return "F8";  case 101: return "F9"
        case 109: return "F10"; case 103: return "F11"; case 111: return "F12"
        case 105: return "F13"; case 107: return "F14"; case 113: return "F15"
        case 106: return "F16"; case 64: return "F17";  case 79: return "F18"
        case 80: return "F19";  case 90: return "F20"
        // ISO section & Help
        case 10: return "§"
        case 114: return "Help"
        // Numeric keypad (HIToolbox kVK_ANSI_Keypad*)
        case 65: return "Keypad Decimal"
        case 67: return "Keypad Multiply"
        case 69: return "Keypad Plus"
        case 71: return "Keypad Clear"
        case 75: return "Keypad Divide"
        case 76: return "Keypad Enter"
        case 78: return "Keypad Minus"
        case 81: return "Keypad Equals"
        case 82: return "Keypad 0"; case 83: return "Keypad 1"; case 84: return "Keypad 2"
        case 85: return "Keypad 3"; case 86: return "Keypad 4"; case 87: return "Keypad 5"
        case 88: return "Keypad 6"; case 89: return "Keypad 7"; case 91: return "Keypad 8"
        case 92: return "Keypad 9"
        default: return nil
        }
    }

    /// Human-readable form for Settings preview: `⌘⌥N`, `⇧⌃F5`, etc.
    public var displaySymbols: String {
        var out = ""
        if modifierMask & 0x040000 != 0 { out += "⌃" }    // control
        if modifierMask & 0x080000 != 0 { out += "⌥" }    // option
        if modifierMask & 0x020000 != 0 { out += "⇧" }    // shift
        if modifierMask & 0x100000 != 0 { out += "⌘" }    // command
        out += keyGlyph
        return out
    }

    private var keyGlyph: String {
        switch keyCode {
        case 36: return "↩"
        case 48: return "⇥"
        case 53: return "⎋"
        case 51: return "⌫"
        case 76: return "⌤"
        case 117: return "⌦"
        default:
            return Self.mappedKeyName(for: UInt32(keyCode)) ?? "[kc:\(keyCode)]"
        }
    }

    /// Valid Carbon virtual keycode range accepted for global summon hotkeys.
    public static let validSummonKeyCodeRange: ClosedRange<UInt16> = 0...127

    /// Modifier-key virtual keycodes (Right Command, Command, Shift, Caps Lock,
    /// Option, Control, Right Shift, Right Option, Right Control, Function)
    /// that cannot form triggerable Carbon global hotkeys.
    private static let modifierVirtualKeyCodes: Set<UInt16> = [
        54, 55, 56, 57, 58, 59, 60, 61, 62, 63,
    ]

    private static let functionKeyCodes: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, // F1–F10
        103, 111, 105, 107, 113, 106, 64, 79, 80, 90, // F11–F20
    ]

    /// Returns whether `keyCode` is a valid non-modifier Carbon virtual keycode
    /// (`0...127`, excluding modifier keycodes `54...63`) for global summon hotkeys.
    public static func isValidSummonKeyCode(_ keyCode: UInt32) -> Bool {
        guard let raw = UInt16(exactly: keyCode),
              validSummonKeyCodeRange.contains(raw) else { return false }
        return !modifierVirtualKeyCodes.contains(raw)
    }

    /// Returns whether `keyCode` + `modifiers` is safe to bind as a global
    /// Carbon summon hotkey. Rejects out-of-range (`> 127`) and modifier
    /// virtual keycodes (`54...63`), unmodified keys, and Shift-only
    /// non-function chords (such as `⇧A`, `⇧Space`, `⇧1`, or `⇧/`) that would
    /// intercept normal uppercase typing and shifted punctuation system-wide.
    public static func isAcceptableSummonHotkey(
        keyCode: UInt16,
        modifiers: HotkeyModifiers
    ) -> Bool {
        guard isValidSummonKeyCode(UInt32(keyCode)) else { return false }
        guard !modifiers.isEmpty else { return false }
        if modifiers.contains(.command) || modifiers.contains(.option) || modifiers.contains(.control) {
            return true
        }
        if modifiers == [.shift] {
            return functionKeyCodes.contains(keyCode)
        }
        return false
    }

    private static let commonCommandShortcutKeyCodes: Set<UInt16> = [
        12, // Q
        13, // W
        4,  // H
        46, // M
        8,  // C
        9,  // V
        7,  // X
        6,  // Z
        0,  // A
        1,  // S
        45, // N
    ]

    /// Returns a conflict advisory when `keyCode` + `modifiers` collides with
    /// a reserved macOS chord or ubiquitous single-⌘ shortcut. Chords that add
    /// extra modifiers (such as Halo's default `⌘⌥Space`) return `nil`.
    public static func summonConflict(
        keyCode: UInt16,
        modifiers: HotkeyModifiers
    ) -> SummonHotkeyConflict? {
        if modifiers == [.command] {
            if keyCode == 49 { return .spotlight }
            if keyCode == 48 { return .appSwitcher }
            if commonCommandShortcutKeyCodes.contains(keyCode) { return .systemShortcut }
            return nil
        }
        if modifiers == [.control] && keyCode == 49 {
            return .inputSource
        }
        return nil
    }

    /// Checks whether `payload` parses to the same normalized key combo as any
    /// other `.keyboardShortcut` action in `actions`. Returns the first
    /// conflicting action's label, or `nil` when unparseable or unique.
    public static func duplicateActionName(
        forShortcutPayload payload: String,
        excluding actionID: UUID?,
        in actions: [HaloAction]
    ) -> String? {
        guard let parsed = parse(payload) else { return nil }
        for action in actions {
            guard action.kind == .keyboardShortcut else { continue }
            if let actionID, action.id == actionID { continue }
            if parse(action.payload) == parsed {
                return action.label
            }
        }
        return nil
    }
}
