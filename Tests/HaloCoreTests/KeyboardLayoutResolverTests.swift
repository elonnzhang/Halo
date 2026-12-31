import Foundation
import XCTest
@testable import HaloCore

final class KeyboardLayoutResolverTests: XCTestCase {
    // MARK: - commandShortcutLetter

    func test_commandShortcutLetter_usQwerty() {
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "l",
                charactersIgnoringModifiers: "l",
                keyCode: 37
            ),
            "l"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "P",
                charactersIgnoringModifiers: "P",
                keyCode: 35
            ),
            "p"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "r",
                charactersIgnoringModifiers: "r",
                keyCode: 15
            ),
            "r"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "q",
                charactersIgnoringModifiers: "q",
                keyCode: 12
            ),
            "q"
        )
    }

    func test_commandShortcutLetter_azertyNeverMisroutesCmdAAsCmdQ() {
        // On French AZERTY, hardware keyCode 12 is A (not Q), and Q lives on keyCode 0.
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "a",
                charactersIgnoringModifiers: "a",
                keyCode: 12
            ),
            "a"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "q",
                charactersIgnoringModifiers: "q",
                keyCode: 0
            ),
            "q"
        )
    }

    func test_commandShortcutLetter_dvorakAndDvorakQwertyCmd() {
        // Pure Dvorak: hardware keyCode 12 is apostrophe `'`, not Q.
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "'",
                charactersIgnoringModifiers: "'",
                keyCode: 12
            ),
            "'"
        )
        // Pure Dvorak: P is on hardware keyCode 15 (QWERTY R), L is on keyCode 35 (QWERTY P).
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "p",
                charactersIgnoringModifiers: "p",
                keyCode: 15
            ),
            "p"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "l",
                charactersIgnoringModifiers: "l",
                keyCode: 35
            ),
            "l"
        )
        // Dvorak - QWERTY ⌘: Command layer restores QWERTY `characters` while
        // `charactersIgnoringModifiers` still reflects Dvorak.
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "p",
                charactersIgnoringModifiers: "l",
                keyCode: 35
            ),
            "p"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "q",
                charactersIgnoringModifiers: "'",
                keyCode: 12
            ),
            "q"
        )
    }

    func test_commandShortcutLetter_colemakAndGermanQwertz() {
        // Colemak: P is keyCode 15, R is keyCode 1, L is keyCode 34.
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "p",
                charactersIgnoringModifiers: "p",
                keyCode: 15
            ),
            "p"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "r",
                charactersIgnoringModifiers: "r",
                keyCode: 1
            ),
            "r"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "l",
                charactersIgnoringModifiers: "l",
                keyCode: 34
            ),
            "l"
        )

        // German QWERTZ: Z/Y swapped, L/P/R/Q follow layout characters.
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "z",
                charactersIgnoringModifiers: "z",
                keyCode: 16
            ),
            "z"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "p",
                charactersIgnoringModifiers: "p",
                keyCode: 35
            ),
            "p"
        )
    }

    func test_commandShortcutLetter_cyrillicAndPinyinNonASCIIFallback() {
        // Cyrillic letters on ANSI physical L(37), P(35), R(15), Q(12) fall back to ANSI letters.
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "д",
                charactersIgnoringModifiers: "д",
                keyCode: 37
            ),
            "l"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "з",
                charactersIgnoringModifiers: "з",
                keyCode: 35
            ),
            "p"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "к",
                charactersIgnoringModifiers: "к",
                keyCode: 15
            ),
            "r"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "й",
                charactersIgnoringModifiers: "й",
                keyCode: 12
            ),
            "q"
        )
        // Non-ASCII on an unrelated keyCode returns nil.
        XCTAssertNil(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "ф",
                charactersIgnoringModifiers: "ф",
                keyCode: 0
            )
        )

        // Pinyin / empty characters fall back to `charactersIgnoringModifiers` if ASCII, else keyCode.
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "",
                charactersIgnoringModifiers: "p",
                keyCode: 15
            ),
            "p"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: nil,
                charactersIgnoringModifiers: nil,
                keyCode: 35
            ),
            "p"
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "，",
                charactersIgnoringModifiers: "，",
                keyCode: 15
            ),
            "r"
        )
        XCTAssertNil(
            KeyboardLayoutResolver.commandShortcutLetter(
                characters: "",
                charactersIgnoringModifiers: "",
                keyCode: 0
            )
        )
    }

    // MARK: - isShortcutsSheetCommand

    func test_isShortcutsSheetCommand_internationalMatrix() {
        // US ⌘/
        XCTAssertTrue(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "/",
                charactersIgnoringModifiers: "/",
                keyCode: 44,
                isPlainCommand: true,
                isCommandShift: false
            )
        )

        // US ⌘? (⌘⇧/) must NOT be hijacked — keep Help menu shortcut intact.
        XCTAssertFalse(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "?",
                charactersIgnoringModifiers: "?",
                keyCode: 44,
                isPlainCommand: false,
                isCommandShift: true
            )
        )

        // German ⌘⇧7 produces `/` in `charactersIgnoringModifiers`.
        XCTAssertTrue(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "/",
                charactersIgnoringModifiers: "/",
                keyCode: 26,
                isPlainCommand: false,
                isCommandShift: true
            )
        )

        // Swedish / Spanish ⌘⇧7 (even when `characters` is "7" with Command held).
        XCTAssertTrue(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "7",
                charactersIgnoringModifiers: "/",
                keyCode: 26,
                isPlainCommand: false,
                isCommandShift: true
            )
        )

        // French AZERTY ⌘⇧: (keyCode 47) produces `/` in `charactersIgnoringModifiers`.
        XCTAssertTrue(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "/",
                charactersIgnoringModifiers: "/",
                keyCode: 47,
                isPlainCommand: false,
                isCommandShift: true
            )
        )

        // Cyrillic / non-ASCII plain ⌘ + physical keyCode 44 falls back cleanly.
        XCTAssertTrue(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "ю",
                charactersIgnoringModifiers: "ю",
                keyCode: 44,
                isPlainCommand: true,
                isCommandShift: false
            )
        )
        // German plain ⌘- on physical keyCode 44 produces ASCII "-" and must NOT open shortcuts.
        XCTAssertFalse(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "-",
                charactersIgnoringModifiers: "-",
                keyCode: 44,
                isPlainCommand: true,
                isCommandShift: false
            )
        )

        // Dvorak - QWERTY ⌘: pressing ⌘[ sends characters "[" while
        // charactersIgnoringModifiers reflects Dvorak "/" on keyCode 33 — must NOT open shortcuts.
        XCTAssertFalse(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "[",
                charactersIgnoringModifiers: "/",
                keyCode: 33,
                isPlainCommand: true,
                isCommandShift: false
            )
        )

        // Dvorak - QWERTY ⌘: pressing ⌘/ sends characters "/" while
        // charactersIgnoringModifiers reflects Dvorak "z" on keyCode 44 — must open shortcuts.
        XCTAssertTrue(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "/",
                charactersIgnoringModifiers: "z",
                keyCode: 44,
                isPlainCommand: true,
                isCommandShift: false
            )
        )

        // Empty `characters` with plain ⌘ still falls back to `charactersIgnoringModifiers`
        // (using keyCode 33 so the non-ASCII keyCode 44 fallback cannot mask a regression).
        XCTAssertTrue(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "",
                charactersIgnoringModifiers: "/",
                keyCode: 33,
                isPlainCommand: true,
                isCommandShift: false
            )
        )

        // Non-command and ⌘⌥/ must return false.
        XCTAssertFalse(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "/",
                charactersIgnoringModifiers: "/",
                keyCode: 44,
                isPlainCommand: false,
                isCommandShift: false
            )
        )
        XCTAssertFalse(
            KeyboardLayoutResolver.isShortcutsSheetCommand(
                characters: "÷",
                charactersIgnoringModifiers: "/",
                keyCode: 44,
                isPlainCommand: false,
                isCommandShift: false
            )
        )
    }

    // MARK: - practiceModeIndex

    func test_practiceModeIndex_layoutAndKeyCodeFallback() {
        // US QWERTY
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "1", charactersIgnoringModifiers: "1", keyCode: 18),
            0
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "2", charactersIgnoringModifiers: "2", keyCode: 19),
            1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "3", charactersIgnoringModifiers: "3", keyCode: 20),
            2
        )

        // Layout character takes precedence over hardware keyCode (e.g. numpad or custom layout).
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "1", charactersIgnoringModifiers: "1", keyCode: 83),
            0
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "2", charactersIgnoringModifiers: "é", keyCode: 84),
            1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "", charactersIgnoringModifiers: "3", keyCode: 85),
            2
        )

        // French AZERTY unshifted top row (&, é, ") falls back to physical keyCodes 18/19/20.
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "&", charactersIgnoringModifiers: "&", keyCode: 18),
            0
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "é", charactersIgnoringModifiers: "é", keyCode: 19),
            1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "\"", charactersIgnoringModifiers: "\"", keyCode: 20),
            2
        )

        // Unmapped keys return nil.
        XCTAssertNil(
            KeyboardLayoutResolver.practiceModeIndex(characters: "4", charactersIgnoringModifiers: "4", keyCode: 21)
        )
        XCTAssertNil(
            KeyboardLayoutResolver.practiceModeIndex(characters: "a", charactersIgnoringModifiers: "a", keyCode: 0)
        )
    }

    func test_practiceModeIndex_programmerDvorakConflictingCommandsDvorakQwertyCmdAndNumpad() {
        // Programmer Dvorak `⌘[` on keyCode 19 must not switch Practice mode.
        XCTAssertNil(
            KeyboardLayoutResolver.practiceModeIndex(characters: "[", charactersIgnoringModifiers: "[", keyCode: 19)
        )

        // Conflicting top-row ASCII commands never fall back to ANSI top-row 18/19/20.
        for conflicting in ["[", "]", "/", "?", "=", "-", "0", "4", "9", "a", "p", "Z"] {
            for keyCode in [18, 19, 20] {
                XCTAssertNil(
                    KeyboardLayoutResolver.practiceModeIndex(
                        characters: conflicting,
                        charactersIgnoringModifiers: conflicting,
                        keyCode: keyCode
                    ),
                    "Conflicting ASCII '\(conflicting)' on keyCode \(keyCode) must return nil"
                )
            }
        }
        // "+" is blocked on non-18 top-row keys, while Czech/Slovak `⌘1` ("+" on keyCode 18) resolves to 0.
        for keyCode in [19, 20] {
            XCTAssertNil(
                KeyboardLayoutResolver.practiceModeIndex(
                    characters: "+",
                    charactersIgnoringModifiers: "+",
                    keyCode: keyCode
                ),
                "Conflicting ASCII '+' on keyCode \(keyCode) must return nil"
            )
        }
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "+", charactersIgnoringModifiers: "+", keyCode: 18),
            0
        )

        // Dvorak - QWERTY ⌘: non-empty `characters` always takes precedence over `charactersIgnoringModifiers`.
        XCTAssertNil(
            KeyboardLayoutResolver.practiceModeIndex(
                characters: "[",
                charactersIgnoringModifiers: "2",
                keyCode: 19
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.practiceModeIndex(
                characters: "/",
                charactersIgnoringModifiers: "1",
                keyCode: 18
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.practiceModeIndex(
                characters: "4",
                charactersIgnoringModifiers: "1",
                keyCode: 18
            )
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(
                characters: "2",
                charactersIgnoringModifiers: "[",
                keyCode: 19
            ),
            1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(
                characters: "1",
                charactersIgnoringModifiers: "&",
                keyCode: 18
            ),
            0
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(
                characters: "",
                charactersIgnoringModifiers: "2",
                keyCode: 19
            ),
            1
        )

        // Numpad hardware keyCodes 83/84/85 resolve directly even under non-ASCII/Pinyin/empty IMEs.
        for (keyCode, expected) in [(83, 0), (84, 1), (85, 2)] {
            XCTAssertEqual(
                KeyboardLayoutResolver.practiceModeIndex(characters: nil, charactersIgnoringModifiers: nil, keyCode: keyCode),
                expected
            )
            XCTAssertEqual(
                KeyboardLayoutResolver.practiceModeIndex(characters: "", charactersIgnoringModifiers: "", keyCode: keyCode),
                expected
            )
            XCTAssertEqual(
                KeyboardLayoutResolver.practiceModeIndex(characters: "１", charactersIgnoringModifiers: "１", keyCode: keyCode),
                expected
            )
        }
        // Out-of-range numpad keyCode 86 (KP4) stays nil.
        XCTAssertNil(
            KeyboardLayoutResolver.practiceModeIndex(characters: nil, charactersIgnoringModifiers: nil, keyCode: 86)
        )

        // Cyrillic / Pinyin / Czech accented top-row keys still fall back cleanly to 18/19/20.
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "１", charactersIgnoringModifiers: "１", keyCode: 18),
            0
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "ě", charactersIgnoringModifiers: "ě", keyCode: 19),
            1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: "š", charactersIgnoringModifiers: "š", keyCode: 20),
            2
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.practiceModeIndex(characters: nil, charactersIgnoringModifiers: nil, keyCode: 18),
            0
        )
    }

    // MARK: - profileCycleDelta

    func test_profileCycleDelta_usGermanFrenchAndCustomLayouts() {
        // US QWERTY `[` / `]`
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(charactersIgnoringModifiers: "[", keyCode: 33),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(charactersIgnoringModifiers: "]", keyCode: 30),
            1
        )

        // Dvorak: `[` is on keyCode 27 and `]` is on keyCode 24 — layout character wins.
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(charactersIgnoringModifiers: "[", keyCode: 27),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(charactersIgnoringModifiers: "]", keyCode: 24),
            1
        )

        // German QWERTZ: `ü` (keyCode 33) and `+` (keyCode 30).
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(charactersIgnoringModifiers: "ü", keyCode: 33),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(charactersIgnoringModifiers: "+", keyCode: 30),
            1
        )

        // French AZERTY: `^` (keyCode 33) and `$` (keyCode 30).
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(charactersIgnoringModifiers: "^", keyCode: 33),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(charactersIgnoringModifiers: "$", keyCode: 30),
            1
        )

        // Unmapped keys return nil.
        XCTAssertNil(
            KeyboardLayoutResolver.profileCycleDelta(charactersIgnoringModifiers: "a", keyCode: 0)
        )
        XCTAssertNil(
            KeyboardLayoutResolver.profileCycleDelta(charactersIgnoringModifiers: nil, keyCode: 99)
        )
    }

    func test_profileCycleDelta_dvorakQwertyCmdAndCharactersPreference() {
        // Dvorak - QWERTY ⌘: Command layer switches back to QWERTY `characters` while
        // `charactersIgnoringModifiers` still reflects Dvorak.
        // ⌘- (keyCode 27) and ⌘= (keyCode 24) must NOT be hijacked as profile cycle.
        XCTAssertNil(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "-",
                charactersIgnoringModifiers: "[",
                keyCode: 27
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "=",
                charactersIgnoringModifiers: "]",
                keyCode: 24
            )
        )
        // Dvorak - QWERTY ⌘: ⌘[ (keyCode 33) and ⌘] (keyCode 30) resolve to -1 / +1.
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "[",
                charactersIgnoringModifiers: "/",
                keyCode: 33
            ),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "]",
                charactersIgnoringModifiers: "=",
                keyCode: 30
            ),
            1
        )

        // Standard Dvorak: `[` on keyCode 27 and `]` on keyCode 24.
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "[",
                charactersIgnoringModifiers: "[",
                keyCode: 27
            ),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "]",
                charactersIgnoringModifiers: "]",
                keyCode: 24
            ),
            1
        )

        // Empty `characters` falls back to `charactersIgnoringModifiers`.
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "",
                charactersIgnoringModifiers: "[",
                keyCode: 27
            ),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "",
                charactersIgnoringModifiers: "]",
                keyCode: 24
            ),
            1
        )

        // German QWERTZ, French AZERTY, and non-ASCII layouts still fall back to hardware keyCodes 33 / 30.
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "ü",
                charactersIgnoringModifiers: "ü",
                keyCode: 33
            ),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "+",
                charactersIgnoringModifiers: "+",
                keyCode: 30
            ),
            1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "^",
                charactersIgnoringModifiers: "^",
                keyCode: 33
            ),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "$",
                charactersIgnoringModifiers: "$",
                keyCode: 30
            ),
            1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "х",
                charactersIgnoringModifiers: "х",
                keyCode: 33
            ),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "ъ",
                charactersIgnoringModifiers: "ъ",
                keyCode: 30
            ),
            1
        )
    }

    func test_profileCycleDelta_standardDvorakAndConflictingASCIICommandsNeverHijacked() {
        // Standard Dvorak maps physical keyCode 33 (`[`) to `/` and keyCode 30 (`]`) to `=`.
        // `⌘/` (Show Keyboard Shortcuts) and `⌘=` (Zoom In) must never be hijacked as profile cycle.
        XCTAssertNil(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "/",
                charactersIgnoringModifiers: "/",
                keyCode: 33
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "=",
                charactersIgnoringModifiers: "=",
                keyCode: 30
            )
        )
        // Also guard via charactersIgnoringModifiers when `characters` is nil/empty.
        XCTAssertNil(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: nil,
                charactersIgnoringModifiers: "/",
                keyCode: 33
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "",
                charactersIgnoringModifiers: "=",
                keyCode: 30
            )
        )

        // Other conflicting ASCII command characters (`?`, `-`, letters, digits) on keyCodes 33/30 return nil.
        for conflicting in ["?", "-", "a", "Z", "p", "0", "1", "9"] {
            XCTAssertNil(
                KeyboardLayoutResolver.profileCycleDelta(
                    characters: conflicting,
                    charactersIgnoringModifiers: conflicting,
                    keyCode: 33
                ),
                "Conflicting ASCII '\(conflicting)' on keyCode 33 must return nil"
            )
            XCTAssertNil(
                KeyboardLayoutResolver.profileCycleDelta(
                    characters: conflicting,
                    charactersIgnoringModifiers: conflicting,
                    keyCode: 30
                ),
                "Conflicting ASCII '\(conflicting)' on keyCode 30 must return nil"
            )
        }

        // Preserve European / international fallback behavior on keyCodes 33 / 30:
        // Spanish ISO (`` ` `` / `+`), Nordic (`å` / `¨`), and empty/nil IME characters.
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "`",
                charactersIgnoringModifiers: "`",
                keyCode: 33
            ),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "+",
                charactersIgnoringModifiers: "+",
                keyCode: 30
            ),
            1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "å",
                charactersIgnoringModifiers: "å",
                keyCode: 33
            ),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "¨",
                charactersIgnoringModifiers: "¨",
                keyCode: 30
            ),
            1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: "",
                charactersIgnoringModifiers: "",
                keyCode: 33
            ),
            -1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.profileCycleDelta(
                characters: nil,
                charactersIgnoringModifiers: nil,
                keyCode: 30
            ),
            1
        )
    }

    // MARK: - digitSlotIndex

    func test_digitSlotIndex_allTwelveSlotsAndInvalidKeyCodes() {
        let expected: [(Int, Int)] = [
            (18, 0),  // 1
            (19, 1),  // 2
            (20, 2),  // 3
            (21, 3),  // 4
            (23, 4),  // 5
            (22, 5),  // 6
            (26, 6),  // 7
            (28, 7),  // 8
            (25, 8),  // 9
            (29, 9),  // 0
            (27, 10), // -
            (24, 11), // =
        ]
        for (keyCode, slot) in expected {
            XCTAssertEqual(
                KeyboardLayoutResolver.digitSlotIndex(forKeyCode: keyCode),
                slot,
                "keyCode \(keyCode) should map to slot \(slot)"
            )
        }

        for invalid in [-1, 0, 12, 17, 30, 33, 36, 48, 53, 83, 999] {
            XCTAssertNil(
                KeyboardLayoutResolver.digitSlotIndex(forKeyCode: invalid),
                "keyCode \(invalid) should not map to a digit slot"
            )
        }
    }

    // MARK: - settingsTabIndex

    func test_settingsTabIndex_internationalMatrixAndBounds() {
        // US QWERTY / German QWERTZ / Dvorak / Colemak / JIS digits 1–7
        let ansiDigitCodes: [(String, UInt16, Int)] = [
            ("1", 18, 0),
            ("2", 19, 1),
            ("3", 20, 2),
            ("4", 21, 3),
            ("5", 23, 4),
            ("6", 22, 5),
            ("7", 26, 6),
        ]
        for (digit, code, expected) in ansiDigitCodes {
            XCTAssertEqual(
                KeyboardLayoutResolver.settingsTabIndex(
                    characters: digit,
                    charactersIgnoringModifiers: digit,
                    keyCode: code,
                    maxCount: 7
                ),
                expected
            )
        }

        // French AZERTY unshifted top row (& é " ' ( § è ! ç) falls back to ANSI digit keyCodes
        let azertyTopRow: [(String, UInt16, Int)] = [
            ("&", 18, 0),
            ("é", 19, 1),
            ("\"", 20, 2),
            ("'", 21, 3),
            ("(", 23, 4),
            ("§", 22, 5),
            ("è", 26, 6),
            ("!", 28, 7),
            ("ç", 25, 8),
        ]
        for (symbol, code, expected) in azertyTopRow {
            XCTAssertEqual(
                KeyboardLayoutResolver.settingsTabIndex(
                    characters: symbol,
                    charactersIgnoringModifiers: symbol,
                    keyCode: code,
                    maxCount: 9
                ),
                expected,
                "AZERTY '\(symbol)' (keyCode \(code)) should resolve to tab \(expected)"
            )
        }

        // Numpad digits (83..89, 91, 92) work both via ASCII digit and hardware keyCode fallback
        let numpadCodes: [(UInt16, Int)] = [
            (83, 0), (84, 1), (85, 2), (86, 3), (87, 4),
            (88, 5), (89, 6), (91, 7), (92, 8),
        ]
        for (code, expected) in numpadCodes {
            XCTAssertEqual(
                KeyboardLayoutResolver.settingsTabIndex(
                    characters: "\(expected + 1)",
                    charactersIgnoringModifiers: "\(expected + 1)",
                    keyCode: code,
                    maxCount: 9
                ),
                expected
            )
            XCTAssertEqual(
                KeyboardLayoutResolver.settingsTabIndex(
                    characters: nil,
                    charactersIgnoringModifiers: nil,
                    keyCode: code,
                    maxCount: 9
                ),
                expected
            )
        }

        // Cyrillic & Pinyin IME (non-ASCII / fullwidth / empty characters) fall back cleanly
        XCTAssertEqual(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "１",
                charactersIgnoringModifiers: "１",
                keyCode: 18,
                maxCount: 7
            ),
            0
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "",
                charactersIgnoringModifiers: nil,
                keyCode: 22,
                maxCount: 7
            ),
            5
        )
        // Character takes precedence over keyCode on custom remapped layouts
        XCTAssertEqual(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "3",
                charactersIgnoringModifiers: "3",
                keyCode: 18,
                maxCount: 7
            ),
            2
        )

        // Respects maxCount and rejects 0, out-of-range, and non-digit keys
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "8",
                charactersIgnoringModifiers: "8",
                keyCode: 28,
                maxCount: 7
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "0",
                charactersIgnoringModifiers: "0",
                keyCode: 29,
                maxCount: 9
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "1",
                charactersIgnoringModifiers: "1",
                keyCode: 18,
                maxCount: 0
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "a",
                charactersIgnoringModifiers: "a",
                keyCode: 0,
                maxCount: 7
            )
        )
    }

    func test_settingsTabIndex_programmerDvorakConflictingCommandsDvorakQwertyCmdAndIME() {
        // Programmer Dvorak top-row commands: ⌘[ (keyCode 19), ⌘= (keyCode 22), ⌘+ (keyCode 25)
        // must NOT hijack Settings tabs.
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "[",
                charactersIgnoringModifiers: "[",
                keyCode: 19,
                maxCount: 9
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "=",
                charactersIgnoringModifiers: "=",
                keyCode: 22,
                maxCount: 9
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "+",
                charactersIgnoringModifiers: "+",
                keyCode: 25,
                maxCount: 9
            )
        )

        // Conflicting ASCII commands across all ANSI top-row digit keyCodes return nil.
        let topRowCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        for conflicting in ["[", "]", "/", "?", "=", "-", "0", "8", "9", "a", "p", "Z"] {
            for code in topRowCodes {
                XCTAssertNil(
                    KeyboardLayoutResolver.settingsTabIndex(
                        characters: conflicting,
                        charactersIgnoringModifiers: conflicting,
                        keyCode: code,
                        maxCount: 7
                    ),
                    "Conflicting ASCII '\(conflicting)' on keyCode \(code) must return nil"
                )
            }
        }
        // "+" is blocked on all non-18 top-row keys (including Programmer Dvorak keyCode 25),
        // while Czech/Slovak `⌘1` ("+" on keyCode 18) resolves to tab 0.
        let nonKey18TopRowCodes: [UInt16] = [19, 20, 21, 23, 22, 26, 28, 25]
        for code in nonKey18TopRowCodes {
            XCTAssertNil(
                KeyboardLayoutResolver.settingsTabIndex(
                    characters: "+",
                    charactersIgnoringModifiers: "+",
                    keyCode: code,
                    maxCount: 9
                ),
                "Conflicting ASCII '+' on keyCode \(code) must return nil"
            )
        }

        // Dvorak - QWERTY ⌘: non-empty `characters` always wins over `charactersIgnoringModifiers`.
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "[",
                charactersIgnoringModifiers: "2",
                keyCode: 19,
                maxCount: 7
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "=",
                charactersIgnoringModifiers: "6",
                keyCode: 22,
                maxCount: 7
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "8",
                charactersIgnoringModifiers: "1",
                keyCode: 18,
                maxCount: 7
            )
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "2",
                charactersIgnoringModifiers: "[",
                keyCode: 19,
                maxCount: 7
            ),
            1
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "6",
                charactersIgnoringModifiers: "=",
                keyCode: 22,
                maxCount: 7
            ),
            5
        )
        // Empty/nil `characters` still falls back to `charactersIgnoringModifiers`, including conflict checks.
        XCTAssertEqual(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "",
                charactersIgnoringModifiers: "5",
                keyCode: 23,
                maxCount: 7
            ),
            4
        )
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: nil,
                charactersIgnoringModifiers: "/",
                keyCode: 19,
                maxCount: 7
            )
        )

        // Czech/Slovak unshifted top row (+ ě š č ř ž ý á í) falls back cleanly to top-row keyCodes.
        let czechAccentedTopRow: [(String, UInt16, Int)] = [
            ("+", 18, 0),
            ("ě", 19, 1),
            ("š", 20, 2),
            ("č", 21, 3),
            ("ř", 23, 4),
            ("ž", 22, 5),
            ("ý", 26, 6),
            ("á", 28, 7),
            ("í", 25, 8),
        ]
        for (symbol, code, expected) in czechAccentedTopRow {
            XCTAssertEqual(
                KeyboardLayoutResolver.settingsTabIndex(
                    characters: symbol,
                    charactersIgnoringModifiers: symbol,
                    keyCode: code,
                    maxCount: 9
                ),
                expected,
                "Czech/Slovak '\(symbol)' (keyCode \(code)) should resolve to tab \(expected)"
            )
        }

        // Numpad under non-ASCII/Pinyin IME resolves directly and respects maxCount.
        XCTAssertEqual(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "１",
                charactersIgnoringModifiers: "１",
                keyCode: 83,
                maxCount: 7
            ),
            0
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "７",
                charactersIgnoringModifiers: "７",
                keyCode: 89,
                maxCount: 7
            ),
            6
        )
        XCTAssertNil(
            KeyboardLayoutResolver.settingsTabIndex(
                characters: "８",
                charactersIgnoringModifiers: "８",
                keyCode: 91,
                maxCount: 7
            )
        )
    }

    // MARK: - gridZoomAction

    func test_gridZoomAction_usQwerty() {
        // ⌘= and ⌘+ (⌘⇧=) zoom in
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "=", charactersIgnoringModifiers: "=", keyCode: 24, hasShift: false),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "+", charactersIgnoringModifiers: "+", keyCode: 24, hasShift: true),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "=", charactersIgnoringModifiers: "+", keyCode: 24, hasShift: true),
            .zoomIn
        )
        // ⌘- zooms out; ⌘⇧- (_) does not
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "-", charactersIgnoringModifiers: "-", keyCode: 27, hasShift: false),
            .zoomOut
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "_", charactersIgnoringModifiers: "_", keyCode: 27, hasShift: true)
        )
        // ⌘0 resets; ⌘⇧0 ()) does not
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "0", charactersIgnoringModifiers: "0", keyCode: 29, hasShift: false),
            .reset
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: ")", charactersIgnoringModifiers: ")", keyCode: 29, hasShift: true)
        )
    }

    func test_gridZoomAction_germanQwertz() {
        // German QWERTZ: + is keyCode 30, - is keyCode 44, 0 is keyCode 29
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "+", charactersIgnoringModifiers: "+", keyCode: 30, hasShift: false),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "-", charactersIgnoringModifiers: "-", keyCode: 44, hasShift: false),
            .zoomOut
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "0", charactersIgnoringModifiers: "0", keyCode: 29, hasShift: false),
            .reset
        )
        // German ⌘⇧+ produces `*` (`charactersIgnoringModifiers: "+"`) and MUST NOT zoom in
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "*", charactersIgnoringModifiers: "+", keyCode: 30, hasShift: true)
        )
        // German ⌘⇧0 produces `=` and MUST NOT zoom in or reset
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "=", charactersIgnoringModifiers: "0", keyCode: 29, hasShift: true)
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "0", charactersIgnoringModifiers: "=", keyCode: 29, hasShift: true)
        )
    }

    func test_gridZoomAction_frenchAzerty() {
        // French AZERTY: = is keyCode 44 (Shift+= is +), - is keyCode 24, unshifted 0 key (29) is `à`
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "=", charactersIgnoringModifiers: "=", keyCode: 44, hasShift: false),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "+", charactersIgnoringModifiers: "+", keyCode: 44, hasShift: true),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "-", charactersIgnoringModifiers: "-", keyCode: 24, hasShift: false),
            .zoomOut
        )
        // Physical 0 key on AZERTY emits `à` unshifted — must still reset zoom!
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "à", charactersIgnoringModifiers: "à", keyCode: 29, hasShift: false),
            .reset
        )
        // AZERTY keyCode 27 is ASCII `)` and must NOT zoom out
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: ")", charactersIgnoringModifiers: ")", keyCode: 27, hasShift: false)
        )
    }

    func test_gridZoomAction_dvorakAndJis() {
        // Dvorak: =/+ is keyCode 30, - is keyCode 41, 0 is keyCode 29
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "=", charactersIgnoringModifiers: "=", keyCode: 30, hasShift: false),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "+", charactersIgnoringModifiers: "+", keyCode: 30, hasShift: true),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "-", charactersIgnoringModifiers: "-", keyCode: 41, hasShift: false),
            .zoomOut
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "0", charactersIgnoringModifiers: "0", keyCode: 29, hasShift: false),
            .reset
        )
        // Dvorak `[` (27) and `]` (24) are ASCII and must NOT trigger zoom
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "[", charactersIgnoringModifiers: "[", keyCode: 27, hasShift: false)
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "]", charactersIgnoringModifiers: "]", keyCode: 24, hasShift: false)
        )

        // Dvorak - QWERTY ⌘: Command layer restores QWERTY `characters` while
        // `charactersIgnoringModifiers` retains Dvorak. `⌘]` / `⌘⇧]` (keyCode 30)
        // and `⌘'` (keyCode 41) must NOT falsely zoom, while `⌘=` / `⌘⇧=` (keyCode 24)
        // and `⌘-` (keyCode 27) follow the QWERTY Command layer.
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "]", charactersIgnoringModifiers: "=", keyCode: 30, hasShift: false)
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "}", charactersIgnoringModifiers: "+", keyCode: 30, hasShift: true)
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "'", charactersIgnoringModifiers: "-", keyCode: 41, hasShift: false)
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "=", charactersIgnoringModifiers: "]", keyCode: 24, hasShift: false),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "+", charactersIgnoringModifiers: "}", keyCode: 24, hasShift: true),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "-", charactersIgnoringModifiers: "[", keyCode: 27, hasShift: false),
            .zoomOut
        )
        // Nil / empty `characters` still fall back to `charactersIgnoringModifiers: "+"`
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: nil, charactersIgnoringModifiers: "+", keyCode: 30, hasShift: true),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "", charactersIgnoringModifiers: "+", keyCode: 30, hasShift: true),
            .zoomIn
        )

        // JIS: + is Shift+; (keyCode 41), - is keyCode 27, 0 is keyCode 29
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "+", charactersIgnoringModifiers: "+", keyCode: 41, hasShift: true),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "-", charactersIgnoringModifiers: "-", keyCode: 27, hasShift: false),
            .zoomOut
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "0", charactersIgnoringModifiers: "0", keyCode: 29, hasShift: false),
            .reset
        )
    }

    func test_gridZoomAction_numpadCyrillicAndPinyinIME() {
        // Numpad always resolves regardless of characters
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "+", charactersIgnoringModifiers: "+", keyCode: 69, hasShift: false),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "-", charactersIgnoringModifiers: "-", keyCode: 78, hasShift: false),
            .zoomOut
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "0", charactersIgnoringModifiers: "0", keyCode: 82, hasShift: false),
            .reset
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: nil, charactersIgnoringModifiers: nil, keyCode: 69, hasShift: false),
            .zoomIn
        )
        // Shift + Numpad - / 0 must NOT trigger zoomOut or reset; Shift + Numpad + still zooms in.
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "+", charactersIgnoringModifiers: "+", keyCode: 69, hasShift: true),
            .zoomIn
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "-", charactersIgnoringModifiers: "-", keyCode: 78, hasShift: true)
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "0", charactersIgnoringModifiers: "0", keyCode: 82, hasShift: true)
        )

        // Cyrillic / Pinyin non-ASCII & fullwidth fallback to ANSI keyCodes 24/27/29
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "＝", charactersIgnoringModifiers: "＝", keyCode: 24, hasShift: false),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "＋", charactersIgnoringModifiers: "＋", keyCode: 24, hasShift: true),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "－", charactersIgnoringModifiers: "－", keyCode: 27, hasShift: false),
            .zoomOut
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "０", charactersIgnoringModifiers: "０", keyCode: 29, hasShift: false),
            .reset
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(characters: "", charactersIgnoringModifiers: "", keyCode: 24, hasShift: false),
            .zoomIn
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "－", charactersIgnoringModifiers: "－", keyCode: 27, hasShift: true)
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "０", charactersIgnoringModifiers: "０", keyCode: 29, hasShift: true)
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(characters: "ф", charactersIgnoringModifiers: "ф", keyCode: 0, hasShift: false)
        )
    }

    func test_gridZoomAction_shiftedDigitZeroResetOnInternationalLayoutsAndNegativeRegressions() {
        // French / Belgian AZERTY: `0` lives on Shift+`à` (keyCode 29).
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "à",
                charactersIgnoringModifiers: "0",
                keyCode: 29,
                hasShift: true
            ),
            .reset
        )

        // Czech / Slovak QWERTY/QWERTZ: `0` lives on Shift+`é` (keyCode 29).
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "é",
                charactersIgnoringModifiers: "0",
                keyCode: 29,
                hasShift: true
            ),
            .reset
        )

        // Shifted `0` when AppKit or Option-stripping reports "0", nil, or "" in `characters`.
        for chars: String? in ["0", nil, ""] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "0",
                    keyCode: 29,
                    hasShift: true
                ),
                .reset,
                "Expected shifted 0 reset for characters=\(String(describing: chars))"
            )
        }

        // Negative regressions:
        // 1. German QWERTZ `⌘⇧0` produces `=` and MUST NOT zoom or reset.
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "=",
                charactersIgnoringModifiers: "0",
                keyCode: 29,
                hasShift: true
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "0",
                charactersIgnoringModifiers: "=",
                keyCode: 29,
                hasShift: true
            )
        )

        // 2. US QWERTY `⌘⇧0` produces `)` and MUST NOT reset.
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: ")",
                charactersIgnoringModifiers: ")",
                keyCode: 29,
                hasShift: true
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: ")",
                charactersIgnoringModifiers: "0",
                keyCode: 29,
                hasShift: true
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "0",
                charactersIgnoringModifiers: ")",
                keyCode: 29,
                hasShift: true
            )
        )

        // 3. Numpad `⌘⇧KP0` (keyCode 82) MUST remain nil.
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "0",
                charactersIgnoringModifiers: "0",
                keyCode: 82,
                hasShift: true
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: nil,
                charactersIgnoringModifiers: "0",
                keyCode: 82,
                hasShift: true
            )
        )

        // 4. Fullwidth `⌘⇧０` (U+FF10) MUST remain nil.
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "０",
                charactersIgnoringModifiers: "０",
                keyCode: 29,
                hasShift: true
            )
        )
    }

    func test_gridZoomAction_shiftedPlusOnJapaneseJISAndSwissLayoutsAndNegativeGuards() {
        // Japanese JIS `⌘⇧;`: Command layer reports `characters: ";"` while
        // `charactersIgnoringModifiers` reports shifted `"+"` on keyCode 41.
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: ";",
                charactersIgnoringModifiers: "+",
                keyCode: 41,
                hasShift: true
            ),
            .zoomIn
        )

        // Swiss German / Swiss French `⌘⇧1`: Command layer reports `characters: "1"`
        // while `charactersIgnoringModifiers` reports shifted `"+"` on keyCode 18.
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "1",
                charactersIgnoringModifiers: "+",
                keyCode: 18,
                hasShift: true
            ),
            .zoomIn
        )

        // Negative: unshifted `⌘;` (keyCode 41) and `⌘1` (keyCode 18) must remain nil
        // even if `charactersIgnoringModifiers` is `"+"`.
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: ";",
                charactersIgnoringModifiers: ";",
                keyCode: 41,
                hasShift: false
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: ";",
                charactersIgnoringModifiers: "+",
                keyCode: 41,
                hasShift: false
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "1",
                charactersIgnoringModifiers: "1",
                keyCode: 18,
                hasShift: false
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "1",
                charactersIgnoringModifiers: "+",
                keyCode: 18,
                hasShift: false
            )
        )

        // Negative: wrong keyCode (30, or swapped 18/41) with `";"` / `"1"` must remain nil.
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: ";",
                charactersIgnoringModifiers: "+",
                keyCode: 30,
                hasShift: true
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "1",
                charactersIgnoringModifiers: "+",
                keyCode: 30,
                hasShift: true
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: ";",
                charactersIgnoringModifiers: "+",
                keyCode: 18,
                hasShift: true
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "1",
                charactersIgnoringModifiers: "+",
                keyCode: 41,
                hasShift: true
            )
        )

        // Negative: German QWERTZ `⌘⇧+` (`"*"`), Dvorak - QWERTY ⌘ `⌘⇧]` (`"}"`),
        // and macOS screenshot shortcuts `⌘⇧3` / `⌘⇧4` remain nil.
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "*",
                charactersIgnoringModifiers: "+",
                keyCode: 30,
                hasShift: true
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "}",
                charactersIgnoringModifiers: "+",
                keyCode: 30,
                hasShift: true
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "3",
                charactersIgnoringModifiers: "#",
                keyCode: 20,
                hasShift: true
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "4",
                charactersIgnoringModifiers: "$",
                keyCode: 21,
                hasShift: true
            )
        )
    }

    func test_gridZoomAction_shiftStrippedSummonHotkeyInternationalMatrix() {
        // 1. US / UK QWERTY under held ⇧-inclusive summon hotkey (both ⇧⌥Space nil chars and ⇧F1 shifted/unshifted chars).
        for chars: String? in [nil, "", "+", "="] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "+",
                    keyCode: 24,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .zoomIn,
                "US ⌘= with stripped shift failed for characters=\(String(describing: chars))"
            )
        }
        for chars: String? in [nil, "", "_", "-"] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "_",
                    keyCode: 27,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .zoomOut,
                "US ⌘- with stripped shift failed for characters=\(String(describing: chars))"
            )
        }
        for chars: String? in [nil, "", ")", "0"] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: ")",
                    keyCode: 29,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .reset,
                "US ⌘0 with stripped shift failed for characters=\(String(describing: chars))"
            )
        }
        // Negative US chords under stripped Shift must remain nil (including US ⌘8 `*` on keyCode 28).
        for (chars, cim, code): (String?, String, UInt16) in [
            (nil, "*", 28),
            ("*", "*", 28),
            ("8", "*", 28),
            (nil, "(", 25),
            (nil, "!", 18),
            ("3", "#", 20),
            ("4", "$", 21),
            ("}", "}", 30),
            ("\"", "\"", 39),
            ("A", "A", 0),
        ] {
            XCTAssertNil(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: cim,
                    keyCode: code,
                    hasShift: false,
                    isShiftStripped: true
                ),
                "US non-zoom keyCode \(code) cim '\(cim)' must remain nil"
            )
        }

        // 2. German QWERTZ: ⌘+ (keyCode 30, `*`), ⌘- (keyCode 44, `_`), ⌘0 (keyCode 29, `=`) -> .reset (NEVER .zoomIn!).
        for chars: String? in [nil, "*", "+"] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "*",
                    keyCode: 30,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .zoomIn
            )
        }
        for chars: String? in [nil, "_", "-"] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "_",
                    keyCode: 44,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .zoomOut
            )
        }
        for chars: String? in [nil, "=", "0"] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "=",
                    keyCode: 29,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .reset
            )
        }
        // Negative German chords: ⌘ß (keyCode 27, `?` / `ß`) and ⌘´ (keyCode 24, `` ` ``) must remain nil.
        for chars: String? in [nil, "?", "ß"] {
            XCTAssertNil(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "?",
                    keyCode: 27,
                    hasShift: false,
                    isShiftStripped: true
                )
            )
        }
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "`",
                charactersIgnoringModifiers: "`",
                keyCode: 24,
                hasShift: false,
                isShiftStripped: true
            )
        )

        // 3. Swiss German / Swiss French: ⌘+ (keyCode 18, `+`), ⌘- (keyCode 44, `_`), ⌘0 (keyCode 29, `=`).
        for chars: String? in [nil, "+", "1"] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "+",
                    keyCode: 18,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .zoomIn
            )
        }
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: nil,
                charactersIgnoringModifiers: "=",
                keyCode: 29,
                hasShift: false,
                isShiftStripped: true
            ),
            .reset
        )

        // 4. Japanese JIS: ⌘+ (keyCode 41, `+`), ⌘- (keyCode 27, `=`) -> .zoomOut (NEVER .zoomIn!), ⌘0 (keyCode 29).
        for chars: String? in [nil, "+", ";"] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "+",
                    keyCode: 41,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .zoomIn
            )
        }
        for chars: String? in [nil, "-", "="] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "=",
                    keyCode: 27,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .zoomOut
            )
        }
        for (chars, cim): (String?, String?) in [
            (nil, "0"), ("0", "0"), (nil, "~"), ("~", "~"), ("0", "~"), (nil, ""), (nil, nil),
        ] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: cim,
                    keyCode: 29,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .reset
            )
        }
        // Negative JIS: ⌘^ (keyCode 24, `~`) must NOT fall through to ANSI keyCode 24 `.zoomIn`.
        for chars: String? in [nil, "~", "^"] {
            XCTAssertNil(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "~",
                    keyCode: 24,
                    hasShift: false,
                    isShiftStripped: true
                )
            )
        }

        // 5. French AZERTY: ⌘= (44, `+`), ⌘- (24, `_`), ⌘0 (29, `0`/`à`), and ⌘) (27, `°`) -> nil!
        for chars: String? in [nil, "+", "="] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "+",
                    keyCode: 44,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .zoomIn
            )
        }
        for chars: String? in [nil, "_", "-"] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "_",
                    keyCode: 24,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .zoomOut
            )
        }
        for chars: String? in [nil, "0", "à"] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "0",
                    keyCode: 29,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .reset
            )
        }
        // French AZERTY `⌘)` on keyCode 27 emits non-ASCII `"°"` under held Shift -> MUST return nil!
        for chars: String? in [nil, "°", ")"] {
            XCTAssertNil(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "°",
                    keyCode: 27,
                    hasShift: false,
                    isShiftStripped: true
                ),
                "French AZERTY ⌘) (keyCode 27, °) must return nil for characters=\(String(describing: chars))"
            )
        }
        // French AZERTY `⌘$` (keyCode 30) with `primary: "$"` must not zoom in.
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "$",
                charactersIgnoringModifiers: "*",
                keyCode: 30,
                hasShift: false,
                isShiftStripped: true
            )
        )

        // Czech / Slovak `⌘0` (`é` / `0` on keyCode 29) resets; `⌘1` (`1` on keyCode 18) remains nil.
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "é",
                charactersIgnoringModifiers: "0",
                keyCode: 29,
                hasShift: false,
                isShiftStripped: true
            ),
            .reset
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: nil,
                charactersIgnoringModifiers: "1",
                keyCode: 18,
                hasShift: false,
                isShiftStripped: true
            )
        )

        // 6. Standard Dvorak: ⌘= (30, `+`), ⌘- (41, `_`), ⌘0 (29, `)`), and ⌘[ / ⌘] -> nil.
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: nil,
                charactersIgnoringModifiers: "+",
                keyCode: 30,
                hasShift: false,
                isShiftStripped: true
            ),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: nil,
                charactersIgnoringModifiers: "_",
                keyCode: 41,
                hasShift: false,
                isShiftStripped: true
            ),
            .zoomOut
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: nil,
                charactersIgnoringModifiers: ")",
                keyCode: 29,
                hasShift: false,
                isShiftStripped: true
            ),
            .reset
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: nil,
                charactersIgnoringModifiers: "{",
                keyCode: 27,
                hasShift: false,
                isShiftStripped: true
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: nil,
                charactersIgnoringModifiers: "}",
                keyCode: 24,
                hasShift: false,
                isShiftStripped: true
            )
        )

        // 7. Dvorak - QWERTY ⌘ (with ⇧F1 where `characters` is QWERTY Command layer):
        //    ⌘= (24) zooms in, ⌘- (27) zooms out, ⌘0 (29) resets; ⌘] (30, `"}"`/`"]"`) and ⌘' (41, `"\""`/`"'"`) -> nil!
        for chars in ["+", "="] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "}",
                    keyCode: 24,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .zoomIn
            )
        }
        for chars in ["-", "_"] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "{",
                    keyCode: 27,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .zoomOut
            )
        }
        for chars in ["0", ")"] {
            XCTAssertEqual(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: ")",
                    keyCode: 29,
                    hasShift: false,
                    isShiftStripped: true
                ),
                .reset
            )
        }
        for chars in ["}", "]"] {
            XCTAssertNil(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "+",
                    keyCode: 30,
                    hasShift: false,
                    isShiftStripped: true
                )
            )
        }
        for chars in ["\"", "'"] {
            XCTAssertNil(
                KeyboardLayoutResolver.gridZoomAction(
                    characters: chars,
                    charactersIgnoringModifiers: "_",
                    keyCode: 41,
                    hasShift: false,
                    isShiftStripped: true
                )
            )
        }

        // 8. Numpad under stripped Shift resolves directly.
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "+",
                charactersIgnoringModifiers: "+",
                keyCode: 69,
                hasShift: false,
                isShiftStripped: true
            ),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "-",
                charactersIgnoringModifiers: "-",
                keyCode: 78,
                hasShift: false,
                isShiftStripped: true
            ),
            .zoomOut
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "0",
                charactersIgnoringModifiers: "0",
                keyCode: 82,
                hasShift: false,
                isShiftStripped: true
            ),
            .reset
        )

        // 9. Pinyin & Cyrillic IME (non-ASCII / fullwidth / empty / hybrid) under stripped Shift.
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "＋",
                charactersIgnoringModifiers: "＋",
                keyCode: 24,
                hasShift: false,
                isShiftStripped: true
            ),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "＋",
                charactersIgnoringModifiers: "+",
                keyCode: 24,
                hasShift: false,
                isShiftStripped: true
            ),
            .zoomIn
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "—",
                charactersIgnoringModifiers: "—",
                keyCode: 27,
                hasShift: false,
                isShiftStripped: true
            ),
            .zoomOut
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "—",
                charactersIgnoringModifiers: "_",
                keyCode: 27,
                hasShift: false,
                isShiftStripped: true
            ),
            .zoomOut
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "）",
                charactersIgnoringModifiers: "）",
                keyCode: 29,
                hasShift: false,
                isShiftStripped: true
            ),
            .reset
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "",
                charactersIgnoringModifiers: "",
                keyCode: 27,
                hasShift: false,
                isShiftStripped: true
            ),
            .zoomOut
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "Ф",
                charactersIgnoringModifiers: "Ф",
                keyCode: 0,
                hasShift: false,
                isShiftStripped: true
            )
        )

        // 10. Default `isShiftStripped: false` remains completely unchanged.
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "_",
                charactersIgnoringModifiers: "_",
                keyCode: 27,
                hasShift: false
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: ")",
                charactersIgnoringModifiers: ")",
                keyCode: 29,
                hasShift: false
            )
        )
        XCTAssertNil(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "*",
                charactersIgnoringModifiers: "*",
                keyCode: 30,
                hasShift: false
            )
        )
        XCTAssertEqual(
            KeyboardLayoutResolver.gridZoomAction(
                characters: "=",
                charactersIgnoringModifiers: "=",
                keyCode: 24,
                hasShift: false
            ),
            .zoomIn
        )
    }

    // MARK: - RunningDockOrder

    func test_runningDockOrder_finderFirstLaunchDateAscendingNilLastTieBreakDedupAndBlankFiltering() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 2_000)
        let t2 = Date(timeIntervalSince1970: 3_000)

        let ordered = RunningDockOrder.orderedBundleIDs(from: [
            (bundleID: "", launchDate: t0),
            (bundleID: "   \n\t ", launchDate: t0),
            (bundleID: "com.zebra.app", launchDate: nil),
            (bundleID: "com.alpha.app", launchDate: nil),
            (bundleID: "com.dup.app", launchDate: t2),
            (bundleID: "com.tie.b", launchDate: t1),
            (bundleID: "com.tie.a", launchDate: t1),
            (bundleID: "com.apple.finder", launchDate: t2),
            (bundleID: "  com.dup.app  ", launchDate: t0),
            (bundleID: "com.dup.app", launchDate: nil),
        ])

        XCTAssertEqual(
            ordered,
            [
                "com.apple.finder",
                "com.dup.app",
                "com.tie.a",
                "com.tie.b",
                "com.alpha.app",
                "com.zebra.app",
            ]
        )
    }

    func test_runningDockOrder_finderPinnedFirstEvenWithNilDateAndCaseInsensitive() {
        let t0 = Date(timeIntervalSince1970: 500)
        let ordered = RunningDockOrder.orderedBundleIDs(from: [
            (bundleID: "com.apple.Safari", launchDate: t0),
            (bundleID: "com.apple.Finder", launchDate: nil),
        ])
        XCTAssertEqual(ordered, ["com.apple.Finder", "com.apple.Safari"])
    }

    func test_runningDockOrder_duplicateWithNilThenDatedKeepsDated() {
        let t0 = Date(timeIntervalSince1970: 100)
        let t1 = Date(timeIntervalSince1970: 200)
        let ordered = RunningDockOrder.orderedBundleIDs(from: [
            (bundleID: "com.example.early", launchDate: nil),
            (bundleID: "com.example.mid", launchDate: t1),
            (bundleID: "com.example.early", launchDate: t0),
        ])
        XCTAssertEqual(ordered, ["com.example.early", "com.example.mid"])
    }

    func test_runningDockOrder_sanitizesNonFiniteDatesAndDeduplicatesFinderCaseInsensitively() {
        let valid = Date(timeIntervalSince1970: 1_000)
        let nanDate = Date(timeIntervalSinceReferenceDate: .nan)
        let negInfDate = Date(timeIntervalSinceReferenceDate: -.infinity)
        let posInfDate = Date(timeIntervalSinceReferenceDate: .infinity)

        let ordered = RunningDockOrder.orderedBundleIDs(from: [
            (bundleID: "com.example.negInf", launchDate: negInfDate),
            (bundleID: "com.example.nanThenValid", launchDate: nanDate),
            (bundleID: "com.example.nanThenValid", launchDate: valid),
            (bundleID: "com.example.posInf", launchDate: posInfDate),
            (bundleID: "com.apple.Finder", launchDate: nil),
            (bundleID: "com.apple.finder", launchDate: valid),
        ])
        XCTAssertEqual(
            ordered,
            [
                "com.apple.Finder",
                "com.example.nanThenValid",
                "com.example.negInf",
                "com.example.posInf",
            ]
        )
    }

    func test_runningDockOrder_emptyInputReturnsEmpty() {
        XCTAssertEqual(RunningDockOrder.orderedBundleIDs(from: []), [])
    }
}
