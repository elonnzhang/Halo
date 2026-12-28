import XCTest
@testable import HaloUI

final class HoneycombEntrySuppressionTests: XCTestCase {
    func test_shouldClearEntrySuppression_exhaustiveTruthTable() {
        let generationPairs: [(current: UInt64, task: UInt64, matches: Bool)] = [
            (0, 0, true),
            (1, 1, true),
            (UInt64.max, UInt64.max, true),
            (2, 1, false),
            (1, 2, false),
            (0, UInt64.max, false),
        ]

        for isTaskCancelled in [false, true] {
            for pair in generationPairs {
                for isGridMode in [false, true] {
                    let expected = !isTaskCancelled && pair.matches && isGridMode
                    let actual = HoneycombGridView.shouldClearEntrySuppression(
                        isTaskCancelled: isTaskCancelled,
                        currentGeneration: pair.current,
                        taskGeneration: pair.task,
                        isGridMode: isGridMode
                    )
                    XCTAssertEqual(
                        actual,
                        expected,
                        "isTaskCancelled=\(isTaskCancelled), current=\(pair.current), task=\(pair.task), isGridMode=\(isGridMode)"
                    )
                }
            }
        }
    }
}
