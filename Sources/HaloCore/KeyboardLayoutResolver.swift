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
    /// `0`, `1`, `2`.
    ///
    /// Resolution order:
    /// 1. Prefer non-empty `characters` over `charactersIgnoringModifiers` (so
    ///    `Dvorak - QWERTY ⌘` Command-layer characters always win). If the
    ///    effective character is an ASCII digit (`"1"`…`"9"`), return `digit - 1`
    ///    when in `0...2`, or `nil` when out of range.
    /// 2. Numpad hardware keyCodes (`83` → `0`, `84` → `1`, `85` → `2`) resolve
    ///    directly even under non-ASCII IMEs.
    /// 3. Before falling back to ANSI top-row keyCodes (`18`, `19`, `20` for
    ///    French AZERTY unshifted `& é "`, Czech/Slovak unshifted `+ ě š`, and
    ///    Cyrillic/Pinyin/empty IMEs), reject conflicting ASCII command
    ///    characters (`[`, `]`, `/`, `?`, `=`, `-`, `+` on non-`18` keys, `0`,
    ///    out-of-range ASCII digits, and ASCII letters) so Programmer Dvorak
    ///    `⌘[` (keyCode `19`) and top-row `⌘/` / `⌘?` / `⌘-` / `⌘0` / letter
    ///    shortcuts are never hijacked while Czech/Slovak `⌘1` (`+` on
    ///    keyCode `18`) continues to resolve to mode `0`.
    public static func practiceModeIndex(
        characters: String?,
        charactersIgnoringModifiers: String?,
        keyCode: Int
    ) -> Int? {
        let effective = (characters?.isEmpty == false)
            ? characters
            : charactersIgnoringModifiers
        if let index = asciiDigitTabIndex(effective) {
            return index < 3 ? index : nil
        }
        switch keyCode {
        case 83: return 0
        case 84: return 1
        case 85: return 2
        default: break
        }
        if let effective, isConflictingTopRowDigitCommandCharacter(effective, keyCode: keyCode) {
            return nil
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
    /// top-row symbols `& é " ' ( § è ! ç`), Czech/Slovak accented top rows,
    /// German QWERTZ, Dvorak, Dvorak - QWERTY ⌘, Programmer Dvorak, Colemak,
    /// JIS, non-Latin IMEs (Cyrillic / Pinyin), and numeric keypads.
    ///
    /// Resolution order:
    /// 1. Prefer non-empty `characters` over `charactersIgnoringModifiers` (so
    ///    `Dvorak - QWERTY ⌘` Command-layer characters always win). If the
    ///    effective character is an ASCII digit (`"1"`…`"9"`), return `digit - 1`
    ///    when `< maxCount`, or `nil` when out of range.
    /// 2. Numpad digit keyCodes (`83…89, 91, 92`) resolve directly (bounded by
    ///    `maxCount`) even under non-ASCII IMEs.
    /// 3. Before falling back to ANSI top-row digit keyCodes (`18, 19, 20, 21,
    ///    23, 22, 26, 28, 25`), reject conflicting ASCII command characters
    ///    (`[`, `]`, `/`, `?`, `=`, `-`, `+` on non-`18` keys, `0`,
    ///    out-of-range ASCII digits, and ASCII letters) so Programmer Dvorak
    ///    `⌘[` (`19`), `⌘=` (`22`), `⌘+` (`25`), and top-row `⌘/` / `⌘?` /
    ///    `⌘-` / `⌘0` / letter shortcuts are never hijacked while Czech/Slovak
    ///    `⌘1` (`+` on keyCode `18`) continues to resolve to tab `0`.
    public static func settingsTabIndex(
        characters: String?,
        charactersIgnoringModifiers: String?,
        keyCode: UInt16,
        maxCount: Int
    ) -> Int? {
        guard maxCount > 0 else { return nil }
        let effective = (characters?.isEmpty == false)
            ? characters
            : charactersIgnoringModifiers
        if let charIndex = asciiDigitTabIndex(effective) {
            return charIndex < maxCount ? charIndex : nil
        }
        if let numpadIndex = numpadDigitTabIndex(forKeyCode: keyCode) {
            return numpadIndex < maxCount ? numpadIndex : nil
        }
        if let effective, isConflictingTopRowDigitCommandCharacter(effective, keyCode: Int(keyCode)) {
            return nil
        }
        guard let topRowIndex = topRowDigitTabIndex(forKeyCode: keyCode),
              topRowIndex < maxCount else {
            return nil
        }
        return topRowIndex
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
    /// - Layout characters resolve next: `"+"` in non-empty `characters` (any
    ///   Shift state) → `.zoomIn`, or `charactersIgnoringModifiers == "+"` when
    ///   `characters` is nil, empty, or `"="` (preserving US QWERTY `⌘⇧=` where
    ///   AppKit reports `"="` + `"+"`), or when `hasShift` is true on known
    ///   shifted-`+` base keys (Japanese JIS `⌘⇧;` on keyCode `41` and Swiss
    ///   German/French `⌘⇧1` on keyCode `18`), without overriding conflicting
    ///   Command-layer characters like `Dvorak - QWERTY ⌘` `⌘⇧]` (`"}"`) or
    ///   German QWERTZ `⌘⇧+` (`"*"`); shifted `"0"` (`hasShift &&
    ///   charactersIgnoringModifiers == "0"`) → `.reset` when `characters` is
    ///   nil, empty, `"0"`, or non-ASCII (supporting layouts like French/Belgian
    ///   AZERTY `⌘⇧à` and Czech/Slovak `⌘⇧é` where `0` lives on the Shift layer,
    ///   while keeping German QWERTZ `⌘⇧0` (`"="`) and US QWERTY `⌘⇧0` (`")"`)
    ///   unmatched); unshifted `"="` / `"-"` / `"0"` prefer non-empty
    ///   `characters` (falling back to `charactersIgnoringModifiers` only when
    ///   `characters` is nil or empty) so `Dvorak - QWERTY ⌘` `⌘]` / `⌘'` never
    ///   misroute and German QWERTZ `⌘⇧0` (`=`) never zooms or resets.
    /// - When `isShiftStripped` is true and `!hasShift` (a held `⇧`-inclusive
    ///   summon hotkey was stripped from effective modifiers, so AppKit's
    ///   `charactersIgnoringModifiers` still reflects the physical Shift layer),
    ///   resolves shifted zoom symbols (`+`, `_`, DE `*` on keyCode 30, JIS `=`
    ///   on keyCode 27, top-row `0` on keyCode 29) and Command-layer `characters`
    ///   without inverting DE/CH `⌘0` or JIS `⌘-` into `.zoomIn` or misrouting
    ///   French AZERTY `⌘)` (`°`), US `⌘8` (`*`), or `Dvorak - QWERTY ⌘` `⌘]`/`⌘'`.
    /// - When the active layout produces non-ASCII or empty characters (such as
    ///   Cyrillic, Pinyin IME, or French AZERTY's unshifted `à` on keyCode `29`),
    ///   falls back to ANSI hardware keyCodes (`24` → `.zoomIn`, `27` → `.zoomOut`
    ///   when `!hasShift`, `29` → `.reset` when `!hasShift`).
    public static func gridZoomAction(
        characters: String?,
        charactersIgnoringModifiers: String?,
        keyCode: UInt16,
        hasShift: Bool,
        isShiftStripped: Bool = false
    ) -> GridZoomAction? {
        switch keyCode {
        case 69: return .zoomIn
        case 78: return hasShift ? nil : .zoomOut
        case 82: return hasShift ? nil : .reset
        default: break
        }

        let primary = characters.flatMap { $0.isEmpty ? nil : $0 }

        if isShiftStripped && !hasShift {
            let normalizedCIM = charactersIgnoringModifiers.flatMap { $0.isEmpty ? nil : $0 }
            let primaryIsNonASCII = primary.map { !$0.allSatisfy(\.isASCII) } ?? false

            // French AZERTY `⌘)` (keyCode 27) produces non-ASCII `"°"` under held
            // Shift; reject before ANSI keyCode 27 fallback or `")"` checks.
            if keyCode == 27 && (normalizedCIM == "°" || primary == "°") {
                return nil
            }

            // Top-row `0` (keyCode 29) across layouts (US/Dvorak `")"`, DE/CH `"="`,
            // FR/Czech/JIS `"0"`, JIS `"~"`, IME non-ASCII/empty).
            if keyCode == 29 {
                let cimIsZeroKey = normalizedCIM.map {
                    $0 == ")" || $0 == "=" || $0 == "0" || $0 == "~" || !$0.allSatisfy(\.isASCII)
                } ?? true
                let primaryIsZeroKey = primary.map {
                    $0 == "0" || $0 == ")" || $0 == "=" || $0 == "~" || !$0.allSatisfy(\.isASCII)
                } ?? true
                if cimIsZeroKey && primaryIsZeroKey {
                    return .reset
                }
            }

            // Japanese JIS `⌘-` (keyCode 27) produces `"="` under held Shift.
            if keyCode == 27,
               normalizedCIM == "=",
               primary == nil || primary == "-" || primary == "=" || primaryIsNonASCII {
                return .zoomOut
            }

            // Shifted `"+"` (US/UK/FR/Dvorak/JIS/CH zoom-in) while protecting
            // `Dvorak - QWERTY ⌘` `⌘]` (`primary` `"}"` / `"]"`).
            if normalizedCIM == "+",
               primary == nil || primary == "+" || primary == "=" || primary == ";" || primary == "1" || primaryIsNonASCII {
                return .zoomIn
            }

            // German QWERTZ `⌘+` (keyCode 30) shifts to `"*"` without colliding
            // with US `⌘8` (keyCode 28) or French AZERTY `⌘$` (`primary == "$"`).
            if keyCode == 30,
               normalizedCIM == "*",
               primary == nil || primary == "*" || primary == "+" || primaryIsNonASCII {
                return .zoomIn
            }

            // Shifted `"_"` (US/UK/DE/CH/FR/Dvorak/Colemak `⌘-`) while protecting
            // `Dvorak - QWERTY ⌘` `⌘'` (`primary` `"\""` / `"'"`).
            if normalizedCIM == "_",
               primary == nil || primary == "_" || primary == "-" || primaryIsNonASCII {
                return .zoomOut
            }

            // Command-layer `primary` passthrough (e.g. `Dvorak - QWERTY ⌘` + `⇧F1`).
            if let primary {
                switch primary {
                case "+", "=":
                    return .zoomIn
                case "-", "_":
                    return .zoomOut
                case "0":
                    return .reset
                case ")":
                    if keyCode == 29 {
                        return .reset
                    }
                default:
                    break
                }
            }

            let primaryIsASCII = primary.map { $0.allSatisfy(\.isASCII) } ?? false
            let cimIsASCII = normalizedCIM.map { $0.allSatisfy(\.isASCII) } ?? false
            guard !primaryIsASCII && !cimIsASCII else { return nil }

            switch keyCode {
            case 24: return .zoomIn
            case 27: return .zoomOut
            case 29: return .reset
            default: return nil
            }
        }
        let isShiftedPlusBaseKey = hasShift
            && charactersIgnoringModifiers == "+"
            && ((primary == ";" && keyCode == 41) || (primary == "1" && keyCode == 18))
        if primary == "+"
            || ((primary == nil || primary == "=") && charactersIgnoringModifiers == "+")
            || isShiftedPlusBaseKey {
            return .zoomIn
        }
        if hasShift,
           charactersIgnoringModifiers == "0",
           primary.map({ $0 == "0" || !$0.allSatisfy(\.isASCII) }) ?? true {
            return .reset
        }

        let effective = primary ?? charactersIgnoringModifiers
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

    private static func isConflictingTopRowDigitCommandCharacter(_ chars: String, keyCode: Int) -> Bool {
        guard chars.unicodeScalars.count == 1,
              let scalar = chars.unicodeScalars.first else {
            return false
        }
        switch scalar.value {
        case 0x2B: // "+" (allow Czech/Slovak top-row ⌘1 on keyCode 18; block Programmer Dvorak ⌘+ on keyCode 25 and other non-18 keys)
            return keyCode != 18
        case 0x5B, // "["
             0x5D, // "]"
             0x2F, // "/"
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
        guard let chars, chars.unicodeScalars.count == 1,
              let scalar = chars.unicodeScalars.first,
              scalar.value >= 0x31 && scalar.value <= 0x39 else {
            return nil
        }
        return Int(scalar.value - 0x31)
    }

    private static func numpadDigitTabIndex(forKeyCode keyCode: UInt16) -> Int? {
        switch keyCode {
        case 83: return 0  // KP1
        case 84: return 1  // KP2
        case 85: return 2  // KP3
        case 86: return 3  // KP4
        case 87: return 4  // KP5
        case 88: return 5  // KP6
        case 89: return 6  // KP7
        case 91: return 7  // KP8
        case 92: return 8  // KP9
        default: return nil
        }
    }

    private static func topRowDigitTabIndex(forKeyCode keyCode: UInt16) -> Int? {
        switch keyCode {
        case 18: return 0  // 1
        case 19: return 1  // 2
        case 20: return 2  // 3
        case 21: return 3  // 4
        case 23: return 4  // 5
        case 22: return 5  // 6
        case 26: return 6  // 7
        case 28: return 7  // 8
        case 25: return 8  // 9
        default: return nil
        }
    }
}

/// Pure deterministic ordering for currently open regular Dock applications.
public enum RunningDockOrder {
    /// Trims and skips empty bundle IDs, keeps Finder first, sorts remaining
    /// entries by ascending `launchDate` (`nil` dates last) with lexicographical
    /// `bundleID` tie-break, and deduplicates repeated bundle IDs
    /// case-insensitively while preserving each app's first-seen canonical
    /// casing and earliest valid launch date.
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
            let dedupKey = trimmed.lowercased()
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
