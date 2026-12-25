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

    // MARK: Fallback wheel (no app delegate)

    /// An unresolved snapshot reports 0 slots, which `HaloState.slotCount`
    /// rejects; onboarding must never pass this through unclamped.
    func testEmptySnapshotHasNoSlots() {
        XCTAssertEqual(WheelSlotSnapshot(configuredSlotCount: 8, slots: []).displaySlotCount, 0)
    }

    /// Onboarding's fallback resolves a wheel from prefs alone (no usage,
    /// no running apps); every slot source must still yield 1...36 slots.
    func testFallbackResolveWithoutDataYieldsUsableSlotCount() {
        for source in [ProfileSlotSource.usageAndPins, .runningDockApps] {
            for configured in [0, 4, 8, 12, 99] {
                for pins in [[String?](), ["com.apple.finder", nil]] {
                    let snapshot = WheelSlotResolver.resolve(
                        slotCount: configured,
                        frequencyProfile: .balanced,
                        pinnedBundleIDs: pins,
                        usageRecords: [],
                        identityOverride: { _ in nil },
                        appRef: { AppRef(bundleID: $0, name: $0) },
                        extractColor: { _ in nil },
                        slotSource: source
                    )
                    XCTAssertTrue((1...WheelSlotResolver.maxDynamicSlotCount).contains(snapshot.displaySlotCount),
                                  "source=\(source) configured=\(configured) pins=\(pins)")
                    XCTAssertEqual(snapshot.slots.map(\.index), Array(0..<snapshot.displaySlotCount))
                }
            }
        }
    }
}
