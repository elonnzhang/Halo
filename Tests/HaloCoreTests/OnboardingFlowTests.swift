import XCTest
@testable import HaloCore

final class OnboardingFlowTests: XCTestCase {
    func testAllStepsWhenAccessibilityNotGranted() {
        let flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertEqual(flow.steps, OnboardingStep.allCases)
        XCTAssertEqual(flow.step, .intro)
        XCTAssertTrue(flow.isFirst)
        XCTAssertFalse(flow.isLast)
    }

    func testPermissionStepDroppedWhenAlreadyTrusted() {
        let flow = OnboardingFlow(accessibilityTrusted: true)
        XCTAssertFalse(flow.steps.contains(.permission))
        XCTAssertEqual(flow.stepCount, OnboardingStep.allCases.count - 1)
        XCTAssertEqual(flow.steps.last, .finish)
    }

    func testNextAndBackStayInBounds() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertFalse(flow.back())
        XCTAssertEqual(flow.step, .intro)

        for _ in 1..<flow.stepCount { XCTAssertTrue(flow.next()) }
        XCTAssertEqual(flow.step, .finish)
        XCTAssertTrue(flow.isLast)
        XCTAssertFalse(flow.next())
        XCTAssertEqual(flow.step, .finish)

        XCTAssertTrue(flow.back())
        XCTAssertEqual(flow.step, .permission)
    }

    func testGoToSkipsMissingStep() {
        var flow = OnboardingFlow(accessibilityTrusted: true)
        XCTAssertFalse(flow.go(to: .permission))
        XCTAssertEqual(flow.step, .intro)
        XCTAssertTrue(flow.go(to: .tour))
        XCTAssertEqual(flow.step, .tour)
    }

    func testInteractiveStepPendingUntilCompleted() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        XCTAssertFalse(flow.isCurrentStepPending, "intro is not interactive")
        flow.go(to: .summon)
        XCTAssertTrue(flow.isCurrentStepPending)
        flow.markCompleted(.summon)
        XCTAssertFalse(flow.isCurrentStepPending)
        XCTAssertTrue(flow.isCompleted(.summon))
    }

    func testAimCompletesAfterRequiredHitsAndCaps() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        for hit in 1..<OnboardingFlow.aimHitsRequired {
            flow.recordAimHit()
            XCTAssertEqual(flow.aimHits, hit)
            XCTAssertFalse(flow.isCompleted(.aim))
        }
        flow.recordAimHit()
        XCTAssertTrue(flow.isCompleted(.aim))
        flow.recordAimHit()
        XCTAssertEqual(flow.aimHits, OnboardingFlow.aimHitsRequired)
    }

    func testResetCompletion() {
        var flow = OnboardingFlow(accessibilityTrusted: false)
        flow.markCompleted(.summon)
        for _ in 0..<OnboardingFlow.aimHitsRequired { flow.recordAimHit() }

        flow.resetCompletion(.summon)
        XCTAssertFalse(flow.isCompleted(.summon))
        XCTAssertTrue(flow.isCompleted(.aim), "other steps untouched")

        flow.resetCompletion(.aim)
        XCTAssertFalse(flow.isCompleted(.aim))
        XCTAssertEqual(flow.aimHits, 0)
    }
}
