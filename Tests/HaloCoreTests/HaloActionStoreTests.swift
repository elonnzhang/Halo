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
        let whitespaceOnly = HaloAction(label: "x", kind: .openFolder, payload: "~/Downloads", sfSymbol: "   \n\t ")
        XCTAssertEqual(whitespaceOnly.effectiveSFSymbol, "folder")
        let padded = HaloAction(label: "x", kind: .openURL, payload: "https://example.com", sfSymbol: "  sparkles\n\t ")
        XCTAssertEqual(padded.effectiveSFSymbol, "sparkles")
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

    // MARK: - Duplicate action ID deduplication & empty bundleID guard (Wave-12 P2 #6)

    func test_setActions_deduplicatesCollidingActionIDsPreservingFirst() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let dupID = UUID()
        let first = HaloAction(id: dupID, label: "Valid", kind: .openURL, payload: "https://example.com")
        let second = HaloAction(id: dupID, label: "Second", kind: .openURL, payload: "https://apple.com")
        let third = HaloAction(id: dupID, label: "Third", kind: .openFolder, payload: "~/Desktop")

        prefs.setActions([first, second, third], forBundleID: "com.apple.Finder")

        let stored = prefs.actions(forBundleID: "com.apple.Finder")
        XCTAssertEqual(stored.count, 3)
        XCTAssertEqual(stored[0].id, dupID)
        XCTAssertEqual(Set(stored.map(\.id)).count, 3)
        XCTAssertEqual(stored.map(\.label), ["Valid", "Second", "Third"])

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Finder"), stored)
    }

    func test_loadActionMap_deduplicatesCollidingIDsOnDecode_andProtectsConfigDoctorCleanup() throws {
        let defaults = freshDefaults()
        let sharedID = UUID()
        let valid = HaloAction(id: sharedID, label: "Good", kind: .openURL, payload: "https://example.com")
        let broken = HaloAction(id: sharedID, label: "Broken", kind: .openURL, payload: "not a valid url")
        let rawMap: [String: [HaloAction]] = ["com.apple.Finder": [valid, broken]]
        defaults.set(try JSONEncoder().encode(rawMap), forKey: "halo.prefs.actionBindings.v1")

        let prefs = AppPreferences(defaults: defaults)
        let loaded = prefs.actions(forBundleID: "com.apple.Finder")
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded[0].id, sharedID)
        XCTAssertNotEqual(loaded[1].id, sharedID)

        // ConfigDoctor cleanup must remove ONLY the broken action, never the valid one.
        let report = ConfigDoctor.diagnose(
            preferences: prefs,
            isAppInstalled: { $0 == "com.apple.Finder" }
        )
        let cleanup = ConfigDoctor.applyCleanup(report: report, to: prefs)
        XCTAssertEqual(cleanup.removedBrokenActions, 1)

        let remaining = prefs.actions(forBundleID: "com.apple.Finder")
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining[0].label, "Good")
        XCTAssertEqual(remaining[0].id, sharedID)
    }

    func test_setActionsAndAppendAction_rejectEmptyOrWhitespaceBundleID() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let action = HaloAction(label: "A", kind: .openURL, payload: "https://example.com")

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        prefs.setActions([action], forBundleID: "")
        prefs.setActions([action], forBundleID: "   \n\t  ")
        XCTAssertFalse(prefs.appendAction(action, forBundleID: ""))
        XCTAssertFalse(prefs.appendAction(action, forBundleID: "   "))

        XCTAssertEqual(changes, 0)
        XCTAssertTrue(prefs.actionBoundBundleIDs.isEmpty)
        XCTAssertTrue(prefs.allActionBindings.isEmpty)
    }

    // MARK: - Wave-14 Track A regressions

    func test_saveActionMap_persistsDeterministicSortedKeysJSON() throws {
        let a = HaloAction(id: UUID(), label: "Alpha", kind: .openURL, payload: "https://a.example")
        let m = HaloAction(id: UUID(), label: "Mu", kind: .openURL, payload: "https://m.example")
        let z = HaloAction(id: UUID(), label: "Zeta", kind: .openURL, payload: "https://z.example")

        func encodeOrder(_ pairs: [(String, HaloAction)]) throws -> Data {
            let defaults = freshDefaults()
            let prefs = AppPreferences(defaults: defaults)
            for (bundleID, action) in pairs {
                prefs.setActions([action], forBundleID: bundleID)
            }
            return try XCTUnwrap(defaults.data(forKey: "halo.prefs.actionBindings.v1"))
        }

        let first = try encodeOrder([("com.example.z", z), ("com.example.a", a), ("com.example.m", m)])
        let second = try encodeOrder([("com.example.m", m), ("com.example.z", z), ("com.example.a", a)])
        XCTAssertEqual(first, second)

        let json = try XCTUnwrap(String(data: first, encoding: .utf8))
        let aIdx = try XCTUnwrap(json.range(of: "\"com.example.a\"")).lowerBound
        let mIdx = try XCTUnwrap(json.range(of: "\"com.example.m\"")).lowerBound
        let zIdx = try XCTUnwrap(json.range(of: "\"com.example.z\"")).lowerBound
        XCTAssertLessThan(aIdx, mIdx)
        XCTAssertLessThan(mIdx, zIdx)
    }

    func test_actionsAPI_trimsWhitespaceBundleIDsAcrossLookupsAndMutations() throws {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let first = HaloAction(label: "First", kind: .openURL, payload: "https://first.example")
        let second = HaloAction(label: "Second", kind: .openFolder, payload: "~/Downloads")

        prefs.setActions([first], forBundleID: "  com.apple.Finder \n")
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [first])
        XCTAssertEqual(prefs.actions(forBundleID: "\tcom.apple.Finder  "), [first])
        XCTAssertTrue(prefs.actions(forBundleID: "   ").isEmpty)

        XCTAssertTrue(prefs.appendAction(second, forBundleID: " com.apple.Finder\t"))
        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [first, second])

        var edited = second
        edited.label = "Second Edited"
        prefs.updateAction(edited, at: 1, forBundleID: "\n com.apple.Finder ")
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder").map(\.label), ["First", "Second Edited"])

        prefs.moveAction(from: 1, to: 0, forBundleID: "  com.apple.Finder ")
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder").map(\.label), ["Second Edited", "First"])

        let clone = try XCTUnwrap(prefs.duplicateAction(at: 0, forBundleID: " com.apple.Finder "))
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder").count, 3)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder")[1].id, clone.id)

        prefs.removeAction(at: 1, forBundleID: " com.apple.Finder\n")
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder").map(\.label), ["Second Edited", "First"])

        // Reload from defaults verifies only trimmed key was persisted.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actionBoundBundleIDs, ["com.apple.Finder"])
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Finder").map(\.label), ["Second Edited", "First"])
    }

    func test_whitelistedBundleIDs_trimsWhitespaceDropsEmptyAndDedupes() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.whitelistedBundleIDs = [
            "  com.apple.dt.Xcode \n",
            "",
            "   \t\n ",
            "com.apple.dt.Xcode",
            "\tcom.microsoft.VSCode  ",
        ]

        XCTAssertEqual(prefs.whitelistedBundleIDs, ["com.apple.dt.Xcode", "com.microsoft.VSCode"])
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: "com.apple.dt.Xcode"))
        XCTAssertTrue(prefs.isHaloSuppressed(forFrontmost: " com.apple.dt.Xcode\n"))
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: "   "))
        XCTAssertFalse(prefs.isHaloSuppressed(forFrontmost: ""))

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.whitelistedBundleIDs, ["com.apple.dt.Xcode", "com.microsoft.VSCode"])
    }

    // MARK: - UUID-based updateAction & setActionsBatch

    func test_updateActionByID_succeedsAfterEarlierDeletionAndReordering() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let first = HaloAction(label: "First", kind: .openFolder, payload: "~/Downloads")
        let second = HaloAction(label: "Second", kind: .openURL, payload: "https://example.com")
        let third = HaloAction(label: "Third", kind: .keyboardShortcut, payload: "cmd+n")
        prefs.setActions([first, second, third], forBundleID: "com.apple.Finder")

        // Delete the earlier action so `third` shifts from index 2 -> 1.
        prefs.removeAction(at: 0, forBundleID: "com.apple.Finder")
        var editedThird = third
        editedThird.label = "Third Updated"
        editedThird.payload = "cmd+shift+n"

        XCTAssertTrue(prefs.updateAction(editedThird, forBundleID: "  com.apple.Finder "))
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder").map(\.label), ["Second", "Third Updated"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder")[1], editedThird)

        // Reorder so `editedThird` moves from index 1 -> 0, then update again by ID.
        prefs.moveAction(from: 1, to: 0, forBundleID: "com.apple.Finder")
        editedThird.label = "Third Reordered"
        XCTAssertTrue(prefs.updateAction(editedThird, forBundleID: "com.apple.Finder"))
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder").map(\.label), ["Third Reordered", "Second"])

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Finder"), [editedThird, second])
    }

    func test_updateActionByID_missingIDOrBlankBundle_returnsFalseWithoutMutating() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let existing = HaloAction(label: "Keep", kind: .openFolder, payload: "~/Desktop")
        prefs.setActions([existing], forBundleID: "com.apple.Finder")

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        let deleted = HaloAction(label: "Ghost", kind: .openURL, payload: "https://ghost.example")
        XCTAssertFalse(prefs.updateAction(deleted, forBundleID: "com.apple.Finder"))
        XCTAssertFalse(prefs.updateAction(existing, forBundleID: "com.example.missing"))
        XCTAssertFalse(prefs.updateAction(existing, forBundleID: "   "))

        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [existing])

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Finder"), [existing])
    }

    func test_setActionsBatch_emitsSingleNotification_normalizesKeys_deduplicatesIDs_andNoOpsWhenEmpty() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let existing = HaloAction(label: "Old", kind: .openFolder, payload: "~/Downloads")
        prefs.setActions([existing], forBundleID: "com.example.remove")

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        // Empty map and whitespace-only keys are complete no-ops.
        prefs.setActionsBatch([:])
        prefs.setActionsBatch(["   \n\t ": [existing]])
        XCTAssertEqual(changes, 0)

        let dupID = UUID()
        let a1 = HaloAction(id: dupID, label: "One", kind: .openURL, payload: "https://one.example")
        let a2 = HaloAction(id: dupID, label: "Two", kind: .openURL, payload: "https://two.example")
        let b1 = HaloAction(label: "Three", kind: .keyboardShortcut, payload: "cmd+t")

        prefs.setActionsBatch([
            "  com.apple.Safari  ": [a1, a2],
            "com.apple.Finder": [b1],
            "com.example.remove": [],
            "   ": [b1],
        ])

        XCTAssertEqual(changes, 1)

        let safariActions = prefs.actions(forBundleID: "com.apple.Safari")
        XCTAssertEqual(safariActions.map(\.label), ["One", "Two"])
        XCTAssertEqual(Set(safariActions.map(\.id)).count, 2)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [b1])
        XCTAssertTrue(prefs.actions(forBundleID: "com.example.remove").isEmpty)
        XCTAssertEqual(Set(prefs.actionBoundBundleIDs), ["com.apple.Safari", "com.apple.Finder"])

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Safari"), safariActions)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Finder"), [b1])
        XCTAssertTrue(reloaded.actions(forBundleID: "com.example.remove").isEmpty)
    }

    func test_setActionsBatch_noOpWhenUnchanged_andPrefersCanonicalKeyOverPaddedDuplicate() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let kept = HaloAction(label: "Kept", kind: .openFolder, payload: "~/Downloads")
        prefs.setActions([kept], forBundleID: "com.apple.Finder")

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        // Identical bindings and removing non-existent bundles emit zero notifications.
        prefs.setActionsBatch([
            "com.apple.Finder": [kept],
            "com.example.absent": [],
        ])
        XCTAssertEqual(changes, 0)

        // Canonical exact key takes precedence over leading or trailing whitespace duplicates.
        let exact = HaloAction(label: "Exact", kind: .openURL, payload: "https://exact.example")
        let paddedLeading = HaloAction(label: "Leading", kind: .openURL, payload: "https://leading.example")
        let paddedTrailing = HaloAction(label: "Trailing", kind: .openURL, payload: "https://trailing.example")
        prefs.setActionsBatch([
            " com.apple.Finder": [paddedLeading],
            "com.apple.Finder": [exact],
            "com.apple.Finder ": [paddedTrailing],
        ])
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [exact])
    }

    // MARK: - Batch 133 / Wave-52: Canonical key precedence in loadActionMap

    func test_loadActionMap_prefersCanonicalKeyOrderAndUUIDsOverPaddedDuplicatesAndPersistsRepair() throws {
        let defaults = freshDefaults()
        let collidingID = UUID()
        let c1 = HaloAction(id: collidingID, label: "Canonical 1", kind: .openURL, payload: "https://c1.example")
        let c2 = HaloAction(id: UUID(), label: "Canonical 2", kind: .openURL, payload: "https://c2.example")
        let c3 = HaloAction(id: UUID(), label: "Canonical 3", kind: .keyboardShortcut, payload: "cmd+l")

        let paddedUniqueID = UUID()
        let p1 = HaloAction(id: collidingID, label: "Padded Colliding", kind: .openURL, payload: "https://p1.example")
        let p2 = HaloAction(id: paddedUniqueID, label: "Padded Unique", kind: .openFolder, payload: "~/Downloads")
        let blankAction = HaloAction(id: UUID(), label: "Blank", kind: .openURL, payload: "https://blank.example")

        // Leading-space key sorts BEFORE canonical key in raw ASCII order.
        let rawMap: [String: [HaloAction]] = [
            " com.apple.Safari ": [p1, p2],
            "com.apple.Safari": [c1, c2, c3],
            "   ": [blankAction],
        ]
        defaults.set(try JSONEncoder().encode(rawMap), forKey: "halo.prefs.actionBindings.v1")

        let prefs = AppPreferences(defaults: defaults)
        let loaded = prefs.actions(forBundleID: "com.apple.Safari")

        XCTAssertEqual(prefs.actionBoundBundleIDs, ["com.apple.Safari"])
        XCTAssertEqual(loaded.count, 5)
        // Canonical actions MUST occupy the first 3 Action Arc slots with exact original UUIDs.
        XCTAssertEqual(Array(loaded.prefix(3)), [c1, c2, c3])
        XCTAssertEqual(loaded[0].id, collidingID)

        // Padded key's actions follow; colliding UUID is regenerated while non-colliding UUID is kept.
        XCTAssertEqual(loaded[3].label, "Padded Colliding")
        XCTAssertNotEqual(loaded[3].id, collidingID)
        XCTAssertEqual(loaded[4], p2)
        XCTAssertEqual(Set(loaded.map(\.id)).count, 5)

        // Persisted JSON is repaired to canonical key only.
        let persistedData = try XCTUnwrap(defaults.data(forKey: "halo.prefs.actionBindings.v1"))
        let persistedMap = try JSONDecoder().decode([String: [HaloAction]].self, from: persistedData)
        XCTAssertEqual(Array(persistedMap.keys), ["com.apple.Safari"])
        XCTAssertEqual(persistedMap["com.apple.Safari"], loaded)

        // Reloading from repaired storage stays stable.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Safari"), loaded)
    }

    // MARK: - Atomic Action Restore (Wave-71 Batch 172 F6)

    func test_restoreAction_insertsAtIndexAndClampsOutOfRange() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let a = HaloAction(label: "A", kind: .openURL, payload: "https://a.example")
        let b = HaloAction(label: "B", kind: .openURL, payload: "https://b.example")
        let c = HaloAction(label: "C", kind: .openURL, payload: "https://c.example")
        prefs.setActions([a, c], forBundleID: "com.apple.Finder")

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        XCTAssertTrue(prefs.restoreAction(b, at: 1, forBundleID: "com.apple.Finder"))
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [a, b, c])

        // Clamp negative and oversized indices cleanly.
        let first = HaloAction(label: "First", kind: .openFolder, payload: "~/Desktop")
        let last = HaloAction(label: "Last", kind: .openFolder, payload: "~/Downloads")
        XCTAssertTrue(prefs.restoreAction(first, at: -5, forBundleID: "com.example.clamp"))
        XCTAssertTrue(prefs.restoreAction(last, at: 99, forBundleID: "com.example.clamp"))
        XCTAssertEqual(prefs.actions(forBundleID: "com.example.clamp"), [first, last])

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Finder"), [a, b, c])
        XCTAssertEqual(reloaded.actions(forBundleID: "com.example.clamp"), [first, last])
    }

    func test_restoreAction_fullCapacityAndDuplicateID_areNoOps() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let a = HaloAction(label: "A", kind: .openURL, payload: "https://a.example")
        let b = HaloAction(label: "B", kind: .openURL, payload: "https://b.example")
        let c = HaloAction(label: "C", kind: .openURL, payload: "https://c.example")
        let extra = HaloAction(label: "Extra", kind: .openURL, payload: "https://extra.example")
        prefs.setActions([a, b], forBundleID: "com.apple.Finder")

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        // Duplicate ID is a no-op with zero notifications.
        XCTAssertFalse(prefs.restoreAction(a, at: 0, forBundleID: "com.apple.Finder"))
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [a, b])

        // Fill to capacity, then verify full-capacity restore is a no-op.
        XCTAssertTrue(prefs.restoreAction(c, at: 2, forBundleID: "com.apple.Finder"))
        XCTAssertEqual(changes, 1)
        XCTAssertFalse(prefs.restoreAction(extra, at: 0, forBundleID: "com.apple.Finder"))
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [a, b, c])

        // Blank bundle ID and non-positive capacity are also no-ops.
        XCTAssertFalse(prefs.restoreAction(extra, at: 0, forBundleID: "   "))
        XCTAssertFalse(prefs.restoreAction(extra, at: 0, forBundleID: "com.example.zero", capacity: 0))
        XCTAssertEqual(changes, 1)
    }

    func test_restoreActions_partialMergeUnderCapacity_andNoOpWhenFullOrDuplicate() {
        let defaults = freshDefaults()
        let prefs = AppPreferences(defaults: defaults)
        let a = HaloAction(label: "A", kind: .openURL, payload: "https://a.example")
        let b = HaloAction(label: "B", kind: .openURL, payload: "https://b.example")
        let c = HaloAction(label: "C", kind: .openURL, payload: "https://c.example")
        let d = HaloAction(label: "D", kind: .openURL, payload: "https://d.example")
        prefs.setActions([a], forBundleID: "com.apple.Safari")

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        // Duplicate-only restore returns false with zero notifications.
        XCTAssertFalse(prefs.restoreActions([a], forBundleID: "com.apple.Safari"))
        XCTAssertEqual(changes, 0)

        // Partial merge: skips duplicate `a`, inserts `b` and `c` up to default capacity (3), drops `d`.
        XCTAssertTrue(prefs.restoreActions([a, b, b, c, d], forBundleID: "com.apple.Safari"))
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari"), [a, b, c])

        // Full-capacity restore returns false with zero notifications.
        XCTAssertFalse(prefs.restoreActions([d], forBundleID: "com.apple.Safari"))
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari"), [a, b, c])

        // Custom capacity supports restoring legacy >3 lists when requested.
        XCTAssertTrue(prefs.restoreActions([d], forBundleID: "com.apple.Safari", capacity: 4))
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari"), [a, b, c, d])

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Safari"), [a, b, c, d])
    }
}
