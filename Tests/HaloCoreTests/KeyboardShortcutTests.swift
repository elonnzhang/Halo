import XCTest
@testable import HaloCore

final class KeyboardShortcutTests: XCTestCase {
    // MARK: - parse & displaySymbols

    func test_parse_englishTokensAndCanonicalDisplay() {
        let shortcut = KeyboardShortcut.parse("cmd+shift+n")
        XCTAssertEqual(shortcut, KeyboardShortcut(keyCode: 45, modifierMask: 0x100000 | 0x020000))
        XCTAssertEqual(shortcut?.displaySymbols, "⇧⌘N")

        let altOrder = KeyboardShortcut.parse("control-alt-shift-command-f5")
        XCTAssertEqual(altOrder?.keyCode, 96)
        XCTAssertEqual(altOrder?.displaySymbols, "⌃⌥⇧⌘F5")

        let spaceSeparated = KeyboardShortcut.parse("  opt space  ")
        XCTAssertEqual(spaceSeparated?.keyCode, 49)
        XCTAssertEqual(spaceSeparated?.displaySymbols, "⌥Space")
    }

    func test_parse_symbolModifiersAndMixedForms() {
        let symbols = KeyboardShortcut.parse("⌃⌥F")
        XCTAssertEqual(symbols, KeyboardShortcut(keyCode: 3, modifierMask: 0x040000 | 0x080000))
        XCTAssertEqual(symbols?.displaySymbols, "⌃⌥F")

        let mixed = KeyboardShortcut.parse("cmd+⇧+n")
        XCTAssertEqual(mixed, KeyboardShortcut.parse("⇧⌘N"))
        XCTAssertEqual(mixed?.displaySymbols, "⇧⌘N")

        let packedAndMixed = KeyboardShortcut.parse("⌘+opt+enter")
        XCTAssertEqual(packedAndMixed?.keyCode, 36)
        XCTAssertEqual(packedAndMixed?.displaySymbols, "⌥⌘↩")
    }

    func test_parse_mixedWordAndPackedSymbolModifiers() {
        let cmd: UInt64 = 0x100000
        let shift: UInt64 = 0x020000
        let opt: UInt64 = 0x080000
        let ctrl: UInt64 = 0x040000

        let validCases: [(String, UInt16, UInt64, String)] = [
            ("cmd+⇧n", 45, cmd | shift, "⇧⌘N"),
            ("ctrl+⌥f", 3, ctrl | opt, "⌃⌥F"),
            ("cmd+⇧⌥n", 45, cmd | shift | opt, "⌥⇧⌘N"),
            ("cmd+⇧⌥+n", 45, cmd | shift | opt, "⌥⇧⌘N"),
            ("opt+⌘space", 49, opt | cmd, "⌥⌘Space"),
            ("⌘+⇧n", 45, cmd | shift, "⇧⌘N"),
            ("cmd+⇧↩", 36, cmd | shift, "⇧⌘↩"),
            ("cmd+⇧Page Up", 116, cmd | shift, "⇧⌘Page Up"),
            ("cmd+⇧opt+n", 45, cmd | shift | opt, "⌥⇧⌘N"),
            ("cmd+⇧-", 27, cmd | shift, "⇧⌘-"),
            ("ctrl+⇧⌥-", 27, ctrl | shift | opt, "⌃⌥⇧-"),
            ("cmd+⇧+-", 27, cmd | shift, "⇧⌘-"),
            ("cmd+⇧ -", 27, cmd | shift, "⇧⌘-"),
            ("cmd+⇧--", 27, cmd | shift, "⇧⌘-"),
        ]
        for (input, expectedCode, expectedMask, expectedDisplay) in validCases {
            let parsed = KeyboardShortcut.parse(input)
            XCTAssertEqual(
                parsed,
                KeyboardShortcut(keyCode: expectedCode, modifierMask: expectedMask),
                "Failed to parse \(input.debugDescription)"
            )
            XCTAssertEqual(parsed?.displaySymbols, expectedDisplay, input)
        }

        let invalidCases = [
            "cmd+⇧",
            "cmd+⇧⌥",
            "cmd+a⇧",
            "cmd+⇧+",
            "cmd+⇧++n",
            "cmd+⇧---",
        ]
        for invalid in invalidCases {
            XCTAssertNil(
                KeyboardShortcut.parse(invalid),
                "Expected nil for \(invalid.debugDescription)"
            )
        }

        let existing = [
            HaloAction(label: "New Private Window", kind: .keyboardShortcut, payload: "cmd+shift+n"),
        ]
        XCTAssertEqual(
            KeyboardShortcut.duplicateActionName(
                forShortcutPayload: "cmd+⇧n",
                excluding: nil,
                in: existing
            ),
            "New Private Window"
        )
    }

    func test_parse_namedKeysAndFunctionKeys() {
        let cases: [(String, UInt16, String)] = [
            ("cmd+space", 49, "⌘Space"),
            ("return", 36, "↩"),
            ("ctrl+tab", 48, "⌃⇥"),
            ("esc", 53, "⎋"),
            ("cmd+backspace", 51, "⌘⌫"),
            ("forwarddelete", 117, "⌦"),
            ("opt+left", 123, "⌥←"),
            ("opt+→", 124, "⌥→"),
            ("shift+down", 125, "⇧↓"),
            ("cmd+↑", 126, "⌘↑"),
            ("f1", 122, "F1"),
            ("shift+f12", 111, "⇧F12"),
            ("cmd+0", 29, "⌘0"),
        ]
        for (input, expectedCode, expectedDisplay) in cases {
            let parsed = KeyboardShortcut.parse(input)
            XCTAssertEqual(parsed?.keyCode, expectedCode, input)
            XCTAssertEqual(parsed?.displaySymbols, expectedDisplay, input)
        }

        // Unknown keyCode falls back to diagnosable `[kc:NN]` glyph.
        XCTAssertEqual(KeyboardShortcut(keyCode: 999, modifierMask: 0x100000).displaySymbols, "⌘[kc:999]")
    }

    func test_displaySymbols_ansiPunctuationNavigationF13ToF20AndUnknown() {
        // All 11 ANSI punctuation keys parse and render cleanly instead of `[kc:NN]`.
        let punctuationCases: [(String, UInt16, String)] = [
            ("cmd+minus", 27, "⌘-"),
            ("cmd+equal", 24, "⌘="),
            ("cmd+leftbracket", 33, "⌘["),
            ("cmd+rightbracket", 30, "⌘]"),
            ("cmd+backslash", 42, "⌘\\"),
            ("cmd+semicolon", 41, "⌘;"),
            ("cmd+quote", 39, "⌘'"),
            ("cmd+comma", 43, "⌘,"),
            ("cmd+period", 47, "⌘."),
            ("cmd+dot", 47, "⌘."),
            ("cmd+slash", 44, "⌘/"),
            ("cmd+grave", 50, "⌘`"),
        ]
        for (input, expectedCode, expectedDisplay) in punctuationCases {
            let parsed = KeyboardShortcut.parse(input)
            XCTAssertEqual(parsed?.keyCode, expectedCode, input)
            XCTAssertEqual(parsed?.displaySymbols, expectedDisplay, input)
        }

        // Navigation keys.
        let navCases: [(UInt16, String)] = [
            (115, "⌘Home"),
            (119, "⌘End"),
            (116, "⌘Page Up"),
            (121, "⌘Page Down"),
        ]
        for (code, expectedDisplay) in navCases {
            XCTAssertEqual(
                KeyboardShortcut(keyCode: code, modifierMask: 0x100000).displaySymbols,
                expectedDisplay,
                "keyCode \(code)"
            )
        }

        // Extended function keys F13–F20.
        let extendedFunctionKeys: [(UInt16, String)] = [
            (105, "⌘F13"), (107, "⌘F14"), (113, "⌘F15"), (106, "⌘F16"),
            (64, "⌘F17"),  (79, "⌘F18"),  (80, "⌘F19"),  (90, "⌘F20"),
        ]
        for (code, expectedDisplay) in extendedFunctionKeys {
            XCTAssertEqual(
                KeyboardShortcut(keyCode: code, modifierMask: 0x100000).displaySymbols,
                expectedDisplay,
                "keyCode \(code)"
            )
        }

        // Compact symbol overrides stay intact, and unmapped keyCodes stay backward-compatible.
        let compactOverrides: [(UInt16, String)] = [
            (36, "⌘↩"), (48, "⌘⇥"), (53, "⌘⎋"), (51, "⌘⌫"), (117, "⌘⌦"),
        ]
        for (code, expectedDisplay) in compactOverrides {
            XCTAssertEqual(
                KeyboardShortcut(keyCode: code, modifierMask: 0x100000).displaySymbols,
                expectedDisplay,
                "keyCode \(code)"
            )
        }
        XCTAssertEqual(
            KeyboardShortcut(keyCode: 999, modifierMask: 0x100000).displaySymbols,
            "⌘[kc:999]"
        )
    }

    func test_parse_literalANSIPunctuationAndMinusVariants() {
        let cmd: UInt64 = 0x100000
        let shift: UInt64 = 0x020000
        let ctrl: UInt64 = 0x040000

        let literalCases: [(String, UInt16, UInt64, String)] = [
            ("cmd+-", 27, cmd, "⌘-"),
            ("⌘-", 27, cmd, "⌘-"),
            ("cmd -", 27, cmd, "⌘-"),
            ("cmd + -", 27, cmd, "⌘-"),
            ("cmd--", 27, cmd, "⌘-"),
            ("⌘⇧-", 27, cmd | shift, "⇧⌘-"),
            ("ctrl+shift+-", 27, ctrl | shift, "⌃⇧-"),
            ("ctrl-shift--", 27, ctrl | shift, "⌃⇧-"),
            ("⌘+-", 27, cmd, "⌘-"),
            ("⌘ -", 27, cmd, "⌘-"),
            ("⌘--", 27, cmd, "⌘-"),
            ("cmd+=", 24, cmd, "⌘="),
            ("cmd+[", 33, cmd, "⌘["),
            ("cmd+]", 30, cmd, "⌘]"),
            ("cmd+/", 44, cmd, "⌘/"),
            ("cmd+\\", 42, cmd, "⌘\\"),
            ("cmd+,", 43, cmd, "⌘,"),
            ("cmd+.", 47, cmd, "⌘."),
            ("cmd+;", 41, cmd, "⌘;"),
            ("cmd+'", 39, cmd, "⌘'"),
            ("cmd+`", 50, cmd, "⌘`"),
        ]

        for (input, expectedCode, expectedMask, expectedDisplay) in literalCases {
            let parsed = KeyboardShortcut.parse(input)
            XCTAssertEqual(
                parsed,
                KeyboardShortcut(keyCode: expectedCode, modifierMask: expectedMask),
                "Failed to parse \(input.debugDescription)"
            )
            XCTAssertEqual(parsed?.displaySymbols, expectedDisplay, input)
        }
    }

    func test_parse_navigationCompactSymbolsAndExtendedFunctionKeys() {
        let cmd: UInt64 = 0x100000
        let cases: [(String, UInt16, String)] = [
            ("cmd+home", 115, "⌘Home"),
            ("cmd+↖", 115, "⌘Home"),
            ("cmd+end", 119, "⌘End"),
            ("cmd+↘", 119, "⌘End"),
            ("cmd+pageup", 116, "⌘Page Up"),
            ("cmd+pgup", 116, "⌘Page Up"),
            ("cmd+page up", 116, "⌘Page Up"),
            ("cmd+⇞", 116, "⌘Page Up"),
            ("cmd+pagedown", 121, "⌘Page Down"),
            ("cmd+pgdn", 121, "⌘Page Down"),
            ("cmd+page down", 121, "⌘Page Down"),
            ("cmd+⇟", 121, "⌘Page Down"),
            ("cmd+forwarddelete", 117, "⌘⌦"),
            ("cmd+fwddelete", 117, "⌘⌦"),
            ("cmd+forward delete", 117, "⌘⌦"),
            ("cmd+⌦", 117, "⌘⌦"),
            ("cmd+↩", 36, "⌘↩"),
            ("cmd+⇥", 48, "⌘⇥"),
            ("cmd+⎋", 53, "⌘⎋"),
            ("cmd+⌫", 51, "⌘⌫"),
            ("cmd+f13", 105, "⌘F13"),
            ("cmd+f14", 107, "⌘F14"),
            ("cmd+f15", 113, "⌘F15"),
            ("cmd+f16", 106, "⌘F16"),
            ("cmd+f17", 64, "⌘F17"),
            ("cmd+f18", 79, "⌘F18"),
            ("cmd+f19", 80, "⌘F19"),
            ("cmd+f20", 90, "⌘F20"),
        ]
        for (input, expectedCode, expectedDisplay) in cases {
            let parsed = KeyboardShortcut.parse(input)
            XCTAssertEqual(
                parsed,
                KeyboardShortcut(keyCode: expectedCode, modifierMask: cmd),
                "Failed to parse \(input.debugDescription)"
            )
            XCTAssertEqual(parsed?.displaySymbols, expectedDisplay, input)
        }
    }

    func test_displaySymbols_roundTripsEverySupportedKeyCode() {
        let supportedKeyCodes: [UInt16] = (0...127).filter { code in
            KeyboardShortcut.displayKeyName(for: UInt32(code)) != "key:\(code)"
        }
        // 26 letters + 10 digits + 6 special + 4 arrows + 4 nav + 11 punctuation + 20 F-keys
        // + 18 numeric keypad + ISO § + Help = 101
        XCTAssertEqual(supportedKeyCodes.count, 101)

        let modifierMasks: [UInt64] = [
            0x100000,                       // ⌘
            0x020000 | 0x100000,            // ⇧⌘
            0x040000 | 0x080000 | 0x100000, // ⌃⌥⌘
        ]

        for mask in modifierMasks {
            for code in supportedKeyCodes {
                let original = KeyboardShortcut(keyCode: code, modifierMask: mask)
                let rendered = original.displaySymbols
                let reparsed = KeyboardShortcut.parse(rendered)
                XCTAssertEqual(
                    reparsed,
                    original,
                    "Round-trip failed for keyCode \(code) (\(rendered.debugDescription))"
                )
            }
        }
    }

    func test_parse_invalidInputsReturnNil() {
        let invalidInputs = [
            "",
            "   ",
            "\n",
            "cmd",
            "⌘⇧",
            "cmd+unknownkey",
            "cmd+a+b",
            "+++",
            "---",
            "-",
            "+",
            "cmd+",
            "cmd++",
            "⌘+",
            "⌘++",
            "cmd-",
            "cmd---",
            "⌘---",
            "cmd+a-",
            "cmd+a+",
            "cmd+a -",
            "cmd++n",
            "cmd--n",
            "-cmd",
            "-a",
            "+a",
        ]
        for invalid in invalidInputs {
            XCTAssertNil(KeyboardShortcut.parse(invalid), "Expected nil for \(invalid.debugDescription)")
        }
    }

    // MARK: - isValidSummonKeyCode & isAcceptableSummonHotkey

    func test_isValidSummonKeyCode_validatesRangeAndRejectsModifierVirtualKeyCodes() {
        for validCode: UInt32 in [0, 49, 53, 64, 127] {
            XCTAssertTrue(
                KeyboardShortcut.isValidSummonKeyCode(validCode),
                "Expected keyCode \(validCode) to be valid"
            )
        }

        for modifierCode: UInt32 in 54...63 {
            XCTAssertFalse(
                KeyboardShortcut.isValidSummonKeyCode(modifierCode),
                "Modifier virtual keyCode \(modifierCode) must be rejected"
            )
        }

        for outOfRangeCode: UInt32 in [128, 129, 255, UInt32(UInt16.max), UInt32(UInt16.max) + 1, UInt32.max] {
            XCTAssertFalse(
                KeyboardShortcut.isValidSummonKeyCode(outOfRangeCode),
                "Out-of-range keyCode \(outOfRangeCode) must be rejected"
            )
        }
    }

    func test_isAcceptableSummonHotkey_rejectsBareKeys() {
        let sampleKeyCodes: [UInt16] = [
            0,   // A
            18,  // 1
            44,  // /
            49,  // Space
            48,  // Tab
            36,  // Return
            53,  // Escape
            122, // F1
            111, // F12
            90,  // F20
        ]
        for code in sampleKeyCodes {
            XCTAssertFalse(
                KeyboardShortcut.isAcceptableSummonHotkey(keyCode: code, modifiers: []),
                "Bare keyCode \(code) must be rejected"
            )
        }
    }

    func test_isAcceptableSummonHotkey_rejectsShiftOnlyNonFunctionKeys() {
        let nonFunctionKeyCodes: [UInt16] = [
            // Letters
            0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46,
            45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
            // Digits
            18, 19, 20, 21, 23, 22, 26, 28, 25, 29,
            // Punctuation
            27, 24, 33, 30, 42, 41, 39, 43, 47, 44, 50,
            // Special, arrows, navigation
            49, 48, 36, 53, 51, 117, 123, 124, 125, 126, 115, 119, 116, 121,
        ]
        for code in nonFunctionKeyCodes {
            XCTAssertFalse(
                KeyboardShortcut.isAcceptableSummonHotkey(keyCode: code, modifiers: [.shift]),
                "Shift-only keyCode \(code) must be rejected"
            )
        }
    }

    func test_isAcceptableSummonHotkey_allowsShiftOnlyFunctionKeysF1ThroughF20() {
        let functionKeyCodes: [UInt16] = [
            122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
            103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
        ]
        XCTAssertEqual(functionKeyCodes.count, 20)
        for code in functionKeyCodes {
            XCTAssertTrue(
                KeyboardShortcut.isAcceptableSummonHotkey(keyCode: code, modifiers: [.shift]),
                "Shift-only function keyCode \(code) should be allowed"
            )
        }
    }

    func test_isAcceptableSummonHotkey_allowsCommandOptionControlChordsWithAndWithoutShift() {
        let validModifierCombos: [HotkeyModifiers] = [
            [.command],
            [.option],
            [.control],
            [.command, .shift],
            [.option, .shift],
            [.control, .shift],
            [.command, .option],
            [.command, .option, .shift],
            [.command, .option, .control, .shift],
        ]
        let sampleKeyCodes: [UInt16] = [0, 18, 44, 49, 48, 36, 53, 123, 122, 90]
        for mods in validModifierCombos {
            for code in sampleKeyCodes {
                XCTAssertTrue(
                    KeyboardShortcut.isAcceptableSummonHotkey(keyCode: code, modifiers: mods),
                    "Expected keyCode \(code) with modifiers \(mods) to be accepted"
                )
            }
        }
    }

    func test_isAcceptableSummonHotkey_rejectsOutOfRangeKeyCodes() {
        let outOfRangeKeyCodes: [UInt16] = [128, 129, 200, 255, UInt16.max]
        let modifierSets: [HotkeyModifiers] = [
            [.command],
            [.option],
            [.control],
            [.command, .option],
            [.shift],
        ]
        for mods in modifierSets {
            for code in outOfRangeKeyCodes {
                XCTAssertFalse(
                    KeyboardShortcut.isAcceptableSummonHotkey(keyCode: code, modifiers: mods),
                    "Out-of-range keyCode \(code) with modifiers \(mods) must be rejected"
                )
            }
        }
    }

    func test_isAcceptableSummonHotkey_rejectsModifierVirtualKeyCodes() {
        let modifierKeyCodes: [UInt16] = Array(54...63)
        let modifierSets: [HotkeyModifiers] = [
            [.command],
            [.option],
            [.control],
            [.command, .option],
            [.shift],
            [.command, .shift],
            [.command, .option, .control, .shift],
        ]
        for mods in modifierSets {
            for code in modifierKeyCodes {
                XCTAssertFalse(
                    KeyboardShortcut.isAcceptableSummonHotkey(keyCode: code, modifiers: mods),
                    "Modifier virtual keyCode \(code) with modifiers \(mods) must be rejected"
                )
            }
        }

        // Adjacent valid keycodes (0, 53 Escape, 64 F17, 127) remain accepted
        // under non-Shift-only modifiers.
        let adjacentValid: [UInt16] = [0, 53, 64, 127]
        let nonShiftOnlyModifiers: [HotkeyModifiers] = [
            [.command],
            [.option],
            [.control],
            [.command, .option],
        ]
        for mods in nonShiftOnlyModifiers {
            for code in adjacentValid {
                XCTAssertTrue(
                    KeyboardShortcut.isAcceptableSummonHotkey(keyCode: code, modifiers: mods),
                    "Adjacent valid keyCode \(code) with modifiers \(mods) should remain accepted"
                )
            }
        }
    }

    // MARK: - summonConflict

    func test_summonConflict_defaultAndNonConflictingChordsReturnNil() {
        // Default Halo summon chord: ⌘⌥Space
        XCTAssertNil(KeyboardShortcut.summonConflict(keyCode: 49, modifiers: [.command, .option]))

        // Extra modifiers suppress conflict advisories.
        XCTAssertNil(KeyboardShortcut.summonConflict(keyCode: 49, modifiers: [.command, .shift]))
        XCTAssertNil(KeyboardShortcut.summonConflict(keyCode: 48, modifiers: [.command, .option]))
        XCTAssertNil(KeyboardShortcut.summonConflict(keyCode: 12, modifiers: [.command, .shift]))   // ⌘⇧Q
        XCTAssertNil(KeyboardShortcut.summonConflict(keyCode: 12, modifiers: [.command, .option]))  // ⌘⌥Q
        XCTAssertNil(KeyboardShortcut.summonConflict(keyCode: 45, modifiers: [.command, .option]))  // ⌘⌥N
        XCTAssertNil(KeyboardShortcut.summonConflict(keyCode: 49, modifiers: [.option]))            // ⌥Space
        XCTAssertNil(KeyboardShortcut.summonConflict(keyCode: 49, modifiers: [.control, .option]))  // ⌃⌥Space

        // Unreserved single-⌘ key (e.g. ⌘K = 40) and empty modifiers.
        XCTAssertNil(KeyboardShortcut.summonConflict(keyCode: 40, modifiers: [.command]))
        XCTAssertNil(KeyboardShortcut.summonConflict(keyCode: 49, modifiers: []))
    }

    func test_summonConflict_reservedSystemChords() {
        XCTAssertEqual(KeyboardShortcut.summonConflict(keyCode: 49, modifiers: [.command]), .spotlight)
        XCTAssertEqual(KeyboardShortcut.summonConflict(keyCode: 49, modifiers: [.control]), .inputSource)
        XCTAssertEqual(KeyboardShortcut.summonConflict(keyCode: 48, modifiers: [.command]), .appSwitcher)
    }

    func test_summonConflict_commonCommandShortcuts() {
        let systemKeyCodes: [(String, UInt16)] = [
            ("Q", 12), ("W", 13), ("H", 4), ("M", 46),
            ("C", 8), ("V", 9), ("X", 7), ("Z", 6),
            ("A", 0), ("S", 1), ("N", 45),
        ]
        for (letter, code) in systemKeyCodes {
            XCTAssertEqual(
                KeyboardShortcut.summonConflict(keyCode: code, modifiers: [.command]),
                .systemShortcut,
                "Expected .systemShortcut for ⌘\(letter)"
            )
        }
    }

    // MARK: - duplicateActionName

    func test_duplicateActionName_detectsCanonicalEquivalence() {
        let existing = [
            HaloAction(label: "New Private Window", kind: .keyboardShortcut, payload: "⇧⌘N"),
            HaloAction(label: "Reload", kind: .keyboardShortcut, payload: "cmd+r"),
        ]

        XCTAssertEqual(
            KeyboardShortcut.duplicateActionName(
                forShortcutPayload: "cmd+shift+n",
                excluding: nil,
                in: existing
            ),
            "New Private Window"
        )
        XCTAssertEqual(
            KeyboardShortcut.duplicateActionName(
                forShortcutPayload: "shift+command+N",
                excluding: nil,
                in: existing
            ),
            "New Private Window"
        )
        XCTAssertNil(
            KeyboardShortcut.duplicateActionName(
                forShortcutPayload: "cmd+n",
                excluding: nil,
                in: existing
            )
        )
    }

    func test_duplicateActionName_excludesSelfByID() {
        let action = HaloAction(label: "New Window", kind: .keyboardShortcut, payload: "cmd+n")
        let other = HaloAction(label: "Reload", kind: .keyboardShortcut, payload: "cmd+r")

        XCTAssertNil(
            KeyboardShortcut.duplicateActionName(
                forShortcutPayload: "⌘N",
                excluding: action.id,
                in: [action, other]
            )
        )
        XCTAssertEqual(
            KeyboardShortcut.duplicateActionName(
                forShortcutPayload: "⌘R",
                excluding: action.id,
                in: [action, other]
            ),
            "Reload"
        )
    }

    func test_duplicateActionName_ignoresNonKeyboardShortcutActionsAndUnparseablePayloads() {
        let actions = [
            HaloAction(label: "Folder named cmd+n", kind: .openFolder, payload: "cmd+n"),
            HaloAction(label: "URL", kind: .openURL, payload: "https://example.com"),
            HaloAction(label: "Shortcut", kind: .runShortcut, payload: "cmd+n"),
            HaloAction(label: "Script", kind: .appleScript, payload: "cmd+n"),
            HaloAction(label: "Broken Shortcut", kind: .keyboardShortcut, payload: "not-a-key"),
            HaloAction(label: "Real Shortcut", kind: .keyboardShortcut, payload: "cmd+t"),
        ]

        XCTAssertNil(
            KeyboardShortcut.duplicateActionName(
                forShortcutPayload: "cmd+n",
                excluding: nil,
                in: actions
            )
        )
        XCTAssertNil(
            KeyboardShortcut.duplicateActionName(
                forShortcutPayload: "not-a-key",
                excluding: nil,
                in: actions
            )
        )
        XCTAssertNil(
            KeyboardShortcut.duplicateActionName(
                forShortcutPayload: "",
                excluding: nil,
                in: actions
            )
        )
        XCTAssertEqual(
            KeyboardShortcut.duplicateActionName(
                forShortcutPayload: "⌘T",
                excluding: nil,
                in: actions
            ),
            "Real Shortcut"
        )
    }

    // MARK: - displayKeyName

    func test_displayKeyName_lettersAndDigits() {
        let letters: [(UInt32, String)] = [
            (0, "A"), (11, "B"), (8, "C"), (2, "D"), (14, "E"), (3, "F"), (5, "G"), (4, "H"),
            (34, "I"), (38, "J"), (40, "K"), (37, "L"), (46, "M"), (45, "N"), (31, "O"), (35, "P"),
            (12, "Q"), (15, "R"), (1, "S"), (17, "T"), (32, "U"), (9, "V"), (13, "W"), (7, "X"),
            (16, "Y"), (6, "Z"),
        ]
        for (code, expected) in letters {
            XCTAssertEqual(KeyboardShortcut.displayKeyName(for: code), expected, "keyCode \(code)")
        }

        let digits: [(UInt32, String)] = [
            (29, "0"), (18, "1"), (19, "2"), (20, "3"), (21, "4"),
            (23, "5"), (22, "6"), (26, "7"), (28, "8"), (25, "9"),
        ]
        for (code, expected) in digits {
            XCTAssertEqual(KeyboardShortcut.displayKeyName(for: code), expected, "keyCode \(code)")
        }
    }

    func test_displayKeyName_specialArrowsNavigationAndPunctuation() {
        let cases: [(UInt32, String)] = [
            // Special keys
            (49, "Space"),
            (36, "Return"),
            (48, "Tab"),
            (51, "Delete"),
            (117, "Forward Delete"),
            (53, "Escape"),
            // Arrows
            (123, "←"),
            (124, "→"),
            (125, "↓"),
            (126, "↑"),
            // Navigation
            (115, "Home"),
            (119, "End"),
            (116, "Page Up"),
            (121, "Page Down"),
            // ANSI punctuation
            (27, "-"),
            (24, "="),
            (33, "["),
            (30, "]"),
            (42, "\\"),
            (41, ";"),
            (39, "'"),
            (43, ","),
            (47, "."),
            (44, "/"),
            (50, "`"),
        ]
        for (code, expected) in cases {
            XCTAssertEqual(KeyboardShortcut.displayKeyName(for: code), expected, "keyCode \(code)")
        }
    }

    func test_displayKeyName_functionKeysF1ThroughF20AndUnknownFallback() {
        let functionKeys: [(UInt32, String)] = [
            (122, "F1"), (120, "F2"), (99, "F3"), (118, "F4"),
            (96, "F5"), (97, "F6"), (98, "F7"), (100, "F8"),
            (101, "F9"), (109, "F10"), (103, "F11"), (111, "F12"),
            (105, "F13"), (107, "F14"), (113, "F15"), (106, "F16"),
            (64, "F17"), (79, "F18"), (80, "F19"), (90, "F20"),
        ]
        for (code, expected) in functionKeys {
            XCTAssertEqual(KeyboardShortcut.displayKeyName(for: code), expected, "keyCode \(code)")
        }

        XCTAssertEqual(KeyboardShortcut.displayKeyName(for: 200), "key:200")
        XCTAssertEqual(KeyboardShortcut.displayKeyName(for: 999), "key:999")
        XCTAssertEqual(KeyboardShortcut.displayKeyName(for: 65535), "key:65535")
    }

    func test_keypadISOSectionAndHelp_displayKeyNameDisplaySymbolsAndAliases() {
        let cmd: UInt64 = 0x100000
        let shift: UInt64 = 0x020000

        let expectedKeys: [(UInt16, String, String)] = [
            (10, "§", "⌘§"),
            (114, "Help", "⌘Help"),
            (65, "Keypad Decimal", "⌘Keypad Decimal"),
            (67, "Keypad Multiply", "⌘Keypad Multiply"),
            (69, "Keypad Plus", "⌘Keypad Plus"),
            (71, "Keypad Clear", "⌘Keypad Clear"),
            (75, "Keypad Divide", "⌘Keypad Divide"),
            (76, "Keypad Enter", "⌘⌤"),
            (78, "Keypad Minus", "⌘Keypad Minus"),
            (81, "Keypad Equals", "⌘Keypad Equals"),
            (82, "Keypad 0", "⌘Keypad 0"),
            (83, "Keypad 1", "⌘Keypad 1"),
            (84, "Keypad 2", "⌘Keypad 2"),
            (85, "Keypad 3", "⌘Keypad 3"),
            (86, "Keypad 4", "⌘Keypad 4"),
            (87, "Keypad 5", "⌘Keypad 5"),
            (88, "Keypad 6", "⌘Keypad 6"),
            (89, "Keypad 7", "⌘Keypad 7"),
            (91, "Keypad 8", "⌘Keypad 8"),
            (92, "Keypad 9", "⌘Keypad 9"),
        ]
        XCTAssertEqual(expectedKeys.count, 20)

        for (code, expectedName, expectedSymbols) in expectedKeys {
            XCTAssertEqual(
                KeyboardShortcut.displayKeyName(for: UInt32(code)),
                expectedName,
                "displayKeyName mismatch for keyCode \(code)"
            )
            let shortcut = KeyboardShortcut(keyCode: code, modifierMask: cmd)
            XCTAssertEqual(
                shortcut.displaySymbols,
                expectedSymbols,
                "displaySymbols mismatch for keyCode \(code)"
            )
            XCTAssertEqual(
                KeyboardShortcut.parse(expectedSymbols),
                shortcut,
                "displaySymbols round-trip failed for keyCode \(code) (\(expectedSymbols))"
            )
        }

        let aliasCases: [(String, UInt16, UInt64, String)] = [
            // ISO § & Help
            ("cmd+§", 10, cmd, "⌘§"),
            ("cmd+section", 10, cmd, "⌘§"),
            ("⌘§", 10, cmd, "⌘§"),
            ("cmd+help", 114, cmd, "⌘Help"),
            ("⌘Help", 114, cmd, "⌘Help"),
            // Keypad digits 0..9 across canonical + compact aliases
            ("cmd+keypad 0", 82, cmd, "⌘Keypad 0"),
            ("cmd+keypad0", 82, cmd, "⌘Keypad 0"),
            ("cmd+kp0", 82, cmd, "⌘Keypad 0"),
            ("cmd+num0", 82, cmd, "⌘Keypad 0"),
            ("cmd+keypad 1", 83, cmd, "⌘Keypad 1"),
            ("cmd+keypad1", 83, cmd, "⌘Keypad 1"),
            ("cmd+kp1", 83, cmd, "⌘Keypad 1"),
            ("cmd+num1", 83, cmd, "⌘Keypad 1"),
            ("cmd+keypad 2", 84, cmd, "⌘Keypad 2"),
            ("cmd+keypad2", 84, cmd, "⌘Keypad 2"),
            ("cmd+kp2", 84, cmd, "⌘Keypad 2"),
            ("cmd+num2", 84, cmd, "⌘Keypad 2"),
            ("cmd+keypad 3", 85, cmd, "⌘Keypad 3"),
            ("cmd+keypad3", 85, cmd, "⌘Keypad 3"),
            ("cmd+kp3", 85, cmd, "⌘Keypad 3"),
            ("cmd+num3", 85, cmd, "⌘Keypad 3"),
            ("cmd+keypad 4", 86, cmd, "⌘Keypad 4"),
            ("cmd+keypad4", 86, cmd, "⌘Keypad 4"),
            ("cmd+kp4", 86, cmd, "⌘Keypad 4"),
            ("cmd+num4", 86, cmd, "⌘Keypad 4"),
            ("cmd+keypad 5", 87, cmd, "⌘Keypad 5"),
            ("cmd+keypad5", 87, cmd, "⌘Keypad 5"),
            ("cmd+kp5", 87, cmd, "⌘Keypad 5"),
            ("cmd+num5", 87, cmd, "⌘Keypad 5"),
            ("cmd+keypad 6", 88, cmd, "⌘Keypad 6"),
            ("cmd+keypad6", 88, cmd, "⌘Keypad 6"),
            ("cmd+kp6", 88, cmd, "⌘Keypad 6"),
            ("cmd+num6", 88, cmd, "⌘Keypad 6"),
            ("cmd+keypad 7", 89, cmd, "⌘Keypad 7"),
            ("cmd+keypad7", 89, cmd, "⌘Keypad 7"),
            ("cmd+kp7", 89, cmd, "⌘Keypad 7"),
            ("cmd+num7", 89, cmd, "⌘Keypad 7"),
            ("cmd+keypad 8", 91, cmd, "⌘Keypad 8"),
            ("cmd+keypad8", 91, cmd, "⌘Keypad 8"),
            ("cmd+kp8", 91, cmd, "⌘Keypad 8"),
            ("cmd+num8", 91, cmd, "⌘Keypad 8"),
            ("cmd+keypad 9", 92, cmd, "⌘Keypad 9"),
            ("cmd+keypad9", 92, cmd, "⌘Keypad 9"),
            ("cmd+kp9", 92, cmd, "⌘Keypad 9"),
            ("cmd+num9", 92, cmd, "⌘Keypad 9"),
            // Keypad enter
            ("cmd+keypad enter", 76, cmd, "⌘⌤"),
            ("cmd+keypadenter", 76, cmd, "⌘⌤"),
            ("cmd+kpenter", 76, cmd, "⌘⌤"),
            ("cmd+numenter", 76, cmd, "⌘⌤"),
            ("cmd+⌤", 76, cmd, "⌘⌤"),
            ("⌘⌤", 76, cmd, "⌘⌤"),
            // Keypad plus & minus (delimiter-free aliases)
            ("cmd+keypad plus", 69, cmd, "⌘Keypad Plus"),
            ("cmd+keypadplus", 69, cmd, "⌘Keypad Plus"),
            ("cmd+kpplus", 69, cmd, "⌘Keypad Plus"),
            ("cmd+numplus", 69, cmd, "⌘Keypad Plus"),
            ("⌘Keypad Plus", 69, cmd, "⌘Keypad Plus"),
            ("cmd+⇧Keypad Plus", 69, cmd | shift, "⇧⌘Keypad Plus"),
            ("cmd+keypad minus", 78, cmd, "⌘Keypad Minus"),
            ("cmd+keypadminus", 78, cmd, "⌘Keypad Minus"),
            ("cmd+kpminus", 78, cmd, "⌘Keypad Minus"),
            ("cmd+numminus", 78, cmd, "⌘Keypad Minus"),
            // Keypad multiply, divide, decimal, equals, clear
            ("cmd+keypad multiply", 67, cmd, "⌘Keypad Multiply"),
            ("cmd+keypadmultiply", 67, cmd, "⌘Keypad Multiply"),
            ("cmd+kpmultiply", 67, cmd, "⌘Keypad Multiply"),
            ("cmd+kp*", 67, cmd, "⌘Keypad Multiply"),
            ("cmd+num*", 67, cmd, "⌘Keypad Multiply"),
            ("cmd+keypad divide", 75, cmd, "⌘Keypad Divide"),
            ("cmd+keypaddivide", 75, cmd, "⌘Keypad Divide"),
            ("cmd+kpdivide", 75, cmd, "⌘Keypad Divide"),
            ("cmd+kp/", 75, cmd, "⌘Keypad Divide"),
            ("cmd+num/", 75, cmd, "⌘Keypad Divide"),
            ("cmd+keypad decimal", 65, cmd, "⌘Keypad Decimal"),
            ("cmd+keypaddecimal", 65, cmd, "⌘Keypad Decimal"),
            ("cmd+kpdecimal", 65, cmd, "⌘Keypad Decimal"),
            ("cmd+kp.", 65, cmd, "⌘Keypad Decimal"),
            ("cmd+num.", 65, cmd, "⌘Keypad Decimal"),
            ("cmd+keypad equals", 81, cmd, "⌘Keypad Equals"),
            ("cmd+keypadequals", 81, cmd, "⌘Keypad Equals"),
            ("cmd+kpequals", 81, cmd, "⌘Keypad Equals"),
            ("cmd+kp=", 81, cmd, "⌘Keypad Equals"),
            ("cmd+num=", 81, cmd, "⌘Keypad Equals"),
            ("cmd+keypad clear", 71, cmd, "⌘Keypad Clear"),
            ("cmd+keypadclear", 71, cmd, "⌘Keypad Clear"),
            ("cmd+kpclear", 71, cmd, "⌘Keypad Clear"),
            ("cmd+clear", 71, cmd, "⌘Keypad Clear"),
        ]

        for (input, expectedCode, expectedMask, expectedDisplay) in aliasCases {
            let parsed = KeyboardShortcut.parse(input)
            XCTAssertEqual(
                parsed,
                KeyboardShortcut(keyCode: expectedCode, modifierMask: expectedMask),
                "Failed to parse \(input.debugDescription)"
            )
            XCTAssertEqual(parsed?.displaySymbols, expectedDisplay, input)
        }

        // Delimiter-bearing invalid forms remain rejected.
        for invalid in ["cmd++", "⌘+", "cmd-", "cmd+kp+", "cmd+kp-", "cmd+num+", "cmd+num-"] {
            XCTAssertNil(
                KeyboardShortcut.parse(invalid),
                "Expected nil for \(invalid.debugDescription)"
            )
        }
    }
}
