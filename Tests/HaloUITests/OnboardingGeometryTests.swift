import AppKit
import XCTest
import HaloCore
@testable import HaloUI

final class OnboardingGeometryTests: XCTestCase {
    private let accuracy: CGFloat = 0.0001

    func testRingStartsAtTwelveAndRunsClockwise() {
        let points = OnboardingGeometry.ringOffsets(count: 4, radius: 100)
        XCTAssertEqual(points.count, 4)
        XCTAssertEqual(points[0].x, 0, accuracy: accuracy)
        XCTAssertEqual(points[0].y, -100, accuracy: accuracy)   // 12 o'clock (y down)
        XCTAssertEqual(points[1].x, 100, accuracy: accuracy)    // 3 o'clock
        XCTAssertEqual(points[1].y, 0, accuracy: accuracy)
        XCTAssertEqual(points[2].y, 100, accuracy: accuracy)    // 6 o'clock
    }

    func testRingPointsSitOnRadius() {
        for p in OnboardingGeometry.ringOffsets(count: 11, radius: 72) {
            XCTAssertEqual(hypot(p.x, p.y), 72, accuracy: accuracy)
        }
    }

    func testEmptyInputsReturnEmpty() {
        XCTAssertTrue(OnboardingGeometry.ringOffsets(count: 0, radius: 10).isEmpty)
        XCTAssertTrue(OnboardingGeometry.scatterOffsets(count: 0, radius: 10).isEmpty)
        XCTAssertTrue(OnboardingGeometry.honeycombOffsets(count: 0, spacing: 10).isEmpty)
        XCTAssertTrue(OnboardingGeometry.burstOffsets(count: 0, minRadius: 1, maxRadius: 2).isEmpty)
    }

    func testScatterStartsOutsideRing() {
        let scatter = OnboardingGeometry.scatterOffsets(count: 8, radius: 100)
        for p in scatter {
            XCTAssertGreaterThan(hypot(p.x, p.y), 200)
        }
        XCTAssertEqual(scatter, OnboardingGeometry.scatterOffsets(count: 8, radius: 100), "deterministic")
    }

    func testHoneycombCountsAndNeighbourSpacing() {
        let cells = OnboardingGeometry.honeycombOffsets(count: 19, spacing: 30)
        XCTAssertEqual(cells.count, 19)
        XCTAssertEqual(cells[0], .zero)
        // Ring 1 cells are exactly one spacing from the centre.
        for p in cells[1...6] {
            XCTAssertEqual(hypot(p.x, p.y), 30, accuracy: accuracy)
        }
        // No two cells overlap.
        for i in cells.indices {
            for j in cells.indices where j > i {
                XCTAssertGreaterThan(hypot(cells[i].x - cells[j].x, cells[i].y - cells[j].y), 29.9)
            }
        }
        // Partial rings truncate to the requested count.
        XCTAssertEqual(OnboardingGeometry.honeycombOffsets(count: 10, spacing: 30).count, 10)
    }

    func testHoneycombRingIndex() {
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 0), 0)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 1), 1)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 6), 1)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 7), 2)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 18), 2)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: 19), 3)
    }

    func testBurstStaysWithinRadii() {
        let points = OnboardingGeometry.burstOffsets(count: 40, minRadius: 80, maxRadius: 220)
        XCTAssertEqual(points.count, 40)
        for p in points {
            let d = hypot(p.x, p.y)
            XCTAssertGreaterThanOrEqual(d, 80 - accuracy)
            XCTAssertLessThanOrEqual(d, 220 + accuracy)
        }
    }

    func testFittedWheelDiameterUsesShorterSideMinusInset() {
        XCTAssertEqual(OnboardingGeometry.fittedWheelDiameter(containerSize: CGSize(width: 420, height: 284)), 276, accuracy: accuracy)
        XCTAssertEqual(OnboardingGeometry.fittedWheelDiameter(containerSize: CGSize(width: 200, height: 500), inset: 10), 180, accuracy: accuracy)
        XCTAssertEqual(OnboardingGeometry.fittedWheelDiameter(containerSize: CGSize(width: 300, height: 300), inset: 0), 300, accuracy: accuracy)
    }

    func testFittedWheelDiameterNeverNegative() {
        XCTAssertEqual(OnboardingGeometry.fittedWheelDiameter(containerSize: .zero), 0)
        XCTAssertEqual(OnboardingGeometry.fittedWheelDiameter(containerSize: CGSize(width: 4, height: 400), inset: 8), 0)
        XCTAssertEqual(OnboardingGeometry.fittedWheelDiameter(containerSize: CGSize(width: CGFloat.infinity, height: .infinity)), 0)
    }

    /// Mirrors `RadialView`'s practice sizing (`total * min(1, fit / total)`)
    /// for every ring layout: the rendered square never exceeds the
    /// container's shorter side, so it can't cover the rows around it.
    @MainActor
    func testScaledWheelFitsOnboardingContainers() {
        let containers = [CGSize(width: 420, height: 284), CGSize(width: 430, height: 276), CGSize(width: 600, height: 120)]
        for container in containers {
            let fit = OnboardingGeometry.fittedWheelDiameter(containerSize: container)
            for slots in 1...WheelSlotResolver.maxDynamicSlotCount {
                let total = max(RadialGeometry.liveRingLayout(slotCount: slots).totalDiameter, 1)
                let rendered = total * min(1, fit / total)
                XCTAssertLessThanOrEqual(rendered, min(container.width, container.height) + accuracy,
                                         "slots=\(slots) container=\(container)")
                XCTAssertLessThanOrEqual(rendered, fit + accuracy)
            }
        }
    }

    func testSafeSlotCountClampsToWheelRange() {
        XCTAssertEqual(OnboardingGeometry.safeSlotCount(0), 1, "empty snapshot still gets one slot")
        XCTAssertEqual(OnboardingGeometry.safeSlotCount(-3), 1)
        XCTAssertEqual(OnboardingGeometry.safeSlotCount(8), 8)
        XCTAssertEqual(OnboardingGeometry.safeSlotCount(36), 36)
        XCTAssertEqual(OnboardingGeometry.safeSlotCount(99), WheelSlotResolver.maxDynamicSlotCount)
        XCTAssertEqual(OnboardingGeometry.safeSlotCount(5, maxSlots: 0), 1)
    }

    func testNonFiniteAndOverflowOffsetInputsStayFinite() {
        let nonFinite: [CGFloat] = [.nan, .infinity, -.infinity]

        for bad in nonFinite {
            let ring = OnboardingGeometry.ringOffsets(count: 6, radius: bad)
            XCTAssertEqual(ring, Array(repeating: .zero, count: 6))

            let scatterBadRadius = OnboardingGeometry.scatterOffsets(count: 6, radius: bad, spread: 2.6)
            XCTAssertEqual(scatterBadRadius, Array(repeating: .zero, count: 6))

            let scatterBadSpread = OnboardingGeometry.scatterOffsets(count: 6, radius: 100, spread: bad)
            XCTAssertEqual(scatterBadSpread, Array(repeating: .zero, count: 6))

            let honeycomb = OnboardingGeometry.honeycombOffsets(count: 10, spacing: bad)
            XCTAssertEqual(honeycomb, Array(repeating: .zero, count: 10))

            let burstBadMin = OnboardingGeometry.burstOffsets(count: 8, minRadius: bad, maxRadius: 100)
            XCTAssertEqual(burstBadMin, Array(repeating: .zero, count: 8))

            let burstBadMax = OnboardingGeometry.burstOffsets(count: 8, minRadius: 20, maxRadius: bad)
            XCTAssertEqual(burstBadMax, Array(repeating: .zero, count: 8))
        }

        // Huge finite inputs that overflow intermediate products/differences must
        // never emit NaN (e.g. 0 * infinity) or ±infinity.
        let hugeRing = OnboardingGeometry.ringOffsets(count: 8, radius: .greatestFiniteMagnitude)
        XCTAssertEqual(hugeRing.count, 8)
        XCTAssertTrue(hugeRing.allSatisfy { $0.x.isFinite && $0.y.isFinite })

        let hugeScatter = OnboardingGeometry.scatterOffsets(count: 8, radius: .greatestFiniteMagnitude, spread: 2.6)
        XCTAssertEqual(hugeScatter.count, 8)
        XCTAssertTrue(hugeScatter.allSatisfy { $0.x.isFinite && $0.y.isFinite })

        let hugeHoneycomb = OnboardingGeometry.honeycombOffsets(count: 19, spacing: .greatestFiniteMagnitude)
        XCTAssertEqual(hugeHoneycomb.count, 19)
        XCTAssertTrue(hugeHoneycomb.allSatisfy { $0.x.isFinite && $0.y.isFinite })

        let hugeBurst = OnboardingGeometry.burstOffsets(
            count: 24,
            minRadius: -.greatestFiniteMagnitude,
            maxRadius: .greatestFiniteMagnitude
        )
        XCTAssertEqual(hugeBurst.count, 24)
        XCTAssertTrue(hugeBurst.allSatisfy { $0.x.isFinite && $0.y.isFinite })
    }

    func testFittedWheelDiameterGuardsNonFiniteAndNonPositiveInputs() {
        let badSizes: [CGSize] = [
            CGSize(width: CGFloat.infinity, height: 200),
            CGSize(width: 200, height: CGFloat.infinity),
            CGSize(width: -CGFloat.infinity, height: 200),
            CGSize(width: CGFloat.nan, height: 200),
            CGSize(width: 200, height: CGFloat.nan),
            CGSize(width: -10, height: 200),
            CGSize(width: 200, height: -10),
        ]
        for size in badSizes {
            XCTAssertEqual(OnboardingGeometry.fittedWheelDiameter(containerSize: size), 0, "size=\(size)")
        }

        let validSize = CGSize(width: 200, height: 200)
        for badInset in [CGFloat.nan, .infinity, -.infinity, .greatestFiniteMagnitude] {
            XCTAssertEqual(
                OnboardingGeometry.fittedWheelDiameter(containerSize: validSize, inset: badInset),
                0,
                "inset=\(badInset)"
            )
        }
        XCTAssertEqual(
            OnboardingGeometry.fittedWheelDiameter(containerSize: validSize, inset: -10),
            200,
            accuracy: accuracy
        )
    }

    func testHoneycombRingHandlesNegativeAndExtremeIndicesWithoutOverflow() {
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: -1), 0)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: Int.min), 0)

        // Exact boundary checks for large rings: T(r) = 1 + 3*r*(r + 1).
        let ring1000Start = 1 + 3 * 999 * 1000
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: ring1000Start - 1), 999)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: ring1000Start), 1000)

        // T(1_753_413_055) = 9_223_372_029_593_538_241 <= Int.max < T(1_753_413_056).
        let lastInPrevRing = 9_223_372_029_593_538_240
        let firstInMaxRing = 9_223_372_029_593_538_241
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: lastInPrevRing), 1_753_413_055)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: firstInMaxRing), 1_753_413_056)
        XCTAssertEqual(OnboardingGeometry.honeycombRing(of: Int.max), 1_753_413_056)
    }

    // MARK: - OnboardingOverlay live refit & geometry observer lifecycle

    @MainActor
    func testOnboardingOverlayChipFrameRefitsAcrossAnchorMovesAndScreenResizes() {
        let chipSize = OnboardingOverlay.chipSize
        let panelSize = OnboardingOverlay.panelSize
        let fullScreen = NSRect(x: 0, y: 0, width: 1440, height: 900)

        // Default centered halo → chip sits 18pt below halo.
        let centeredHalo = NSRect(x: 560, y: 290, width: 320, height: 320)
        let belowFrame = OnboardingOverlay.chipFrame(
            forHalo: centeredHalo,
            in: fullScreen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        XCTAssertEqual(belowFrame.midX, centeredHalo.midX, accuracy: accuracy)
        XCTAssertEqual(belowFrame.midY, centeredHalo.minY - chipSize.height / 2 - 18, accuracy: accuracy)

        // Anchor moved near the bottom edge → chip flips 18pt above halo.
        let bottomHalo = NSRect(x: 560, y: 20, width: 320, height: 320)
        let aboveFrame = OnboardingOverlay.chipFrame(
            forHalo: bottomHalo,
            in: fullScreen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        XCTAssertEqual(aboveFrame.midX, bottomHalo.midX, accuracy: accuracy)
        XCTAssertEqual(aboveFrame.midY, bottomHalo.maxY + chipSize.height / 2 + 18, accuracy: accuracy)

        // Screen shrunk / external display unplugged leaving halo off-screen →
        // chip clamps inside the live visible screen with 8pt edge inset.
        let compactScreen = NSRect(x: 0, y: 40, width: 1024, height: 600)
        let offscreenHalo = NSRect(x: 2400, y: 1200, width: 320, height: 320)
        let clampedFrame = OnboardingOverlay.chipFrame(
            forHalo: offscreenHalo,
            in: compactScreen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        let clampedChipMinX = clampedFrame.midX - chipSize.width / 2
        let clampedChipMaxX = clampedFrame.midX + chipSize.width / 2
        let clampedChipMinY = clampedFrame.midY - chipSize.height / 2
        let clampedChipMaxY = clampedFrame.midY + chipSize.height / 2
        XCTAssertGreaterThanOrEqual(clampedChipMinX, compactScreen.minX + 8 - accuracy)
        XCTAssertLessThanOrEqual(clampedChipMaxX, compactScreen.maxX - 8 + accuracy)
        XCTAssertGreaterThanOrEqual(clampedChipMinY, compactScreen.minY + 8 - accuracy)
        XCTAssertLessThanOrEqual(clampedChipMaxY, compactScreen.maxY - 8 + accuracy)
    }

    @MainActor
    private func waitUntil(
        timeout: Duration = .milliseconds(500),
        condition: () -> Bool
    ) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            if clock.now >= deadline { return false }
            try await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    @MainActor
    func testOnboardingOverlayRefitsOnAnchorMoveResizeAndScreenParametersChange() async throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let visible = screen.visibleFrame
        let initialAnchorFrame = NSRect(
            x: visible.midX - 160,
            y: visible.midY - 160,
            width: 320,
            height: 320
        )
        let anchor = NSPanel(
            contentRect: initialAnchorFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        anchor.level = .popUpMenu
        anchor.orderFrontRegardless()
        addTeardownBlock { anchor.orderOut(nil) }

        let unrelatedWindow = NSPanel(
            contentRect: NSRect(x: visible.minX + 40, y: visible.minY + 40, width: 200, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        addTeardownBlock { unrelatedWindow.orderOut(nil) }

        let overlay = OnboardingOverlay()
        overlay.reduceMotionOverride = true
        addTeardownBlock {
            overlay.dismiss()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        }

        overlay.present(over: anchor, trigger: .leftOption)
        XCTAssertTrue(overlay.isWindowVisible)
        XCTAssertTrue(overlay.hasAnchorWindow)
        XCTAssertEqual(overlay.geometryObserverCount, 3)

        let expectedInitial = OnboardingOverlay.chipFrame(
            forHalo: anchor.frame,
            in: visible,
            chipSize: OnboardingOverlay.chipSize,
            panelSize: OnboardingOverlay.panelSize
        )
        let actualInitial = try XCTUnwrap(overlay.windowFrame)
        XCTAssertEqual(actualInitial.origin.x, expectedInitial.origin.x, accuracy: 1.0)
        XCTAssertEqual(actualInitial.origin.y, expectedInitial.origin.y, accuracy: 1.0)

        // 1. Anchor moves near bottom edge → NSWindow.didMoveNotification refits overlay above anchor.
        let movedAnchorFrame = NSRect(
            x: visible.midX - 100,
            y: visible.minY + 12,
            width: 320,
            height: 320
        )
        anchor.setFrame(movedAnchorFrame, display: true)
        let movedRefitted = try await waitUntil { overlay.refitCount >= 1 }
        XCTAssertTrue(movedRefitted)

        let expectedAfterMove = OnboardingOverlay.chipFrame(
            forHalo: anchor.frame,
            in: visible,
            chipSize: OnboardingOverlay.chipSize,
            panelSize: OnboardingOverlay.panelSize
        )
        let actualAfterMove = try XCTUnwrap(overlay.windowFrame)
        XCTAssertGreaterThanOrEqual(overlay.refitCount, 1)
        XCTAssertEqual(actualAfterMove.origin.x, expectedAfterMove.origin.x, accuracy: 1.0)
        XCTAssertEqual(actualAfterMove.origin.y, expectedAfterMove.origin.y, accuracy: 1.0)

        // 2. Anchor resizes in place (origin unchanged) → isolates NSWindow.didResizeNotification.
        let refitsBeforeResize = overlay.refitCount
        let resizedAnchorFrame = NSRect(
            origin: anchor.frame.origin,
            size: NSSize(width: 440, height: 440)
        )
        anchor.setFrame(resizedAnchorFrame, display: true)
        let resizedRefitted = try await waitUntil { overlay.refitCount > refitsBeforeResize }
        XCTAssertTrue(resizedRefitted)

        let expectedAfterResize = OnboardingOverlay.chipFrame(
            forHalo: anchor.frame,
            in: visible,
            chipSize: OnboardingOverlay.chipSize,
            panelSize: OnboardingOverlay.panelSize
        )
        let actualAfterResize = try XCTUnwrap(overlay.windowFrame)
        XCTAssertGreaterThan(overlay.refitCount, refitsBeforeResize)
        XCTAssertEqual(actualAfterResize.origin.x, expectedAfterResize.origin.x, accuracy: 1.0)
        XCTAssertEqual(actualAfterResize.origin.y, expectedAfterResize.origin.y, accuracy: 1.0)

        // 3. Unrelated window move must not trigger refit.
        let refitsBeforeUnrelated = overlay.refitCount
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: unrelatedWindow)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(overlay.refitCount, refitsBeforeUnrelated)

        // 4. Screen parameters change triggers refitToAnchor().
        let refitsBeforeScreenChange = overlay.refitCount
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        let screenRefitted = try await waitUntil { overlay.refitCount == refitsBeforeScreenChange + 1 }
        XCTAssertTrue(screenRefitted)

        // 5. Re-presenting replaces observers without duplication (still 3, and 1 refit per notification).
        overlay.present(over: anchor, trigger: .command)
        XCTAssertEqual(overlay.geometryObserverCount, 3)
        let refitsAfterRepresent = overlay.refitCount
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        let representRefitted = try await waitUntil { overlay.refitCount == refitsAfterRepresent + 1 }
        XCTAssertTrue(representRefitted)

        // 6. Dismiss tears down all observers and clears anchorWindow so later notifications are no-ops.
        overlay.dismiss()
        XCTAssertEqual(overlay.geometryObserverCount, 0)
        XCTAssertFalse(overlay.hasAnchorWindow)
        let refitsAfterDismiss = overlay.refitCount
        NotificationCenter.default.post(
            name: NSApplication.didChangeScreenParametersNotification,
            object: NSApp
        )
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: anchor)
        NotificationCenter.default.post(name: NSWindow.didResizeNotification, object: anchor)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(overlay.refitCount, refitsAfterDismiss)
    }
}
