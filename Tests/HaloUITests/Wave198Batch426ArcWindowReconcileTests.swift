import Combine
import XCTest
import HaloCore
@testable import HaloUI

/// Tests for `HaloState.reconcileArcWindowIndex` and
/// `HaloState.updateActiveArcWindows` title-aware reconciliation across both
/// keyboard selection (`arcSelectedWindowIndex`) and pointer hover
/// (`arcHoverWindowIndex`), with zero `NSPanel` allocations.
@MainActor
final class Wave198Batch426ArcWindowReconcileTests: XCTestCase {
    private let bundleID = "com.test.mail"
    private let slot = 2

    private enum HighlightMode: CaseIterable {
        case keyboardSelection
        case pointerHover
    }

    private func makeState(with windows: [AppWindowSummary]) -> HaloState {
        let state = HaloState()
        state.slotCount = 8
        state.phase = .hovering(slot)
        state.showArc(
            ActiveArc(
                slotIndex: slot,
                bundleID: bundleID,
                appName: "Mail",
                chips: [
                    .builtin(.quit),
                    .builtin(.fullscreenToggle),
                    .builtin(.hide),
                    .emptyCustom,
                ],
                appIsFullscreen: false,
                axGranted: true
            )
        )
        state.updateActiveArcWindows(windows, forBundleID: bundleID, slotIndex: slot)
        return state
    }

    private func setHighlight(_ index: Int, mode: HighlightMode, on state: HaloState) {
        switch mode {
        case .keyboardSelection:
            state.arcSelectedWindowIndex = index
        case .pointerHover:
            state.arcHoverWindowIndex = index
        }
    }

    private func assertHighlight(
        _ expectedIndex: Int?,
        expectedTitle: String? = nil,
        mode: HighlightMode,
        on state: HaloState,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        switch mode {
        case .keyboardSelection:
            XCTAssertEqual(state.arcSelectedWindowIndex, expectedIndex, file: file, line: line)
            XCTAssertNil(state.arcHoverWindowIndex, file: file, line: line)
        case .pointerHover:
            XCTAssertEqual(state.arcHoverWindowIndex, expectedIndex, file: file, line: line)
            XCTAssertNil(state.arcSelectedWindowIndex, file: file, line: line)
        }
        XCTAssertEqual(state.activeArcWindowIndex, expectedIndex, file: file, line: line)
        if let expectedTitle {
            XCTAssertEqual(state.selectedArcWindow?.title, expectedTitle, file: file, line: line)
        } else if expectedIndex == nil {
            XCTAssertNil(state.selectedArcWindow, file: file, line: line)
        }
    }

    private func win(_ id: Int, _ title: String, minimized: Bool = false) -> AppWindowSummary {
        AppWindowSummary(id: id, title: title, isMinimized: minimized)
    }

    // MARK: - 1. Earlier window closes (index left-shift)

    func test_earlierWindowCloses_followsTitleLeftShiftForBothSelectionAndHover() {
        for mode in HighlightMode.allCases {
            let initial = [win(0, "Compose"), win(1, "Inbox"), win(2, "Settings")]
            let state = makeState(with: initial)
            setHighlight(1, mode: mode, on: state)
            assertHighlight(1, expectedTitle: "Inbox", mode: mode, on: state)

            // Positional AX indices re-number 0, 1 after "Compose" closes.
            let updated = [win(0, "Inbox"), win(1, "Settings")]
            state.updateActiveArcWindows(updated, forBundleID: bundleID, slotIndex: slot)

            assertHighlight(0, expectedTitle: "Inbox", mode: mode, on: state)
        }
    }

    // MARK: - 2. New window prepended (index right-shift)

    func test_newWindowPrepended_followsTitleRightShiftForBothSelectionAndHover() {
        for mode in HighlightMode.allCases {
            let initial = [win(0, "Inbox"), win(1, "Settings")]
            let state = makeState(with: initial)
            setHighlight(0, mode: mode, on: state)
            assertHighlight(0, expectedTitle: "Inbox", mode: mode, on: state)

            // Positional AX indices re-number 0, 1, 2 after "Compose" opens at front.
            let updated = [win(0, "Compose"), win(1, "Inbox"), win(2, "Settings")]
            state.updateActiveArcWindows(updated, forBundleID: bundleID, slotIndex: slot)

            assertHighlight(1, expectedTitle: "Inbox", mode: mode, on: state)
        }
    }

    // MARK: - 3. Focused / hovered window closes and successor inherits positional id

    func test_highlightedWindowClosesAndSuccessorTakesPositionalID_clearsToNil() {
        for mode in HighlightMode.allCases {
            let initial = [win(0, "Compose"), win(1, "Inbox"), win(2, "Settings"), win(3, "Logs")]
            let state = makeState(with: initial)
            setHighlight(1, mode: mode, on: state)
            assertHighlight(1, expectedTitle: "Inbox", mode: mode, on: state)

            // "Inbox" closes; "Settings" shifts into positional id 1.
            let updated = [win(0, "Compose"), win(1, "Settings"), win(2, "Logs")]
            state.updateActiveArcWindows(updated, forBundleID: bundleID, slotIndex: slot)

            // Must clear to nil rather than jumping onto "Settings".
            assertHighlight(nil, mode: mode, on: state)
        }
    }

    // MARK: - 4. Whitespace-trimmed title matching

    func test_whitespaceTrimmedTitleMatching_tracksWindowForBothSelectionAndHover() {
        for mode in HighlightMode.allCases {
            let initial = [win(0, "Compose"), win(1, "  Inbox \n\t"), win(2, "Settings")]
            let state = makeState(with: initial)
            setHighlight(1, mode: mode, on: state)

            let updated = [win(0, "Inbox"), win(1, "Settings")]
            state.updateActiveArcWindows(updated, forBundleID: bundleID, slotIndex: slot)

            assertHighlight(0, expectedTitle: "Inbox", mode: mode, on: state)
        }

        // Exact (id, normalizedTitle) match also trims both sides.
        let exact = HaloState.reconcileArcWindowIndex(
            previousWindow: win(7, "  Project Notes \n"),
            in: [win(0, "Other"), win(7, "\tProject Notes  ")],
            displayedCount: 2
        )
        XCTAssertEqual(exact, 1)
    }

    // MARK: - 5. Duplicate-title closest-id tie-breaking & Int.min / Int.max overflow safety

    func test_duplicateTitles_breaksTieByClosestIDAndEarliestIndex() {
        // Two "Untitled" windows: id 10 (index 0) and id 4 (index 1); previous id was 5 -> closer to 4 (dist 1 vs 5).
        for mode in HighlightMode.allCases {
            let initial = [win(1, "Alpha"), win(5, "Untitled"), win(9, "Beta")]
            let state = makeState(with: initial)
            setHighlight(1, mode: mode, on: state)

            let updated = [win(10, "Untitled"), win(4, "Untitled"), win(9, "Beta")]
            state.updateActiveArcWindows(updated, forBundleID: bundleID, slotIndex: slot)

            assertHighlight(1, expectedTitle: "Untitled", mode: mode, on: state)
            XCTAssertEqual(state.selectedArcWindow?.id, 4)
        }

        // Exact distance tie (id 3 vs id 7 from previous id 5, both distance 2) picks earliest index (0).
        let exactTie = HaloState.reconcileArcWindowIndex(
            previousWindow: win(5, "Untitled"),
            in: [win(3, "Untitled"), win(7, "Untitled"), win(9, "Other")],
            displayedCount: 3
        )
        XCTAssertEqual(exactTie, 0)
    }

    func test_duplicateTitles_extremeIntMinAndIntMaxIDsDoNotOverflow() {
        // Previous id = Int.min; candidates at Int.max (distance UInt.max) vs 0 (distance 2^63).
        // Must pick 0 (index 1) without trapping on signed subtraction overflow.
        let fromMin = HaloState.reconcileArcWindowIndex(
            previousWindow: win(Int.min, "Dup"),
            in: [win(Int.max, "Dup"), win(0, "Dup")],
            displayedCount: 2
        )
        XCTAssertEqual(fromMin, 1)

        // Previous id = Int.max; candidates at Int.min (distance UInt.max) vs Int.max - 1 (distance 1).
        let fromMax = HaloState.reconcileArcWindowIndex(
            previousWindow: win(Int.max, "Dup"),
            in: [win(Int.min, "Dup"), win(Int.max - 1, "Dup")],
            displayedCount: 2
        )
        XCTAssertEqual(fromMax, 1)

        // Symmetric full-range tie: previous id = 0; Int.min (2^63) vs Int.max (2^63 - 1) -> Int.max is strictly closer by 1.
        let fromZero = HaloState.reconcileArcWindowIndex(
            previousWindow: win(0, "Dup"),
            in: [win(Int.min, "Dup"), win(Int.max, "Dup")],
            displayedCount: 2
        )
        XCTAssertEqual(fromZero, 1)
    }

    // MARK: - 6. Empty-title id fallback

    func test_emptyTitle_fallsBackToIDMatchForBothSelectionAndHover() {
        for mode in HighlightMode.allCases {
            let initial = [win(10, "Alpha"), win(20, "   \n\t "), win(30, "Gamma")]
            let state = makeState(with: initial)
            setHighlight(1, mode: mode, on: state)

            // Window id 20 moved to index 2 and acquired a title (or stayed untitled).
            let updated = [win(10, "Alpha"), win(30, "Gamma"), win(20, "Loaded Title")]
            state.updateActiveArcWindows(updated, forBundleID: bundleID, slotIndex: slot)

            assertHighlight(2, expectedTitle: "Loaded Title", mode: mode, on: state)
            XCTAssertEqual(state.selectedArcWindow?.id, 20)
        }

        // Empty-title previous window whose id disappeared clears to nil.
        let missing = HaloState.reconcileArcWindowIndex(
            previousWindow: win(20, ""),
            in: [win(10, ""), win(30, "")],
            displayedCount: 2
        )
        XCTAssertNil(missing)
    }

    // MARK: - 7. Stable-ID reorder

    func test_stableIDReorder_preservesWindowForBothSelectionAndHover() {
        for mode in HighlightMode.allCases {
            let initial = [win(100, "First"), win(101, "Second"), win(102, "Third")]
            let state = makeState(with: initial)
            setHighlight(0, mode: mode, on: state)

            let reordered = [win(102, "Third"), win(101, "Second"), win(100, "First")]
            state.updateActiveArcWindows(reordered, forBundleID: bundleID, slotIndex: slot)

            assertHighlight(2, expectedTitle: "First", mode: mode, on: state)
            XCTAssertEqual(state.selectedArcWindow?.id, 100)
        }
    }

    // MARK: - 8. Dropping below 2 displayed windows & overflow beyond maxDisplayedWindows

    func test_droppingBelowTwoWindows_clearsBothSelectionAndHover() {
        for mode in HighlightMode.allCases {
            let initial = [win(0, "Compose"), win(1, "Inbox")]
            let state = makeState(with: initial)
            setHighlight(1, mode: mode, on: state)

            state.updateActiveArcWindows([win(0, "Inbox")], forBundleID: bundleID, slotIndex: slot)
            assertHighlight(nil, mode: mode, on: state)
        }

        XCTAssertNil(
            HaloState.reconcileArcWindowIndex(
                previousWindow: win(0, "Inbox"),
                in: [win(0, "Inbox")],
                displayedCount: 1
            )
        )
        XCTAssertNil(
            HaloState.reconcileArcWindowIndex(
                previousWindow: win(0, "Inbox"),
                in: [win(0, "Inbox"), win(1, "Settings")],
                displayedCount: 1
            )
        )
        XCTAssertNil(
            HaloState.reconcileArcWindowIndex(
                previousWindow: win(0, "Inbox"),
                in: [],
                displayedCount: 0
            )
        )
    }

    func test_windowPushedPastMaxDisplayedWindows_clearsToNil() {
        let maxDisplayed = WindowSwitcher.maxDisplayedWindows
        XCTAssertEqual(maxDisplayed, 5)
        for mode in HighlightMode.allCases {
            let initial = (0..<maxDisplayed).map { win($0, "Window \($0)") }
            let state = makeState(with: initial)
            setHighlight(maxDisplayed - 1, mode: mode, on: state)
            assertHighlight(maxDisplayed - 1, expectedTitle: "Window 4", mode: mode, on: state)

            // Prepending a new window pushes "Window 4" to index 5 (outside displayed prefix).
            let updated = [win(0, "New Front")] + (0..<maxDisplayed).map { win($0 + 1, "Window \($0)") }
            state.updateActiveArcWindows(updated, forBundleID: bundleID, slotIndex: slot)

            assertHighlight(nil, mode: mode, on: state)
        }
    }

    // MARK: - 9. Combine stream stays glitch-free (no transient nil on live shift)

    func test_liveShift_combineActiveWindowStreamEmitsDirectTransitionWithoutTransientNil() {
        for mode in HighlightMode.allCases {
            let initial = [win(0, "Compose"), win(1, "Inbox"), win(2, "Settings")]
            let state = makeState(with: initial)
            setHighlight(1, mode: mode, on: state)

            var observed: [Int?] = []
            let cancellable = Publishers.CombineLatest(
                state.$arcSelectedWindowIndex,
                state.$arcHoverWindowIndex
            )
            .map { $0 ?? $1 }
            .removeDuplicates()
            .sink { observed.append($0) }
            defer { cancellable.cancel() }

            XCTAssertEqual(observed, [1])

            // Left shift: 1 -> 0 directly, never passing through nil.
            state.updateActiveArcWindows([win(0, "Inbox"), win(1, "Settings")], forBundleID: bundleID, slotIndex: slot)
            XCTAssertEqual(observed, [1, 0])

            // Unrelated trailing window change keeps index 0 with zero extra emissions.
            state.updateActiveArcWindows([win(0, "Inbox"), win(1, "Settings"), win(2, "Logs")], forBundleID: bundleID, slotIndex: slot)
            XCTAssertEqual(observed, [1, 0])
        }
    }
}
