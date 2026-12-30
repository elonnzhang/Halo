import XCTest
import CoreGraphics
import HaloCore
@testable import HaloUI

final class WheelLiveLayoutAndBackdropSyncTests: XCTestCase {

    // MARK: - Helpers

    @MainActor
    private func makeIsolatedPrefs() throws -> (prefs: AppPreferences, cleanup: () -> Void) {
        let suite = "com.halo.tests.wheelLiveLayout.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let prefs = AppPreferences(defaults: defaults)
        return (prefs, {
            defaults.removePersistentDomain(forName: suite)
        })
    }

    @MainActor
    private func withDefaultSharedLayout(_ body: () throws -> Void) rethrows {
        let shared = AppPreferences.shared
        let savedDiameter = shared.haloDiameter
        let savedIconSize = shared.iconSize
        let savedIconRadius = shared.iconRadius
        let savedPanelScale = shared.panelScale
        defer {
            shared.haloDiameter = savedDiameter
            shared.iconSize = savedIconSize
            shared.iconRadius = savedIconRadius
            shared.panelScale = savedPanelScale
        }
        shared.resetLayout()
        try body()
    }

    // MARK: - F1: WheelPanelLayoutKey & shouldRefitPanelForLayoutChange

    @MainActor
    func test_wheelPanelLayoutKey_detectsAllLayoutMutationsAndIgnoresUnrelatedPrefs() throws {
        let (prefs, cleanup) = try makeIsolatedPrefs()
        defer { cleanup() }

        let baseline = HaloWindow.WheelPanelLayoutKey.capture(envelopeSlotCount: 8, prefs: prefs)
        XCTAssertEqual(baseline.envelopeSlotCount, 8)
        XCTAssertEqual(baseline.panelScale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(baseline.haloDiameter, AppPreferences.defaultHaloDiameter, accuracy: 0.0001)
        XCTAssertEqual(baseline.iconSize, AppPreferences.defaultIconSize, accuracy: 0.0001)
        XCTAssertEqual(baseline.iconRadius, prefs.defaultIconRadius, accuracy: 0.0001)

        // Presentation & dismissal gating.
        XCTAssertFalse(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: baseline,
                next: baseline,
                isWheelActivelyPresented: true,
                isDismissing: false
            )
        )
        XCTAssertTrue(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: nil,
                next: baseline,
                isWheelActivelyPresented: true,
                isDismissing: false
            )
        )

        // 1. panelScale mutation
        prefs.panelScale = 1.25
        let afterScale = HaloWindow.WheelPanelLayoutKey.capture(envelopeSlotCount: 8, prefs: prefs)
        XCTAssertNotEqual(afterScale, baseline)
        XCTAssertTrue(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: baseline,
                next: afterScale,
                isWheelActivelyPresented: true,
                isDismissing: false
            )
        )
        XCTAssertFalse(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: baseline,
                next: afterScale,
                isWheelActivelyPresented: false,
                isDismissing: false
            ),
            "hidden wheel must not refit"
        )
        XCTAssertFalse(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: baseline,
                next: afterScale,
                isWheelActivelyPresented: true,
                isDismissing: true
            ),
            "dismissing wheel must not refit"
        )

        // 2. haloDiameter mutation
        prefs.haloDiameter = 420
        let afterDiameter = HaloWindow.WheelPanelLayoutKey.capture(envelopeSlotCount: 8, prefs: prefs)
        XCTAssertNotEqual(afterDiameter, afterScale)
        XCTAssertTrue(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: afterScale,
                next: afterDiameter,
                isWheelActivelyPresented: true,
                isDismissing: false
            )
        )

        // 3. iconSize mutation
        prefs.iconSize = 56
        let afterIconSize = HaloWindow.WheelPanelLayoutKey.capture(envelopeSlotCount: 8, prefs: prefs)
        XCTAssertNotEqual(afterIconSize, afterDiameter)
        XCTAssertTrue(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: afterDiameter,
                next: afterIconSize,
                isWheelActivelyPresented: true,
                isDismissing: false
            )
        )

        // 4. iconRadius mutation
        prefs.iconRadius = prefs.iconRadiusBounds.max
        let afterIconRadius = HaloWindow.WheelPanelLayoutKey.capture(envelopeSlotCount: 8, prefs: prefs)
        XCTAssertNotEqual(afterIconRadius, afterIconSize)
        XCTAssertTrue(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: afterIconSize,
                next: afterIconRadius,
                isWheelActivelyPresented: true,
                isDismissing: false
            )
        )

        // 5. envelopeSlotCount mutation
        let afterEnvelope = HaloWindow.WheelPanelLayoutKey.capture(envelopeSlotCount: 18, prefs: prefs)
        XCTAssertNotEqual(afterEnvelope, afterIconRadius)
        XCTAssertTrue(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: afterIconRadius,
                next: afterEnvelope,
                isWheelActivelyPresented: true,
                isDismissing: false
            )
        )

        // 6. resetLayout() restores key to exact baseline
        prefs.resetLayout()
        let afterReset = HaloWindow.WheelPanelLayoutKey.capture(envelopeSlotCount: 8, prefs: prefs)
        XCTAssertEqual(afterReset, baseline)
        XCTAssertTrue(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: afterIconRadius,
                next: afterReset,
                isWheelActivelyPresented: true,
                isDismissing: false
            )
        )

        // 7. Unrelated preference mutations must leave key unchanged and suppress refit.
        prefs.soundEffectsEnabled.toggle()
        prefs.hapticFeedbackEnabled.toggle()
        prefs.alwaysShowSlotLabels.toggle()
        prefs.largeSlotNumbers.toggle()
        prefs.highContrastWheel.toggle()
        prefs.presenterModeEnabled.toggle()
        prefs.scrollToSwitch.toggle()
        prefs.backdropOpacity = 0.52
        prefs.appearanceMode = .dark

        let afterUnrelated = HaloWindow.WheelPanelLayoutKey.capture(envelopeSlotCount: 8, prefs: prefs)
        XCTAssertEqual(afterUnrelated, baseline)
        XCTAssertFalse(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: baseline,
                next: afterUnrelated,
                isWheelActivelyPresented: true,
                isDismissing: false
            )
        )
    }

    func test_wheelPanelLayoutKey_sanitizesNonFiniteAndOutOfRangeValues() {
        let nanKeyA = HaloWindow.WheelPanelLayoutKey(
            envelopeSlotCount: 0,
            panelScale: .nan,
            haloDiameter: .nan,
            iconSize: .nan,
            iconRadius: .nan
        )
        let nanKeyB = HaloWindow.WheelPanelLayoutKey(
            envelopeSlotCount: -12,
            panelScale: .infinity,
            haloDiameter: -.infinity,
            iconSize: 0,
            iconRadius: -50
        )

        XCTAssertEqual(nanKeyA, nanKeyB, "non-finite/non-positive values must sanitize deterministically so NaN != NaN never loops")
        XCTAssertEqual(nanKeyA.envelopeSlotCount, 1)
        XCTAssertEqual(nanKeyA.panelScale, HaloWindow.WheelPanelLayoutKey.defaultPanelScale, accuracy: 0.0001)
        XCTAssertEqual(nanKeyA.haloDiameter, HaloWindow.WheelPanelLayoutKey.defaultHaloDiameter, accuracy: 0.0001)
        XCTAssertEqual(nanKeyA.iconSize, HaloWindow.WheelPanelLayoutKey.defaultIconSize, accuracy: 0.0001)
        XCTAssertTrue(nanKeyA.iconRadius.isFinite && nanKeyA.iconRadius > 0)

        XCTAssertFalse(
            HaloWindow.shouldRefitPanelForLayoutChange(
                previous: nanKeyA,
                next: nanKeyB,
                isWheelActivelyPresented: true,
                isDismissing: false
            )
        )

        let oversizedEnvelope = HaloWindow.WheelPanelLayoutKey(
            envelopeSlotCount: WheelSlotResolver.maxDynamicSlotCount + 50,
            panelScale: 1.2,
            haloDiameter: 400,
            iconSize: 52,
            iconRadius: 112
        )
        XCTAssertEqual(oversizedEnvelope.envelopeSlotCount, WheelSlotResolver.maxDynamicSlotCount)
    }

    // MARK: - F1: slotEnvelopeSyncAction

    func test_slotEnvelopeSyncAction_distinguishesEnvelopeRefitFromCrossRingBackdropSync() {
        // Envelope growth / shrink always refits panel & backdrop regardless of backdrop visibility.
        for backdropVisible in [false, true] {
            XCTAssertEqual(
                HaloWindow.slotEnvelopeSyncAction(
                    previousSlotCount: 8,
                    previousEnvelope: 1,
                    nextSlotCount: 8,
                    nextEnvelope: 18,
                    isBackdropPresented: backdropVisible
                ),
                .refitPanelAndBackdrop
            )
            XCTAssertEqual(
                HaloWindow.slotEnvelopeSyncAction(
                    previousSlotCount: 8,
                    previousEnvelope: 8,
                    nextSlotCount: 24,
                    nextEnvelope: 24,
                    isBackdropPresented: backdropVisible
                ),
                .refitPanelAndBackdrop
            )
            XCTAssertEqual(
                HaloWindow.slotEnvelopeSyncAction(
                    previousSlotCount: 24,
                    previousEnvelope: 24,
                    nextSlotCount: 8,
                    nextEnvelope: 8,
                    isBackdropPresented: backdropVisible
                ),
                .refitPanelAndBackdrop
            )
            XCTAssertEqual(
                HaloWindow.slotEnvelopeSyncAction(
                    previousSlotCount: 8,
                    previousEnvelope: 24,
                    nextSlotCount: 8,
                    nextEnvelope: 12,
                    isBackdropPresented: backdropVisible
                ),
                .refitPanelAndBackdrop
            )
        }

        // Cross-ring profile switch inside a fixed 24-slot envelope (24 <-> 8, 18 <-> 8):
        // syncs backdrop only when backdrop is presented, and no-ops otherwise.
        let crossRingPairs: [(Int, Int)] = [(24, 8), (8, 24), (24, 16), (16, 8), (8, 18)]
        for (prevSlot, nextSlot) in crossRingPairs {
            XCTAssertEqual(
                HaloWindow.slotEnvelopeSyncAction(
                    previousSlotCount: prevSlot,
                    previousEnvelope: 24,
                    nextSlotCount: nextSlot,
                    nextEnvelope: 24,
                    isBackdropPresented: true
                ),
                .syncBackdropOnly,
                "cross-ring switch \(prevSlot)->\(nextSlot) inside envelope 24 must resync backdrop"
            )
            XCTAssertEqual(
                HaloWindow.slotEnvelopeSyncAction(
                    previousSlotCount: prevSlot,
                    previousEnvelope: 24,
                    nextSlotCount: nextSlot,
                    nextEnvelope: 24,
                    isBackdropPresented: false
                ),
                .none,
                "without backdrop, cross-ring switch \(prevSlot)->\(nextSlot) inside fixed envelope is a no-op"
            )
        }

        // No-op when effective envelope and active slotCount are unchanged.
        for backdropVisible in [false, true] {
            XCTAssertEqual(
                HaloWindow.slotEnvelopeSyncAction(
                    previousSlotCount: 8,
                    previousEnvelope: 24,
                    nextSlotCount: 8,
                    nextEnvelope: 24,
                    isBackdropPresented: backdropVisible
                ),
                .none
            )
            XCTAssertEqual(
                HaloWindow.slotEnvelopeSyncAction(
                    previousSlotCount: 12,
                    previousEnvelope: 1,
                    nextSlotCount: 12,
                    nextEnvelope: 8,
                    isBackdropPresented: backdropVisible
                ),
                .none
            )
        }
    }

    // MARK: - F2: StudioBackdropGeometry.visibleReservedFrame(slotCount:envelopeSlotCount:)

    @MainActor
    func test_visibleReservedFrame_usesActiveSlotDiscDiameterInsteadOfEnvelopeDiscDiameter() {
        withDefaultSharedLayout {
            let activeLayout = RadialGeometry.liveRingLayout(slotCount: 8)
            let envelopeLayout = RadialGeometry.liveRingLayout(slotCount: 24)
            XCTAssertLessThan(
                activeLayout.discDiameter,
                envelopeLayout.discDiameter,
                "24-slot 3-ring envelope disc must be wider than 8-slot single-ring disc"
            )

            let scale: CGFloat = 1.0
            let panelSize = envelopeLayout.totalDiameter * scale
            let panelFrame = CGRect(x: 340, y: 30, width: panelSize, height: panelSize)
            let clampedVisibleBounds = CGRect(x: -380, y: -320, width: 760, height: 640)

            // 1. Without profile strip: reserved frame matches active 8-slot disc (380x380), NOT 24-slot disc.
            let mixedNoStrip = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                slotCount: 8,
                envelopeSlotCount: 24,
                wheelScale: scale,
                hasProfileStrip: false,
                edgeAnchor: .none
            )
            let fullEnvelopeNoStrip = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                slotCount: 24,
                envelopeSlotCount: 24,
                wheelScale: scale,
                hasProfileStrip: false,
                edgeAnchor: .none
            )
            XCTAssertEqual(mixedNoStrip.width, activeLayout.discDiameter * scale, accuracy: 0.001)
            XCTAssertEqual(mixedNoStrip.height, activeLayout.discDiameter * scale, accuracy: 0.001)
            XCTAssertEqual(fullEnvelopeNoStrip.width, envelopeLayout.discDiameter * scale, accuracy: 0.001)
            XCTAssertEqual(fullEnvelopeNoStrip.height, envelopeLayout.discDiameter * scale, accuracy: 0.001)
            XCTAssertLessThan(mixedNoStrip.width, fullEnvelopeNoStrip.width - 100)

            // 2. With profile strip (both top and bottom placements + clamped visibleBounds):
            // width uses active discDiameter while strip inset uses envelopeLayout.totalDiameter.
            for edgeAnchor: SummonEdgeAnchor in [.none, .bottom, .top] {
                for bounds in [nil, clampedVisibleBounds] as [CGRect?] {
                    let mixed = StudioBackdropGeometry.visibleReservedFrame(
                        forPanelFrame: panelFrame,
                        slotCount: 8,
                        envelopeSlotCount: 24,
                        wheelScale: scale,
                        hasProfileStrip: true,
                        edgeAnchor: edgeAnchor,
                        visibleBounds: bounds
                    )
                    let expected = StudioBackdropGeometry.visibleReservedFrame(
                        forPanelFrame: panelFrame,
                        discDiameter: activeLayout.discDiameter,
                        wheelScale: scale,
                        hasProfileStrip: true,
                        edgeAnchor: edgeAnchor,
                        canvasDiameter: envelopeLayout.totalDiameter,
                        visibleBounds: bounds
                    )
                    XCTAssertEqual(mixed.minX, expected.minX, accuracy: 0.001)
                    XCTAssertEqual(mixed.minY, expected.minY, accuracy: 0.001)
                    XCTAssertEqual(mixed.width, expected.width, accuracy: 0.001)
                    XCTAssertEqual(mixed.height, expected.height, accuracy: 0.001)
                    XCTAssertEqual(mixed.width, activeLayout.discDiameter * scale, accuracy: 0.001)
                }
            }
        }
    }

    @MainActor
    func test_visibleReservedFrame_mixedRingSessionKeepsStudioWidgetsInPreferredPositionOn1440x900() throws {
        try withDefaultSharedLayout {
            let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
            let visible = CGRect(x: 0, y: 0, width: 1440, height: 820)
            let area = CGRect(origin: .zero, size: visible.size)

            let envelopeLayout = RadialGeometry.liveRingLayout(slotCount: 24)
            let wheelScale: CGFloat = 1.0
            let panelSize = envelopeLayout.totalDiameter * wheelScale
            let panelFrame = CGRect(
                x: visible.midX - panelSize / 2,
                y: visible.midY - panelSize / 2,
                width: panelSize,
                height: panelSize
            )

            // Studio Clock at bottom-center (0.5, 0.94) and Agent Status pill at right-flank (0.76, 0.50).
            // Under the pre-fix 24-slot envelope disc (~560pt), both preferred positions collide with
            // the invisible outer envelope ring and get displaced to screen corners.
            let clock = StudioTheme.Widget(x: 0.5, y: 0.94)
            let clockSize = CGSize(width: 166, height: 72)
            let agent = StudioTheme.Widget(x: 0.76, y: 0.50)
            let agentSize = CGSize(width: 214, height: 54)

            let bounds = area.insetBy(dx: 10, dy: 10)
            let preferredClock = CGRect(
                x: bounds.minX + (bounds.width - clockSize.width) * clock.x,
                y: bounds.minY + (bounds.height - clockSize.height) * clock.y,
                width: clockSize.width,
                height: clockSize.height
            )
            let preferredAgent = CGRect(
                x: bounds.minX + (bounds.width - agentSize.width) * agent.x,
                y: bounds.minY + (bounds.height - agentSize.height) * agent.y,
                width: agentSize.width,
                height: agentSize.height
            )

            // Pre-fix baseline (using envelope discDiameter for an active 8-slot profile): collides!
            let overReservedScreen = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                discDiameter: envelopeLayout.discDiameter,
                wheelScale: wheelScale,
                hasProfileStrip: true,
                edgeAnchor: .none,
                canvasDiameter: envelopeLayout.totalDiameter
            )
            let overReservedGeo = StudioBackdropGeometry(
                wheelFrame: panelFrame,
                reservedFrame: overReservedScreen,
                screenFrame: screen,
                visibleFrame: visible
            )
            XCTAssertTrue(
                overReservedGeo.reserved.insetBy(dx: -8, dy: -8).intersects(preferredClock),
                "envelope disc over-reservation should collide with preferred bottom-center clock"
            )
            XCTAssertTrue(
                overReservedGeo.reserved.insetBy(dx: -8, dy: -8).intersects(preferredAgent),
                "envelope disc over-reservation should collide with preferred right-flank agent pill"
            )

            // Post-fix (active 8-slot disc inside 24-slot envelope): both widgets stay at exact preferred positions!
            let fixedReservedScreen = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                slotCount: 8,
                envelopeSlotCount: 24,
                wheelScale: wheelScale,
                hasProfileStrip: true,
                edgeAnchor: .none
            )
            let fixedGeo = StudioBackdropGeometry(
                wheelFrame: panelFrame,
                reservedFrame: fixedReservedScreen,
                screenFrame: screen,
                visibleFrame: visible
            )

            let placedClock = try XCTUnwrap(
                StudioGeometry.widget(clock, size: clockSize, in: area, avoiding: [fixedGeo.reserved])
            )
            XCTAssertEqual(placedClock.minX, preferredClock.minX, accuracy: 0.01)
            XCTAssertEqual(placedClock.minY, preferredClock.minY, accuracy: 0.01)
            XCTAssertEqual(placedClock.size, preferredClock.size)

            let placedAgent = try XCTUnwrap(
                StudioGeometry.widget(agent, size: agentSize, in: area, avoiding: [fixedGeo.reserved, placedClock])
            )
            XCTAssertEqual(placedAgent.minX, preferredAgent.minX, accuracy: 0.01)
            XCTAssertEqual(placedAgent.minY, preferredAgent.minY, accuracy: 0.01)
            XCTAssertEqual(placedAgent.size, preferredAgent.size)
        }
    }

    @MainActor
    func test_visibleReservedFrame_clampsDegenerateSlotAndEnvelopeCounts() {
        withDefaultSharedLayout {
            let panelFrame = CGRect(x: 340, y: 30, width: 760, height: 760)
            let scale: CGFloat = 1.0

            let expectedMin = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                slotCount: 1,
                envelopeSlotCount: 1,
                wheelScale: scale,
                hasProfileStrip: true,
                edgeAnchor: .none
            )
            for lowSlot in [Int.min, -5, 0] {
                for lowEnv in [Int.min, -10, 0] {
                    let result = StudioBackdropGeometry.visibleReservedFrame(
                        forPanelFrame: panelFrame,
                        slotCount: lowSlot,
                        envelopeSlotCount: lowEnv,
                        wheelScale: scale,
                        hasProfileStrip: true,
                        edgeAnchor: .none
                    )
                    XCTAssertEqual(result, expectedMin, "slot=\(lowSlot), env=\(lowEnv) should clamp to (1, 1)")
                }
            }

            // Envelope smaller than active slotCount clamps up to safeSlot.
            let expected24 = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                slotCount: 24,
                envelopeSlotCount: 24,
                wheelScale: scale,
                hasProfileStrip: true,
                edgeAnchor: .none
            )
            for smallEnv in [-5, 0, 8, 12] {
                let result = StudioBackdropGeometry.visibleReservedFrame(
                    forPanelFrame: panelFrame,
                    slotCount: 24,
                    envelopeSlotCount: smallEnv,
                    wheelScale: scale,
                    hasProfileStrip: true,
                    edgeAnchor: .none
                )
                XCTAssertEqual(result, expected24, "envelope \(smallEnv) < slotCount 24 should clamp to 24")
            }

            // Values above maxDynamicSlotCount clamp cleanly to maxDynamicSlotCount.
            let maxCount = WheelSlotResolver.maxDynamicSlotCount
            let expectedMax = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                slotCount: maxCount,
                envelopeSlotCount: maxCount,
                wheelScale: scale,
                hasProfileStrip: true,
                edgeAnchor: .top
            )
            let clampedHigh = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                slotCount: maxCount + 100,
                envelopeSlotCount: maxCount + 200,
                wheelScale: scale,
                hasProfileStrip: true,
                edgeAnchor: .top
            )
            XCTAssertEqual(clampedHigh, expectedMax)

            // Active 8-slot with oversized envelope clamps envelope to maxDynamicSlotCount while keeping 8-slot disc.
            let expectedMixedMax = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                slotCount: 8,
                envelopeSlotCount: maxCount,
                wheelScale: scale,
                hasProfileStrip: true,
                edgeAnchor: .none
            )
            let clampedMixedHigh = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                slotCount: 8,
                envelopeSlotCount: 999,
                wheelScale: scale,
                hasProfileStrip: true,
                edgeAnchor: .none
            )
            XCTAssertEqual(clampedMixedHigh, expectedMixedMax)
        }
    }
}
