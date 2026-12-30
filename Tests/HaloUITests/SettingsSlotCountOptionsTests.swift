import XCTest
@testable import HaloUI

final class SettingsSlotCountOptionsTests: XCTestCase {
    func test_standardSlotCountOptions_matchesExpectedEvenCounts() {
        XCTAssertEqual(SettingsSecondaryChromePolicy.standardSlotCountOptions, [4, 6, 8, 10, 12])
    }

    func test_evenSlotCounts_returnStandardFiveElementOptions() {
        for count in [4, 6, 8, 10, 12] {
            let options = SettingsSecondaryChromePolicy.slotCountOptions(including: count)
            XCTAssertEqual(
                options,
                [4, 6, 8, 10, 12],
                "Even slot count \(count) should return exact standard options without duplication"
            )
        }
    }

    func test_oddSlotCounts_returnSortedDeduplicatedSixElementOptions() {
        let expectedByOddCount: [(Int, [Int])] = [
            (5,  [4, 5, 6, 8, 10, 12]),
            (7,  [4, 6, 7, 8, 10, 12]),
            (9,  [4, 6, 8, 9, 10, 12]),
            (11, [4, 6, 8, 10, 11, 12]),
        ]

        for (oddCount, expected) in expectedByOddCount {
            let options = SettingsSecondaryChromePolicy.slotCountOptions(including: oddCount)
            XCTAssertEqual(options, expected, "Mismatch for odd slotCount=\(oddCount)")
            XCTAssertEqual(options.count, 6)
            XCTAssertEqual(Set(options).count, 6, "Options must not contain duplicates for \(oddCount)")
            XCTAssertEqual(options, options.sorted(), "Options must be strictly sorted for \(oddCount)")
            XCTAssertTrue(options.contains(oddCount), "Options must contain \(oddCount)")
        }
    }

    func test_outOfBoundsSlotCounts_clampToValidRangeCleanly() {
        for invalid in [Int.min, -5, 0, 3, 13, 99, Int.max] {
            let options = SettingsSecondaryChromePolicy.slotCountOptions(including: invalid)
            XCTAssertEqual(
                options,
                [4, 6, 8, 10, 12],
                "Out-of-bounds slotCount \(invalid) should clamp to 4...12 and match standard endpoints"
            )
        }
    }

    func test_everyValidSlotCountInRange_alwaysResolvesToIncludedSortedSegment() {
        for count in 4...12 {
            let options = SettingsSecondaryChromePolicy.slotCountOptions(including: count)
            XCTAssertTrue(options.contains(count))
            XCTAssertEqual(options, options.sorted())
            XCTAssertEqual(Set(options).count, options.count)
            XCTAssertTrue(options.allSatisfy { (4...12).contains($0) })
        }
    }
}
