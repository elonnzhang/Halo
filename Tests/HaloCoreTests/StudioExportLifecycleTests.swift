import XCTest
import HaloCore

final class StudioExportLifecycleTests: XCTestCase {
    func test_shouldCancelExportOnClose_exhaustive4CaseTruthTable() {
        var casesChecked = 0
        for isExporting in [false, true] {
            for hasActiveExportTask in [false, true] {
                casesChecked += 1
                let expected = isExporting || hasActiveExportTask
                XCTAssertEqual(
                    StudioExportLifecyclePolicy.shouldCancelExportOnClose(
                        isExporting: isExporting,
                        hasActiveExportTask: hasActiveExportTask
                    ),
                    expected,
                    "Mismatch for isExporting=\(isExporting), hasActiveExportTask=\(hasActiveExportTask)"
                )
            }
        }
        XCTAssertEqual(casesChecked, 4)
    }

    func test_shouldPublishExportFailure_exhaustive16CaseTruthTable() {
        var casesChecked = 0
        var publishedCount = 0
        for isCancellationError in [false, true] {
            for isWindowOpen in [false, true] {
                for isSameProfile in [false, true] {
                    for isSameFeedbackEpoch in [false, true] {
                        casesChecked += 1
                        let expected = !isCancellationError
                            && isWindowOpen
                            && isSameProfile
                            && isSameFeedbackEpoch
                        let actual = StudioExportLifecyclePolicy.shouldPublishExportFailure(
                            isCancellationError: isCancellationError,
                            isWindowOpen: isWindowOpen,
                            isSameProfile: isSameProfile,
                            isSameFeedbackEpoch: isSameFeedbackEpoch
                        )
                        if actual { publishedCount += 1 }
                        XCTAssertEqual(
                            actual,
                            expected,
                            "Mismatch for isCancellationError=\(isCancellationError), isWindowOpen=\(isWindowOpen), isSameProfile=\(isSameProfile), isSameFeedbackEpoch=\(isSameFeedbackEpoch)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 16)
        XCTAssertEqual(publishedCount, 1, "Only an active matching session's real (non-cancellation) error may publish")
    }
}
