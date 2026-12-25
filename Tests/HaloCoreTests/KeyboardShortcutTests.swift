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

    func test_parse_invalidInputsReturnNil() {
        for invalid in ["", "   ", "\n", "cmd", "⌘⇧", "cmd+unknownkey", "cmd+a+b", "+++"] {
            XCTAssertNil(KeyboardShortcut.parse(invalid), "Expected nil for \(invalid.debugDescription)")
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
}
