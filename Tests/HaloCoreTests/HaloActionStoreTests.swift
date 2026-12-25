import Combine
import XCTest
@testable import HaloCore

@MainActor
final class HaloActionStoreTests: XCTestCase {
    private func freshDefaults() -> UserDefaults { makeIsolatedDefaults() }

    func test_actions_emptyByDefault() {
        let prefs = AppPreferences(defaults: freshDefaults())
        XCTAssertTrue(prefs.actions(forBundleID: "com.apple.Finder").isEmpty)
        XCTAssertTrue(prefs.actionBoundBundleIDs.isEmpty)
    }

    func test_setActions_roundTrips() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let a1 = HaloAction(label: "Downloads", kind: .runShortcut, payload: "~/Downloads")
        let a2 = HaloAction(label: "GitHub", kind: .runShortcut, payload: "https://github.com")
        prefs.setActions([a1, a2], forBundleID: "com.apple.Finder")

        let reloaded = AppPreferences(defaults: defaults)
        let restored = reloaded.actions(forBundleID: "com.apple.Finder")
        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(restored[0].label, "Downloads")
        XCTAssertEqual(restored[0].kind, .runShortcut)
        XCTAssertEqual(restored[0].payload, "~/Downloads")
        XCTAssertEqual(restored[1].label, "GitHub")
        XCTAssertEqual(restored[1].kind, .runShortcut)
    }

    func test_setActions_emptyListClearsBundle() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let a = HaloAction(label: "X", kind: .runShortcut, payload: "https://example.com")
        prefs.setActions([a], forBundleID: "com.x.y")
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.x.y"])

        prefs.setActions([], forBundleID: "com.x.y")
        XCTAssertTrue(prefs.actionBoundBundleIDs.isEmpty)
        XCTAssertTrue(prefs.actions(forBundleID: "com.x.y").isEmpty)
    }

    func test_removeAction_preservesRemainingOrder() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let a = HaloAction(label: "A", kind: .runShortcut, payload: "https://a")
        let b = HaloAction(label: "B", kind: .runShortcut, payload: "https://b")
        let c = HaloAction(label: "C", kind: .runShortcut, payload: "https://c")
        prefs.setActions([a, b, c], forBundleID: "x")

        prefs.removeAction(at: 1, forBundleID: "x")
        let after = prefs.actions(forBundleID: "x")
        XCTAssertEqual(after.map(\.label), ["A", "C"])
    }

    func test_removeLastAction_clearsBundleFromList() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let a = HaloAction(label: "only", kind: .runShortcut, payload: "https://x")
        prefs.setActions([a], forBundleID: "z")
        prefs.removeAction(at: 0, forBundleID: "z")
        XCTAssertFalse(prefs.actionBoundBundleIDs.contains("z"))
    }

    func test_updateAction_replacesInPlace() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let a = HaloAction(label: "old", kind: .runShortcut, payload: "https://old")
        prefs.setActions([a], forBundleID: "x")
        let replaced = HaloAction(id: a.id, label: "new", kind: .runShortcut, payload: "https://new")
        prefs.updateAction(replaced, at: 0, forBundleID: "x")
        let after = prefs.actions(forBundleID: "x")
        XCTAssertEqual(after.first?.label, "new")
        XCTAssertEqual(after.first?.payload, "https://new")
    }

    func test_outOfBoundsRemove_isNoOp() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let a = HaloAction(label: "only", kind: .runShortcut, payload: "https://x")
        prefs.setActions([a], forBundleID: "x")
        prefs.removeAction(at: 5, forBundleID: "x")
        XCTAssertEqual(prefs.actions(forBundleID: "x").count, 1)
    }

    func test_actionEffectiveSymbol_fallsBackToKindDefault() {
        let a = HaloAction(label: "x", kind: .keyboardShortcut, payload: "cmd+n")
        XCTAssertEqual(a.effectiveSFSymbol, "keyboard")
        let b = HaloAction(label: "x", kind: .runShortcut, payload: "Daily", sfSymbol: "globe")
        XCTAssertEqual(b.effectiveSFSymbol, "globe")
        let c = HaloAction(label: "x", kind: .appleScript, payload: "say \"hi\"", sfSymbol: "")
        XCTAssertEqual(c.effectiveSFSymbol, "applescript")
    }

    // MARK: - Multiple custom actions (Action Arc 2.0)

    func test_appendAction_acceptsUpToCapThenRefuses() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let a = HaloAction(label: "Downloads", kind: .openFolder, payload: "~/Downloads")
        let b = HaloAction(label: "Docs", kind: .openURL, payload: "https://developer.apple.com")
        let c = HaloAction(label: "New Window", kind: .keyboardShortcut, payload: "cmd+n")
        let d = HaloAction(label: "Extra", kind: .runShortcut, payload: "Daily")
        XCTAssertEqual(HaloAction.maxCustomChipsPerApp, 3)
        XCTAssertTrue(prefs.appendAction(a, forBundleID: "x"))
        XCTAssertTrue(prefs.appendAction(b, forBundleID: "x"))
        XCTAssertTrue(prefs.appendAction(c, forBundleID: "x"))
        XCTAssertFalse(prefs.appendAction(d, forBundleID: "x"))
        XCTAssertEqual(prefs.actions(forBundleID: "x").map(\.label), ["Downloads", "Docs", "New Window"])

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "x"), [a, b, c])
    }

    func test_multipleActions_editAndDeleteKeepOrderAndIDs() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let a = HaloAction(label: "A", kind: .openFolder, payload: "~/A")
        let b = HaloAction(label: "B", kind: .openURL, payload: "obsidian://open")
        let c = HaloAction(label: "C", kind: .appleScript, payload: "beep")
        for action in [a, b, c] { prefs.appendAction(action, forBundleID: "x") }

        var edited = b
        edited.label = "B2"
        edited.payload = "vscode://file/tmp"
        prefs.updateAction(edited, at: 1, forBundleID: "x")
        XCTAssertEqual(prefs.actions(forBundleID: "x").map(\.label), ["A", "B2", "C"])
        XCTAssertEqual(prefs.actions(forBundleID: "x")[1].id, b.id)

        prefs.removeAction(at: 0, forBundleID: "x")
        XCTAssertEqual(prefs.actions(forBundleID: "x").map(\.label), ["B2", "C"])
        XCTAssertTrue(prefs.appendAction(a, forBundleID: "x"))
        XCTAssertEqual(prefs.actions(forBundleID: "x").map(\.label), ["B2", "C", "A"])
    }

    func test_appendAction_isScopedPerBundle() {
        let prefs = AppPreferences(defaults: freshDefaults())
        for i in 0..<3 {
            prefs.appendAction(HaloAction(label: "x\(i)", kind: .openURL, payload: "https://x"), forBundleID: "x")
        }
        XCTAssertTrue(prefs.appendAction(HaloAction(label: "y", kind: .openFolder, payload: "~"), forBundleID: "y"))
        XCTAssertEqual(prefs.actions(forBundleID: "y").count, 1)
        XCTAssertEqual(Set(prefs.actionBoundBundleIDs), ["x", "y"])
    }

    func test_codable_newKindsRoundTripAndLegacyPayloadDecodes() throws {
        let actions = [
            HaloAction(label: "Downloads", kind: .openFolder, payload: "~/Downloads"),
            HaloAction(label: "Repo", kind: .openURL, payload: "https://github.com", sfSymbol: "globe"),
        ]
        let data = try JSONEncoder().encode(actions)
        XCTAssertEqual(try JSONDecoder().decode([HaloAction].self, from: data), actions)

        let legacy = """
        [{"id":"7D1D4F7E-2C1B-4B53-9E07-5A0F0C1D2E3F","label":"New Window","kind":"keyboardShortcut","payload":"cmd+n"}]
        """
        let decoded = try JSONDecoder().decode([HaloAction].self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.first?.kind, .keyboardShortcut)
        XCTAssertNil(decoded.first?.sfSymbol)

        let raw = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(raw.contains("\"openFolder\""))
        XCTAssertTrue(raw.contains("\"openURL\""))
    }

    // MARK: - Reordering (Action Arc keys 4/5/6)

    private func seedABC(_ prefs: AppPreferences) {
        let list = ["A", "B", "C"].map { HaloAction(label: $0, kind: .openURL, payload: "https://\($0)") }
        prefs.setActions(list, forBundleID: "x")
    }

    func test_moveAction_up_movesToFinalIndex() {
        let prefs = AppPreferences(defaults: freshDefaults())
        seedABC(prefs)
        prefs.moveAction(from: 2, to: 0, forBundleID: "x")
        XCTAssertEqual(prefs.actions(forBundleID: "x").map(\.label), ["C", "A", "B"])
        prefs.moveAction(from: 2, to: 1, forBundleID: "x")
        XCTAssertEqual(prefs.actions(forBundleID: "x").map(\.label), ["C", "B", "A"])
    }

    func test_moveAction_down_movesToFinalIndex() {
        let prefs = AppPreferences(defaults: freshDefaults())
        seedABC(prefs)
        prefs.moveAction(from: 0, to: 1, forBundleID: "x")
        XCTAssertEqual(prefs.actions(forBundleID: "x").map(\.label), ["B", "A", "C"])
        prefs.moveAction(from: 0, to: 2, forBundleID: "x")
        XCTAssertEqual(prefs.actions(forBundleID: "x").map(\.label), ["A", "C", "B"])
    }

    func test_moveAction_outOfBoundsOrSameIndex_isNoOp() {
        let prefs = AppPreferences(defaults: freshDefaults())
        seedABC(prefs)
        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        prefs.moveAction(from: 1, to: 1, forBundleID: "x")
        prefs.moveAction(from: -1, to: 0, forBundleID: "x")
        prefs.moveAction(from: 0, to: 3, forBundleID: "x")
        prefs.moveAction(from: 5, to: 0, forBundleID: "x")
        prefs.moveAction(from: 0, to: 1, forBundleID: "missing.bundle")

        XCTAssertEqual(prefs.actions(forBundleID: "x").map(\.label), ["A", "B", "C"])
        XCTAssertTrue(prefs.actions(forBundleID: "missing.bundle").isEmpty)
        XCTAssertEqual(changes, 0)
    }

    func test_moveAction_persistsAndNotifies() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        seedABC(prefs)
        let ids = prefs.actions(forBundleID: "x").map(\.id)
        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        prefs.moveAction(from: 1, to: 0, forBundleID: "x")
        XCTAssertGreaterThan(changes, 0)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "x").map(\.label), ["B", "A", "C"])
        XCTAssertEqual(reloaded.actions(forBundleID: "x").map(\.id), [ids[1], ids[0], ids[2]])
    }

    func test_storedListBeyondCap_isPreservedForLegacyProfiles() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let four = (0..<4).map { HaloAction(label: "\($0)", kind: .openURL, payload: "https://x/\($0)") }
        prefs.setActions(four, forBundleID: "x")
        XCTAssertEqual(prefs.actions(forBundleID: "x").count, 4)
        XCTAssertFalse(prefs.appendAction(four[0], forBundleID: "x"))
        XCTAssertEqual(prefs.actions(forBundleID: "x").prefix(HaloAction.maxCustomChipsPerApp).count, 3)
    }

    // MARK: - Duplication

    func test_duplicateAction_insertsCloneAfterOriginalAndPersists() throws {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let first = HaloAction(
            label: "Downloads",
            kind: .openFolder,
            payload: "~/Downloads",
            sfSymbol: "folder.badge.gearshape"
        )
        let second = HaloAction(
            label: "Repo",
            kind: .openURL,
            payload: "https://github.com",
            sfSymbol: "globe"
        )
        prefs.setActions([first, second], forBundleID: "com.apple.Finder")

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        let clone = try XCTUnwrap(
            prefs.duplicateAction(
                at: 0,
                forBundleID: "com.apple.Finder",
                copyLabel: { "\($0) (Clone)" }
            )
        )

        XCTAssertGreaterThan(changes, 0)
        XCTAssertNotEqual(clone.id, first.id)
        XCTAssertEqual(clone.label, "Downloads (Clone)")
        XCTAssertEqual(clone.kind, first.kind)
        XCTAssertEqual(clone.payload, first.payload)
        XCTAssertEqual(clone.sfSymbol, first.sfSymbol)

        let after = prefs.actions(forBundleID: "com.apple.Finder")
        XCTAssertEqual(after.count, 3)
        XCTAssertEqual(after[0], first)
        XCTAssertEqual(after[1], clone)
        XCTAssertEqual(after[2], second)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Finder"), [first, clone, second])
    }

    func test_duplicateAction_defaultCopyLabel_appendsCopySuffix() throws {
        let prefs = AppPreferences(defaults: freshDefaults())
        let original = HaloAction(label: "New Window", kind: .keyboardShortcut, payload: "cmd+n")
        prefs.setActions([original], forBundleID: "com.example.app")

        let clone = try XCTUnwrap(prefs.duplicateAction(at: 0, forBundleID: "com.example.app"))
        XCTAssertEqual(clone.label, "New Window Copy")
        XCTAssertNotEqual(clone.id, original.id)
        XCTAssertNil(clone.sfSymbol)
        XCTAssertEqual(prefs.actions(forBundleID: "com.example.app").map(\.label), ["New Window", "New Window Copy"])
    }

    func test_duplicateAction_atCap_returnsNilAndLeavesListUntouched() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        seedABC(prefs)
        let before = prefs.actions(forBundleID: "x")
        XCTAssertEqual(before.count, HaloAction.maxCustomChipsPerApp)

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        XCTAssertNil(prefs.duplicateAction(at: 0, forBundleID: "x"))
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.actions(forBundleID: "x"), before)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "x"), before)
    }

    func test_duplicateAction_outOfBoundsOrMissingBundle_returnsNilWithoutMutating() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let only = HaloAction(label: "Only", kind: .appleScript, payload: "beep")
        prefs.setActions([only], forBundleID: "x")

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        XCTAssertNil(prefs.duplicateAction(at: -1, forBundleID: "x"))
        XCTAssertNil(prefs.duplicateAction(at: 1, forBundleID: "x"))
        XCTAssertNil(prefs.duplicateAction(at: 99, forBundleID: "x"))
        XCTAssertNil(prefs.duplicateAction(at: 0, forBundleID: "missing.bundle"))

        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.actions(forBundleID: "x"), [only])
        XCTAssertTrue(prefs.actions(forBundleID: "missing.bundle").isEmpty)
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["x"])
    }

    func test_duplicateAction_aboveCapLegacyList_returnsNilWithoutMutatingOrTruncating() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let legacyFour = [
            HaloAction(label: "A", kind: .openURL, payload: "https://a.example"),
            HaloAction(label: "B", kind: .openURL, payload: "https://b.example"),
            HaloAction(label: "C", kind: .openURL, payload: "https://c.example"),
            HaloAction(label: "D", kind: .openURL, payload: "https://d.example"),
        ]
        prefs.setActions(legacyFour, forBundleID: "legacy")
        XCTAssertGreaterThan(legacyFour.count, HaloAction.maxCustomChipsPerApp)

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        XCTAssertNil(prefs.duplicateAction(at: 0, forBundleID: "legacy"))
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.actions(forBundleID: "legacy"), legacyFour)
    }
}
