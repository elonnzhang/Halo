import Foundation

/// Pure, UI-free keyboard shortcut resolution across international layouts
/// (QWERTY, AZERTY, Dvorak, Dvorak - QWERTY ⌘, Colemak, QWERTZ, and
/// non-ASCII/Cyrillic/Pinyin input sources).
///
/// Centralizing layout resolution in `HaloCore` gives ALL Launchpad,
/// the Wheel `⌘P` pin toggle, Settings `⌘/`, and Practice Arena one single
/// tested source of truth without importing AppKit or Carbon.
public enum KeyboardLayoutResolver {
    /// Resolve a plain `⌘`-letter shortcut from the active keyboard layout so
    /// AZERTY `⌘A` (hardware keyCode 12) never triggers `⌘Q`, and Dvorak /
    /// Dvorak - QWERTY ⌘ / Colemak / QWERTZ follow the user's real Command
    /// layer keys. Falls back to ANSI hardware keyCodes only when the layout
    /// yields empty or non-ASCII characters (e.g. Cyrillic or non-Latin IME).
    public static func commandShortcutLetter(
        characters: String?,
        charactersIgnoringModifiers: String?,
        keyCode: Int
    ) -> String? {
        let primary = characters?.lowercased()
        let chars = (primary?.isEmpty == false)
            ? primary
            : charactersIgnoringModifiers?.lowercased()
        let hasASCIIChars = chars.map { !$0.isEmpty && $0.allSatisfy(\.isASCII) } ?? false
        if hasASCIIChars {
            return chars
        }
        switch keyCode {
        case 37: return "l"
        case 35: return "p"
        case 15: return "r"
        case 12: return "q"
        default: return nil
        }
    }

    /// Match `⌘/` (Show Keyboard Shortcuts) across US and ISO layouts without
    /// hijacking US `⌘?` (`⌘⇧/`).
    ///
    /// - Plain `⌘`: matches `/` from `characters` (falling back to
    ///   `charactersIgnoringModifiers` only when `characters` is nil or empty,
    ///   so `Dvorak - QWERTY ⌘` `⌘[` with `characters == "["` and
    ///   `charactersIgnoringModifiers == "/"` is not misread as `⌘/`), or
    ///   physical keyCode `44` when the active layout produces non-ASCII/empty characters.
    /// - `⌘⇧`: matches when `charactersIgnoringModifiers == "/"` (e.g. German /
    ///   Swedish / Spanish `⌘⇧7` and French `⌘⇧:`), whereas US `⌘?` yields `"?"`.
    public static func isShortcutsSheetCommand(
        characters: String?,
        charactersIgnoringModifiers: String?,
        keyCode: Int,
        isPlainCommand: Bool,
        isCommandShift: Bool
    ) -> Bool {
        if isPlainCommand {
            let primary = characters
            let chars = (primary?.isEmpty == false) ? primary : charactersIgnoringModifiers
            if chars == "/" {
                return true
            }
            let isASCII = chars.map { !$0.isEmpty && $0.allSatisfy(\.isASCII) } ?? false
            if !isASCII && keyCode == 44 {
                return true
            }
        }
        if isCommandShift, charactersIgnoringModifiers == "/" {
            return true
        }
        return false
    }

    /// Resolve Practice Arena mode shortcut `⌘1` / `⌘2` / `⌘3` to mode indices
    /// `0`, `1`, `2`, preferring layout characters first and falling back to
    /// ANSI top-row keyCodes `18`, `19`, `20` (for AZERTY unshifted digits and
    /// non-ASCII input sources).
    public static func practiceModeIndex(
        characters: String?,
        charactersIgnoringModifiers: String?,
        keyCode: Int
    ) -> Int? {
        let primary = characters?.lowercased()
        let candidate = (primary?.isEmpty == false)
            ? primary
            : charactersIgnoringModifiers?.lowercased()
        if let index = modeIndex(forCharacter: candidate) {
            return index
        }
        if let fallback = charactersIgnoringModifiers?.lowercased(),
           let index = modeIndex(forCharacter: fallback) {
            return index
        }
        switch keyCode {
        case 18: return 0
        case 19: return 1
        case 20: return 2
        default: return nil
        }
    }

    /// Resolve `⌘[` / `⌘]` profile cycling to `-1` / `+1`, preferring non-empty
    /// `characters` over `charactersIgnoringModifiers` (so `Dvorak - QWERTY ⌘`
    /// respects its QWERTY Command layer and never hijacks `⌘-` / `⌘=`) and
    /// falling back to physical US-ANSI `[` (`33`) and `]` (`30`) for European
    /// layouts (QWERTZ / AZERTY / Spanish / Nordic) and non-ASCII input sources.
    /// Explicit conflicting ASCII command characters (`/` / `?` / `=` / `-` /
    /// ASCII letters / ASCII digits) short-circuit to `nil` before keyCode
    /// fallback so Standard Dvorak `⌘/` (keyCode `33`) and `⌘=` (keyCode `30`)
    /// are never hijacked as profile cycling.
    public static func profileCycleDelta(
        characters: String? = nil,
        charactersIgnoringModifiers: String?,
        keyCode: Int
    ) -> Int? {
        let effective = (characters?.isEmpty == false)
            ? characters
            : charactersIgnoringModifiers
        if let chars = effective {
            switch chars {
            case "[": return -1
            case "]": return 1
            default:
                if isConflictingProfileCycleCommandCharacter(chars) {
                    return nil
                }
            }
        }
        switch keyCode {
        case 33: return -1
        case 30: return 1
        default: return nil
        }
    }

    /// Layout-stable top-row keyCode table covering `1–9`, `0`, `-`, `=` -> `0...11`.
    public static func digitSlotIndex(forKeyCode keyCode: Int) -> Int? {
        switch keyCode {
        case 18: return 0   // 1
        case 19: return 1   // 2
        case 20: return 2   // 3
        case 21: return 3   // 4
        case 23: return 4   // 5
        case 22: return 5   // 6
        case 26: return 6   // 7
        case 28: return 7   // 8
        case 25: return 8   // 9
        case 29: return 9   // 0
        case 27: return 10  // -
        case 24: return 11  // =
        default: return nil
        }
    }

    /// Resolve Settings tab navigation shortcuts `⌘1`…`⌘<maxCount>` to a
    /// 0-based tab index (`0..<maxCount`) across US, French AZERTY (unshifted
    /// top-row symbols `& é " ' ( § è ! ç`), German QWERTZ, Dvorak, Colemak,
    /// JIS, non-Latin IMEs (Cyrillic / Pinyin), and numeric keypads.
    ///
    /// Prefers an ASCII digit character (`"1"`…`"9"`) from `characters` or
    /// `charactersIgnoringModifiers` first, falling back to ANSI top-row digit
    /// keyCodes (`18, 19, 20, 21, 23, 22, 26, 28, 25`) and numpad digit
    /// keyCodes (`83…89, 91, 92`).
    public static func settingsTabIndex(
        characters: String?,
        charactersIgnoringModifiers: String?,
        keyCode: UInt16,
        maxCount: Int
    ) -> Int? {
        guard maxCount > 0 else { return nil }
        let index: Int?
        if let charIndex = asciiDigitTabIndex(characters)
            ?? asciiDigitTabIndex(charactersIgnoringModifiers) {
            index = charIndex
        } else {
            index = hardwareDigitTabIndex(forKeyCode: keyCode)
        }
        guard let index, index < maxCount else { return nil }
        return index
    }

    /// Zoom command resolved for the ALL honeycomb grid (`⌘+`/`⌘=`, `⌘-`, `⌘0`).
    public enum GridZoomAction: Equatable, Sendable {
        case zoomIn
        case zoomOut
        case reset
    }

    /// Resolve ALL honeycomb grid zoom shortcuts (`⌘+` / `⌘=` / `⌘-` / `⌘0`)
    /// across US, French AZERTY, German QWERTZ, Dvorak, Colemak, JIS, numpad,
    /// and non-Latin IMEs (Cyrillic / Pinyin).
    ///
    /// - Numpad keyCodes (`69` → `.zoomIn`, `78` → `.zoomOut` when `!hasShift`,
    ///   `82` → `.reset` when `!hasShift`) resolve directly.
    /// - Layout characters resolve next: `"+"` in either `characters` or
    ///   `charactersIgnoringModifiers` (any Shift state) → `.zoomIn`; unshifted
    ///   `"="` / `"-"` / `"0"` prefer non-empty `characters` (falling back to
    ///   `charactersIgnoringModifiers` only when `characters` is nil or empty)
    ///   so `Dvorak - QWERTY ⌘` `⌘]` / `⌘'` never misroute and German QWERTZ
    ///   `⌘⇧0` (`=`) never zooms or resets.
    /// - When the active layout produces non-ASCII or empty characters (such as
    ///   Cyrillic, Pinyin IME, or French AZERTY's unshifted `à` on keyCode `29`),
    ///   falls back to ANSI hardware keyCodes (`24` → `.zoomIn`, `27` → `.zoomOut`
    ///   when `!hasShift`, `29` → `.reset` when `!hasShift`).
    public static func gridZoomAction(
        characters: String?,
        charactersIgnoringModifiers: String?,
        keyCode: UInt16,
        hasShift: Bool
    ) -> GridZoomAction? {
        switch keyCode {
        case 69: return .zoomIn
        case 78: return hasShift ? nil : .zoomOut
        case 82: return hasShift ? nil : .reset
        default: break
        }

        if characters == "+" || charactersIgnoringModifiers == "+" {
            return .zoomIn
        }

        let primary = characters
        let effective = (primary?.isEmpty == false) ? primary : charactersIgnoringModifiers
        if !hasShift {
            switch effective {
            case "=": return .zoomIn
            case "-": return .zoomOut
            case "0": return .reset
            default: break
            }
        }

        let hasASCIIChars = effective.map { !$0.isEmpty && $0.allSatisfy(\.isASCII) } ?? false
        guard !hasASCIIChars else { return nil }

        switch keyCode {
        case 24:
            return .zoomIn
        case 27:
            return hasShift ? nil : .zoomOut
        case 29:
            return hasShift ? nil : .reset
        default:
            return nil
        }
    }

    private static func isConflictingProfileCycleCommandCharacter(_ chars: String) -> Bool {
        guard chars.unicodeScalars.count == 1,
              let scalar = chars.unicodeScalars.first else {
            return false
        }
        switch scalar.value {
        case 0x2F, // "/"
             0x3F, // "?"
             0x3D, // "="
             0x2D, // "-"
             0x30...0x39, // "0"..."9"
             0x41...0x5A, // "A"..."Z"
             0x61...0x7A: // "a"..."z"
            return true
        default:
            return false
        }
    }

    private static func asciiDigitTabIndex(_ chars: String?) -> Int? {
        guard let chars, chars.count == 1,
              let scalar = chars.unicodeScalars.first,
              scalar.value >= 0x31 && scalar.value <= 0x39 else {
            return nil
        }
        return Int(scalar.value - 0x31)
    }

    private static func hardwareDigitTabIndex(forKeyCode keyCode: UInt16) -> Int? {
        switch keyCode {
        case 18, 83: return 0  // 1 / KP1
        case 19, 84: return 1  // 2 / KP2
        case 20, 85: return 2  // 3 / KP3
        case 21, 86: return 3  // 4 / KP4
        case 23, 87: return 4  // 5 / KP5
        case 22, 88: return 5  // 6 / KP6
        case 26, 89: return 6  // 7 / KP7
        case 28, 91: return 7  // 8 / KP8
        case 25, 92: return 8  // 9 / KP9
        default: return nil
        }
    }

    private static func modeIndex(forCharacter chars: String?) -> Int? {
        switch chars {
        case "1": return 0
        case "2": return 1
        case "3": return 2
        default: return nil
        }
    }
}

/// Pure deterministic ordering for currently open regular Dock applications.
public enum RunningDockOrder {
    /// Trims and skips empty bundle IDs, keeps Finder first, sorts remaining
    /// entries by ascending `launchDate` (`nil` dates last) with lexicographical
    /// `bundleID` tie-break, and deduplicates repeated bundle IDs keeping each
    /// app's earliest launch date.
    public static func orderedBundleIDs(
        from entries: [(bundleID: String, launchDate: Date?)]
    ) -> [String] {
        var earliestByKey: [String: (bundleID: String, launchDate: Date?)] = [:]
        earliestByKey.reserveCapacity(entries.count)
        for entry in entries {
            let trimmed = entry.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let launchDate = entry.launchDate.flatMap {
                $0.timeIntervalSinceReferenceDate.isFinite ? $0 : nil
            }
            let dedupKey = trimmed.lowercased() == "com.apple.finder" ? "com.apple.finder" : trimmed
            if let existing = earliestByKey[dedupKey] {
                switch (existing.launchDate, launchDate) {
                case let (old?, new?):
                    if new < old {
                        earliestByKey[dedupKey] = (existing.bundleID, new)
                    }
                case (nil, let new?):
                    earliestByKey[dedupKey] = (existing.bundleID, new)
                default:
                    break
                }
            } else {
                earliestByKey[dedupKey] = (trimmed, launchDate)
            }
        }

        return earliestByKey.values
            .sorted { lhs, rhs in
                let lhsIsFinder = lhs.bundleID.lowercased() == "com.apple.finder"
                let rhsIsFinder = rhs.bundleID.lowercased() == "com.apple.finder"
                if lhsIsFinder != rhsIsFinder { return lhsIsFinder }

                switch (lhs.launchDate, rhs.launchDate) {
                case let (l?, r?) where l != r:
                    return l < r
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return lhs.bundleID < rhs.bundleID
                }
            }
            .map(\.bundleID)
    }
}
