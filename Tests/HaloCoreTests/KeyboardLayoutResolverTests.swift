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
