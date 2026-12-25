import XCTest
import HaloCore

final class StudioThemeTests: XCTestCase {
    private let app = AppRef(bundleID: "org.example.browser", name: "Browser")

    func testAgentPatchIsScopedToTheOriginalAppAndSkipsLockedBackground() throws {
        var theme = StudioTheme()
        theme.picture = UUID()
        theme.backdrop = .image
        theme.petals["org.example.hidden"] = .init()
        let request = try StudioRequest(text: "Make Browser gold", theme: theme, locked: [.background], apps: [nil, app])
        XCTAssertTrue(request.prompt.contains("Make slot-1 gold"))
        XCTAssertFalse(request.prompt.contains("org.example"))
        XCTAssertFalse(request.prompt.contains(try XCTUnwrap(theme.picture).uuidString))
        let patch = Data(##"{"version":1,"changes":[{"layer":"slot","target":"slot-1","color":"#EFC154","mount":"drop"},{"layer":"background","style":"pond"},{"layer":"agents","visible":true,"filter":"needsInput"}]}"##.utf8)
        let result = try request.applying(patch)
        XCTAssertEqual(result.changed, [.wheel, .widgets])
        XCTAssertEqual(result.skipped, [.background])
        XCTAssertEqual(result.theme.petals[app.bundleID]?.color, "#EFC154")
        XCTAssertTrue(result.theme.agents.visible && result.theme.waitingOnly)
        XCTAssertEqual(result.theme.backdrop, .image)
        XCTAssertEqual(result.theme.picture, theme.picture)
        var draft = StudioDraft(theme: theme)
        draft.edit(result.theme)
        draft.undo()
        XCTAssertEqual(draft.theme, theme)
        XCTAssertFalse(draft.canUndo)
    }

    func testRejectsWholePatchOnUnknownKeysTargetsTypesOrUnsafeValues() throws {
        let request = try StudioRequest(text: "test", theme: .init(), locked: [], apps: [app, nil])
        for change in [
            ##"{"layer":"slot","target":"slot-1","length":1}"##,
            ##"{"layer":"slot","target":"org.example.browser"}"##,
            ##"{"layer":"clock","x":1.1}"##,
            ##"{"layer":"clock","visible":1}"##,
            ##"{"layer":"clock","path":"file"}"##,
            ##"{"layer":"wheel","command":"example"}"##,
            ##"{"layer":"wheel","shape":"unsupported"}"##,
            ##"{"layer":"wheel","color":"#ABCD"}"##,
            ##"{"layer":"background","style":"image"}"##,
            ##"{"layer":"background","dim":null}"##,
            ##"{"layer":"agents","filter":"history"}"##,
            ##"{"layer":"other"}"##
        ] {
            let data = Data("{\"version\":1,\"changes\":[{\"layer\":\"wheel\",\"shape\":\"leaf\"},\(change)]}".utf8)
            XCTAssertThrowsError(try request.applying(data), change)
        }
        XCTAssertThrowsError(try request.applying(Data(##"{"version":true,"changes":[]}"##.utf8)))
    }

    func testDragIsOneUndoStepAndApplyingIsIndependentOfHistory() {
        var draft = StudioDraft(theme: .init())
        var theme = draft.theme
        theme.shape = .leaf
        draft.edit(theme)
        draft.markApplied()
        let applied = draft.theme
        for value in [0.1, 0.4, 0.8] {
            theme.curve = value
            draft.edit(theme, coalescing: "curve")
        }
        draft.endGesture()
        draft.undo()
        XCTAssertEqual(draft.theme, applied)
        XCTAssertFalse(draft.modified)
        draft.redo()
        XCTAssertEqual(draft.theme.curve, 0.8)
        draft.undo()
        draft.edit(StudioTheme())
        XCTAssertFalse(draft.canRedo)
        XCTAssertEqual(draft.applied, applied)
    }

    func testBackgroundAndPetalEditsAreScopedAndUndoRestoresAssetsAndLocks() throws {
        let other = AppRef(bundleID: "org.example.notes", name: "Notes")
        let picID = UUID()
        var initial = StudioTheme()
        initial.shape = .leaf
        initial.backdrop = .image
        initial.picture = picID
        var notesPetal = StudioTheme.Petal()
        notesPetal.color = "#4A90E2"
        notesPetal.mount = .tile
        initial.petals[other.bundleID] = notesPetal

        // Background-only patch leaves petals & wheel shape untouched.
        let bgReq = try StudioRequest(text: "Switch background to pond", theme: initial, locked: [], apps: [app, other])
        let bgRes = try bgReq.applying(Data(#"{"version":1,"changes":[{"layer":"background","style":"pond","dim":0.2}]}"#.utf8))
        XCTAssertEqual(bgRes.changed, [.background])
        XCTAssertEqual(bgRes.theme.shape, .leaf)
        XCTAssertEqual(bgRes.theme.petals, initial.petals)
        XCTAssertEqual(bgRes.theme.picture, picID)

        // Petal-only patch leaves background & sibling petals untouched.
        let petalReq = try StudioRequest(text: "Style Browser", theme: bgRes.theme, locked: [], apps: [app, other])
        let petalRes = try petalReq.applying(Data(##"{"version":1,"changes":[{"layer":"slot","target":"slot-0","color":"#EDBB4E","mount":"drop"}]}"##.utf8))
        XCTAssertEqual(petalRes.changed, [.wheel])
        XCTAssertEqual(petalRes.theme.backdrop, .pond)
        XCTAssertEqual(petalRes.theme.petals[other.bundleID], notesPetal)
        XCTAssertEqual(petalRes.theme.petals[app.bundleID]?.color, "#EDBB4E")

        // Undo preserves locks and restores previous asset reference cleanly.
        var draft = StudioDraft(theme: initial)
        draft.locks.insert(.background)
        draft.edit(bgRes.theme)
        draft.edit(petalRes.theme)
        draft.undo()
        XCTAssertEqual(draft.theme, bgRes.theme)
        XCTAssertEqual(draft.locks, [.background])
        draft.undo()
        XCTAssertEqual(draft.theme, initial)
        XCTAssertEqual(draft.theme.picture, picID)
        XCTAssertFalse(draft.modified)
    }

    func testDraftHistorySharesBoundedStudioHistorySemantics() {
        var draft = StudioDraft(theme: .init())
        for step in 1...65 {
            var next = StudioTheme()
            next.color = String(format: "#%02X%02X%02X", step, step, step)
            draft.edit(next)
        }
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)

        // StudioHistory keeps at most 60 entries: the oldest edits are evicted.
        for _ in 0..<60 { draft.undo() }
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)
        XCTAssertEqual(draft.theme.color, "#050505")

        draft.redo()
        XCTAssertEqual(draft.theme.color, "#060606")
        draft.edit(StudioTheme())
        XCTAssertFalse(draft.canRedo)
    }

    func testReferencedAssetIDsCoversAllCombinations() {
        var theme = StudioTheme()
        XCTAssertTrue(theme.referencedAssetIDs.isEmpty)
        XCTAssertEqual(theme.assets, theme.referencedAssetIDs)

        let picID = UUID()
        let texID = UUID()

        theme.picture = picID
        XCTAssertEqual(theme.referencedAssetIDs, [picID])

        theme.picture = nil
        theme.texture = texID
        XCTAssertEqual(theme.referencedAssetIDs, [texID])

        theme.picture = picID
        XCTAssertEqual(theme.referencedAssetIDs, [picID, texID])

        theme.texture = picID
        XCTAssertEqual(theme.referencedAssetIDs, [picID])
        XCTAssertEqual(theme.referencedAssetIDs.count, 1)
    }

    func testOrphanAssetIDsPlanning() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()

        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [], referenced: []), [])
        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [], referenced: [a]), [])
        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [a, b], referenced: [a, b]), [])
        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [a, b, c], referenced: [b]), [a, c])
        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [a, b], referenced: [b, c, d]), [a])
        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [a, b], referenced: []), [a, b])
    }

    func testStudioHistoryAllSnapshotsAcrossPushUndoRedoClear() {
        var history = StudioHistory<StudioTheme>()
        XCTAssertTrue(history.allSnapshots.isEmpty)

        let pic0 = UUID()
        let pic1 = UUID()
        let pic2 = UUID()

        var s0 = StudioTheme()
        s0.picture = pic0
        var s1 = StudioTheme()
        s1.picture = pic1
        var s2 = StudioTheme()
        s2.picture = pic2

        history.record(s0)
        history.record(s1)
        XCTAssertEqual(history.allSnapshots, [s0, s1])

        // Undo s2 -> s1 moves s2 onto redo stack; both undo and redo snapshots stay reachable.
        XCTAssertEqual(history.undo(current: s2), s1)
        XCTAssertEqual(history.allSnapshots, [s0, s2])
        let reachableAfterOneUndo = Set(history.allSnapshots.flatMap(\.referencedAssetIDs))
        XCTAssertEqual(reachableAfterOneUndo, [pic0, pic2])

        // Undo s1 -> s0 moves s1 onto redo stack; chronological order is preserved.
        XCTAssertEqual(history.undo(current: s1), s0)
        XCTAssertEqual(history.allSnapshots, [s1, s2])

        // Redo s0 -> s1 restores s0 to undo stack while keeping s2 on redo stack.
        XCTAssertEqual(history.redo(current: s0), s1)
        XCTAssertEqual(history.allSnapshots, [s0, s2])

        // Recording a new edit drops the redo stack (s2).
        history.record(s1)
        XCTAssertEqual(history.allSnapshots, [s0, s1])

        // Clearing empties all retained snapshots.
        history.clear()
        XCTAssertTrue(history.allSnapshots.isEmpty)
    }
}
