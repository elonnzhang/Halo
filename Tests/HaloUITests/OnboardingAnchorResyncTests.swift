import AppKit
import SwiftUI
import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class OnboardingAnchorResyncTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.001

    func test_onboardingAnchorSyncPolicy_refitsOnCrossRingSlotCountChangeWithinSameEnvelope() {
        let singleRing = OnboardingAnchorSnapshot(
            slotCount: 8,
            effectiveEnvelopeSlotCount: 24,
            hasProfileStrip: true,
            edgeAnchor: .none
        )
        let multiRing = OnboardingAnchorSnapshot(
            slotCount: 24,
            effectiveEnvelopeSlotCount: 24,
            hasProfileStrip: true,
            edgeAnchor: .none
        )

        // Switching 8 <-> 24 inside the same 24-slot envelope must refit when wheel is visible.
        XCTAssertTrue(
            OnboardingAnchorSyncPolicy.shouldRefit(
                previous: singleRing,
                next: multiRing,
                isWheelVisible: true,
                isGridMode: false
            )
        )
        XCTAssertTrue(
            OnboardingAnchorSyncPolicy.shouldRefit(
                previous: multiRing,
                next: singleRing,
                isWheelVisible: true,
                isGridMode: false
            )
        )

        // Identical snapshot is a no-op.
        XCTAssertFalse(
            OnboardingAnchorSyncPolicy.shouldRefit(
                previous: singleRing,
                next: singleRing,
                isWheelVisible: true,
                isGridMode: false
            )
        )

        // No prior snapshot (onboarding not active) never refits.
        XCTAssertFalse(
            OnboardingAnchorSyncPolicy.shouldRefit(
                previous: nil,
                next: multiRing,
                isWheelVisible: true,
                isGridMode: false
            )
        )

        // Hidden wheel or ALL grid mode never refits.
        XCTAssertFalse(
            OnboardingAnchorSyncPolicy.shouldRefit(
                previous: singleRing,
                next: multiRing,
                isWheelVisible: false,
                isGridMode: false
            )
        )
        XCTAssertFalse(
            OnboardingAnchorSyncPolicy.shouldRefit(
                previous: singleRing,
                next: multiRing,
                isWheelVisible: true,
                isGridMode: true
            )
        )
    }

    func test_onboardingAnchorSyncPolicy_refitsOnProfileStripVisibilityOrEdgeAnchorChange() {
        let base = OnboardingAnchorSnapshot(
            slotCount: 8,
            effectiveEnvelopeSlotCount: 8,
            hasProfileStrip: false,
            edgeAnchor: .none
        )
        let withStrip = OnboardingAnchorSnapshot(
            slotCount: 8,
            effectiveEnvelopeSlotCount: 8,
            hasProfileStrip: true,
            edgeAnchor: .none
        )
        let topAnchored = OnboardingAnchorSnapshot(
            slotCount: 8,
            effectiveEnvelopeSlotCount: 8,
            hasProfileStrip: true,
            edgeAnchor: .top
        )
        let expandedEnvelope = OnboardingAnchorSnapshot(
            slotCount: 8,
            effectiveEnvelopeSlotCount: 18,
            hasProfileStrip: true,
            edgeAnchor: .top
        )

        XCTAssertTrue(
            OnboardingAnchorSyncPolicy.shouldRefit(
                previous: base,
                next: withStrip,
                isWheelVisible: true,
                isGridMode: false
            )
        )
        XCTAssertTrue(
            OnboardingAnchorSyncPolicy.shouldRefit(
                previous: withStrip,
                next: topAnchored,
                isWheelVisible: true,
                isGridMode: false
            )
        )
        XCTAssertTrue(
            OnboardingAnchorSyncPolicy.shouldRefit(
                previous: topAnchored,
                next: expandedEnvelope,
                isWheelVisible: true,
                isGridMode: false
            )
        )
    }

    func test_visibleAnchorFrame_expandsAndShrinksAcrossCrossRingSwitchWithinSamePanelFrame() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let singleLayout = RadialGeometry.liveRingLayout(slotCount: 8)
        let multiLayout = RadialGeometry.liveRingLayout(slotCount: 24)
        XCTAssertGreaterThan(multiLayout.discDiameter, singleLayout.discDiameter)

        // Fixed session envelope panel frame shared across 8-slot and 24-slot profiles.
        let panelSide = multiLayout.totalDiameter
        let panelFrame = NSRect(
            x: screen.midX - panelSide / 2,
            y: screen.midY - panelSide / 2,
            width: panelSide,
            height: panelSide
        )

        let singleAnchor = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: singleLayout.discDiameter,
            wheelScale: 1.0,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: multiLayout.totalDiameter,
            visibleBounds: nil
        )
        let multiAnchor = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: multiLayout.discDiameter,
            wheelScale: 1.0,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: multiLayout.totalDiameter,
            visibleBounds: nil
        )

        // Multi-ring disc extends further down than the single-ring disc inside the identical panelFrame.
        XCTAssertLessThan(multiAnchor.minY, singleAnchor.minY)
        XCTAssertEqual(
            singleAnchor.minY - multiAnchor.minY,
            (multiLayout.discDiameter - singleLayout.discDiameter) / 2,
            accuracy: cgAccuracy
        )

        let chipSize = OnboardingOverlay.chipSize
        let panelSize = OnboardingOverlay.panelSize
        let singleChipPanel = OnboardingOverlay.chipFrame(
            forHalo: singleAnchor,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        let multiChipPanel = OnboardingOverlay.chipFrame(
            forHalo: multiAnchor,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )

        let singleChipBounds = NSRect(
            x: singleChipPanel.midX - chipSize.width / 2,
            y: singleChipPanel.midY - chipSize.height / 2,
            width: chipSize.width,
            height: chipSize.height
        )
        let multiChipBounds = NSRect(
            x: multiChipPanel.midX - chipSize.width / 2,
            y: multiChipPanel.midY - chipSize.height / 2,
            width: chipSize.width,
            height: chipSize.height
        )
        let multiDiscRect = NSRect(
            x: panelFrame.midX - multiLayout.discDiameter / 2,
            y: panelFrame.midY - multiLayout.discDiameter / 2,
            width: multiLayout.discDiameter,
            height: multiLayout.discDiameter
        )

        // Without refitting, the 8-slot chip placement would collide with the expanded 24-slot disc.
        XCTAssertTrue(
            singleChipBounds.intersects(multiDiscRect),
            "Stale 8-slot chip frame overlaps the expanded 24-slot disc without refit"
        )
        // After refitting to the 24-slot anchor, the chip clears the 24-slot disc cleanly.
        XCTAssertFalse(
            multiChipBounds.intersects(multiDiscRect),
            "Refitted chip frame must clear the expanded 24-slot disc"
        )
        XCTAssertNotEqual(singleChipPanel.origin.y, multiChipPanel.origin.y)

        // Switching back 24 -> 8 restores exact single-ring anchor placement (no ~100pt drift).
        let shrunkAnchor = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: singleLayout.discDiameter,
            wheelScale: 1.0,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: multiLayout.totalDiameter,
            visibleBounds: nil
        )
        XCTAssertEqual(shrunkAnchor, singleAnchor)
    }

    func test_onboardingChipKeycapBadgeStyle_usesOpaqueBackingAndBorderUnderReduceTransparency() {
        for isDark in [true, false] {
            for highContrast in [false, true] {
                let standard = OnboardingChip.keycapBadgeStyle(
                    highContrast: highContrast,
                    reduceTransparency: false,
                    isDark: isDark
                )
                let rt = OnboardingChip.keycapBadgeStyle(
                    highContrast: highContrast,
                    reduceTransparency: true,
                    isDark: isDark
                )
                let context = "isDark=\(isDark) hc=\(highContrast)"

                // Standard transparency mode preserves existing translucent fill & HC-only border.
                XCTAssertFalse(standard.usesOpaqueBase, context)
                XCTAssertTrue(standard.borderUsesPrimaryInk, context)
                XCTAssertEqual(standard.fillOpacity, highContrast ? 0.16 : 0.10, accuracy: accuracy, context)
                XCTAssertEqual(standard.borderOpacity, highContrast ? 0.35 : 0.0, accuracy: accuracy, context)
                XCTAssertEqual(standard.borderWidth, highContrast ? 0.7 : 0.0, accuracy: cgAccuracy, context)

                // Reduce Transparency switches to opaque adaptive backing + crisp strokeBorder.
                XCTAssertTrue(rt.usesOpaqueBase, context)
                XCTAssertFalse(rt.borderUsesPrimaryInk, context)
                XCTAssertEqual(rt.borderUsesLightInk, isDark, context)
                XCTAssertEqual(rt.fillOpacity, 1.0, accuracy: accuracy, context)

                let expectedFillWhite: Double = isDark
                    ? (highContrast ? 0.14 : 0.20)
                    : (highContrast ? 0.96 : 0.90)
                XCTAssertEqual(rt.fillWhite, expectedFillWhite, accuracy: accuracy, context)
                XCTAssertGreaterThanOrEqual(rt.borderWidth, 0.75, context)
                XCTAssertLessThanOrEqual(rt.borderWidth, 1.0, context)
                XCTAssertGreaterThan(rt.borderOpacity, 0.20, context)
            }

            // Under RT, High Contrast strictly strengthens border width and opacity.
            let rtStd = OnboardingChip.keycapBadgeStyle(
                highContrast: false,
                reduceTransparency: true,
                isDark: isDark
            )
            let rtHC = OnboardingChip.keycapBadgeStyle(
                highContrast: true,
                reduceTransparency: true,
                isDark: isDark
            )
            XCTAssertGreaterThan(rtHC.borderWidth, rtStd.borderWidth)
            XCTAssertGreaterThan(rtHC.borderOpacity, rtStd.borderOpacity)
        }

        // Pure NSHostingView construction smoke check across RT/HC combinations (zero NSPanel allocations).
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        for isDark in [true, false] {
            for highContrast in [false, true] {
                let chip = OnboardingChip(
                    gestureFlow: "Double-tap ⌥ · Glide · Release",
                    isHighContrast: highContrast,
                    isReduceTransparency: true
                )
                .environment(\.colorScheme, isDark ? .dark : .light)
                let host = NSHostingView(rootView: chip)
                host.frame = NSRect(x: 0, y: 0, width: 400, height: 110)
                host.layoutSubtreeIfNeeded()
                XCTAssertTrue(host.fittingSize.width.isFinite && host.fittingSize.height.isFinite)
                XCTAssertGreaterThan(host.fittingSize.width, 0)
                XCTAssertGreaterThan(host.fittingSize.height, 0)
            }
        }
    }
}
