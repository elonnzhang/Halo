import XCTest
import HaloCore

final class StudioHistoryTests: XCTestCase {
    func testInitialStateIsEmpty() {
        var history = StudioHistory<String>()
        XCTAssertEqual(history.maxEntries, StudioHistory<String>.defaultMaxEntries)
        XCTAssertEqual(history.maxEntries, 60)
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.undoCount, 0)
        XCTAssertEqual(history.redoCount, 0)
        XCTAssertNil(history.undo(current: "initial"))
        XCTAssertNil(history.redo(current: "initial"))
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
    }

    func testRecordUndoRedoFullFlow() {
        var history = StudioHistory<StudioTheme>()
        let s0 = StudioTheme()
        var s1 = s0
        s1.shape = .leaf
        s1.picture = UUID()
        var s2 = s1
        s2.color = "#EFC154"
        s2.backdrop = .pond

        var current = s0
        history.record(current)
        current = s1
        history.record(current)
        current = s2

        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.undoCount, 2)
        XCTAssertEqual(history.redoCount, 0)

        // Undo s2 -> s1
        current = history.undo(current: current)!
        XCTAssertEqual(current, s1)
        XCTAssertEqual(current.picture, s1.picture)
        XCTAssertTrue(history.canUndo)
        XCTAssertTrue(history.canRedo)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.redoCount, 1)

        // Undo s1 -> s0
        current = history.undo(current: current)!
        XCTAssertEqual(current, s0)
        XCTAssertFalse(history.canUndo)
        XCTAssertTrue(history.canRedo)
        XCTAssertEqual(history.undoCount, 0)
        XCTAssertEqual(history.redoCount, 2)

        // Extra undo at bottom is a no-op
        XCTAssertNil(history.undo(current: current))
        XCTAssertEqual(history.redoCount, 2)

        // Redo s0 -> s1 -> s2
        current = history.redo(current: current)!
        XCTAssertEqual(current, s1)
        current = history.redo(current: current)!
        XCTAssertEqual(current, s2)
        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.undoCount, 2)
        XCTAssertEqual(history.redoCount, 0)

        // Extra redo at top is a no-op
        XCTAssertNil(history.redo(current: current))
        XCTAssertEqual(history.undoCount, 2)
    }

    func testConsecutiveDuplicateSnapshotsAreDeduplicated() {
        var history = StudioHistory<String>()
        history.record("A")
        history.record("A")
        history.record("A")
        XCTAssertEqual(history.undoCount, 1)

        // Non-consecutive repeat (A -> B -> A) is preserved
        history.record("B")
        history.record("B")
        history.record("A")
        XCTAssertEqual(history.undoCount, 3)

        XCTAssertEqual(history.undo(current: "C"), "A")
        XCTAssertEqual(history.undo(current: "A"), "B")
        XCTAssertEqual(history.undo(current: "B"), "A")
        XCTAssertNil(history.undo(current: "A"))
    }

    func testNewEditAfterUndoTruncatesRedoStack() {
        var history = StudioHistory<Int>()
        history.record(0)
        history.record(1)
        history.record(2)

        let undone = history.undo(current: 3)
        XCTAssertEqual(undone, 2)
        XCTAssertTrue(history.canRedo)
        XCTAssertEqual(history.redoCount, 1)

        // Recording a new edit from 2 -> 99 discards redo stack [3]
        history.record(2)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.redoCount, 0)
        XCTAssertNil(history.redo(current: 99))
        XCTAssertEqual(history.undo(current: 99), 2)
    }

    func testDuplicateRecordAfterUndoStillTruncatesRedoStack() {
        var history = StudioHistory<String>()
        history.record("A")
        history.record("B")

        XCTAssertEqual(history.undo(current: "C"), "B")
        XCTAssertTrue(history.canRedo)

        // Even if the recorded snapshot matches past.last, redo branch must be dropped
        history.record("A")
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.undoCount, 1)
    }

    func testExceedingMaxEntriesDropsOldestSnapshots() {
        var history = StudioHistory<Int>(maxEntries: 3)
        XCTAssertEqual(history.maxEntries, 3)

        for value in 0..<5 {
            history.record(value)
        }

        XCTAssertEqual(history.undoCount, 3)
        XCTAssertEqual(history.undo(current: 5), 4)
        XCTAssertEqual(history.undo(current: 4), 3)
        XCTAssertEqual(history.undo(current: 3), 2)
        XCTAssertNil(history.undo(current: 2), "oldest entries 0 and 1 must have been evicted")
    }

    func testNonPositiveMaxEntriesClampsToOne() {
        var history = StudioHistory<Int>(maxEntries: 0)
        XCTAssertEqual(history.maxEntries, 1)

        history.record(10)
        history.record(20)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.undo(current: 30), 20)
        XCTAssertNil(history.undo(current: 20))
    }

    func testClearResetsUndoAndRedoStacks() {
        var history = StudioHistory<String>()
        history.record("A")
        history.record("B")
        _ = history.undo(current: "C")
        XCTAssertTrue(history.canUndo)
        XCTAssertTrue(history.canRedo)

        history.clear()
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.undoCount, 0)
        XCTAssertEqual(history.redoCount, 0)
        XCTAssertNil(history.undo(current: "B"))
        XCTAssertNil(history.redo(current: "B"))

        // Stack remains usable after clear
        history.record("X")
        XCTAssertEqual(history.undo(current: "Y"), "X")
    }

    func testValueSemanticsAndEquatable() {
        var a = StudioHistory<Int>(maxEntries: 10)
        a.record(1)
        a.record(2)
        var b = a
        XCTAssertEqual(a, b)

        _ = b.undo(current: 3)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a.undoCount, 2)
        XCTAssertEqual(b.undoCount, 1)
    }

    func testHasEffectiveUndoCoversEmptySingleMultiAndMaxEntriesOne() {
        // Empty history has no effective undo.
        var history = StudioHistory<String>()
        XCTAssertFalse(history.hasEffectiveUndo(from: "A"))

        // Single entry matching current: raw `canUndo` is true, but effective undo is false.
        history.record("A")
        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.hasEffectiveUndo(from: "A"))

        // Single entry differing from current: effective undo is true.
        XCTAssertTrue(history.hasEffectiveUndo(from: "B"))

        // Multi-entry stack where top matches current: earlier entry beneath makes undo effective.
        history.record("B")
        XCTAssertEqual(history.undoCount, 2)
        XCTAssertTrue(history.hasEffectiveUndo(from: "B"))
        XCTAssertTrue(history.hasEffectiveUndo(from: "C"))

        // maxEntries == 1 eviction: once earlier entry is evicted, matching lone top is not effective.
        var bounded = StudioHistory<String>(maxEntries: 1)
        bounded.record("A")
        bounded.record("B")
        XCTAssertEqual(bounded.undoCount, 1)
        XCTAssertFalse(bounded.hasEffectiveUndo(from: "B"))
        XCTAssertTrue(bounded.hasEffectiveUndo(from: "C"))
        XCTAssertTrue(bounded.hasEffectiveUndo(from: "A"))
    }
}
