import AppKit
import CoreGraphics
import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class ViewportClampedStripAnchorTests: XCTestCase {
    private let accuracy: CGFloat = 0.001

    func test_backdropReservedFrame_1280x720At135Percent_matchesClampedTopProfileStrip() throws {
        let screen = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let discDiameter: CGFloat = 380
        let canvasDiameter: CGFloat = 660
        let wheelScale: CGFloat = 1.35
        let panelSide = canvasDiameter * wheelScale // 891
        let panelFrame = CGRect(
            x: visible.midX - panelSide / 2,
            y: visible.midY - panelSide / 2,
            width: panelSide,
            height: panelSide
        )

        let visibleBounds = try XCTUnwrap(
            HaloWindow.visibleCanvasBounds(
                visibleFrame: visible,
                panelFrame: panelFrame,
                wheelScale: wheelScale,
                canvasDiameter: canvasDiameter
            )
        )
        let unscaledInset = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: canvasDiameter,
            placeBelow: false,
            visibleBounds: visibleBounds
        )
        XCTAssertGreaterThan(unscaledInset, 38, "1280x720 @ 1.35x must clamp top strip inward past 38pt")

        let reserved = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )

        let expectedTopEdge = panelFrame.maxY - unscaledInset * wheelScale
        let expectedDiscMinY = panelFrame.midY - (discDiameter * wheelScale) / 2
        XCTAssertEqual(reserved.maxY, expectedTopEdge, accuracy: accuracy)
        XCTAssertEqual(reserved.minY, expectedDiscMinY, accuracy: accuracy)
        // Clamped strip sits 8 * wheelScale (10.8pt) inside visibleFrame.maxY instead of overhanging above 720.
        XCTAssertEqual(visible.maxY - reserved.maxY, 8 * wheelScale, accuracy: accuracy)

        let backdropGeo = StudioBackdropGeometry(
            wheelFrame: panelFrame,
            reservedFrame: reserved,
            screenFrame: screen,
            visibleFrame: visible
        )
        XCTAssertEqual(backdropGeo.reserved.minY, 8 * wheelScale, accuracy: accuracy)
    }

    func test_backdropReservedFrame_topEdgeAnchor_matchesClampedBottomProfileStrip() throws {
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let discDiameter: CGFloat = 380
        let canvasDiameter: CGFloat = 660
        let wheelScale: CGFloat = 1.35
        let panelSide = canvasDiameter * wheelScale
        let panelFrame = CGRect(
            x: visible.midX - panelSide / 2,
            y: visible.midY - panelSide / 2,
            width: panelSide,
            height: panelSide
        )

        let visibleBounds = try XCTUnwrap(
            HaloWindow.visibleCanvasBounds(
                visibleFrame: visible,
                panelFrame: panelFrame,
                wheelScale: wheelScale,
                canvasDiameter: canvasDiameter
            )
        )
        let unscaledInset = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: canvasDiameter,
            placeBelow: true,
            visibleBounds: visibleBounds
        )
        XCTAssertGreaterThan(unscaledInset, 38)

        let reserved = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .top,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )

        let expectedBottomEdge = panelFrame.minY + unscaledInset * wheelScale
        let expectedDiscMaxY = panelFrame.midY + (discDiameter * wheelScale) / 2
        XCTAssertEqual(reserved.minY, expectedBottomEdge, accuracy: accuracy)
        XCTAssertEqual(reserved.maxY, expectedDiscMaxY, accuracy: accuracy)
        XCTAssertEqual(reserved.minY - visible.minY, 8 * wheelScale, accuracy: accuracy)
    }

    func test_onboardingAnchorFrame_1280x720At135Percent_matchesClampedTopAndBottomStrip() throws {
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let discDiameter: CGFloat = 380
        let canvasDiameter: CGFloat = 660
        let wheelScale: CGFloat = 1.35
        let panelSide = canvasDiameter * wheelScale
        let panelFrame = NSRect(
            x: visible.midX - panelSide / 2,
            y: visible.midY - panelSide / 2,
            width: panelSide,
            height: panelSide
        )

        let visibleBounds = try XCTUnwrap(
            HaloWindow.visibleCanvasBounds(
                visibleFrame: visible,
                panelFrame: panelFrame,
                wheelScale: wheelScale,
                canvasDiameter: canvasDiameter
            )
        )

        // Top strip (.none / .bottom)
        let topInset = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: canvasDiameter,
            placeBelow: false,
            visibleBounds: visibleBounds
        )
        let topAnchor = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )
        let discRadius = (discDiameter * wheelScale) / 2
        XCTAssertEqual(topAnchor.maxY, panelFrame.maxY - topInset * wheelScale, accuracy: accuracy)
        XCTAssertEqual(topAnchor.minY, panelFrame.midY - discRadius, accuracy: accuracy)
        XCTAssertEqual(visible.maxY - topAnchor.maxY, 8 * wheelScale, accuracy: accuracy)

        // Bottom strip (.top)
        let bottomInset = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: canvasDiameter,
            placeBelow: true,
            visibleBounds: visibleBounds
        )
        let bottomAnchor = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .top,
            canvasDiameter: canvasDiameter,
            visibleBounds: visibleBounds
        )
        XCTAssertEqual(bottomAnchor.minY, panelFrame.minY + bottomInset * wheelScale, accuracy: accuracy)
        XCTAssertEqual(bottomAnchor.maxY, panelFrame.midY + discRadius, accuracy: accuracy)
        XCTAssertEqual(bottomAnchor.minY - visible.minY, 8 * wheelScale, accuracy: accuracy)

        // Even when an extreme viewport pushes the clamped strip inside the disc,
        // neither anchor nor backdrop reserved frame ever shrinks below the visible disc.
        let extremeTight = CGRect(x: -330, y: -60, width: 660, height: 120)
        let tightOnboarding = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: canvasDiameter,
            visibleBounds: extremeTight
        )
        let tightBackdrop = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: canvasDiameter,
            visibleBounds: extremeTight
        )
        XCTAssertGreaterThanOrEqual(tightOnboarding.height, discDiameter * wheelScale - accuracy)
        XCTAssertGreaterThanOrEqual(tightBackdrop.height, discDiameter * wheelScale - accuracy)
    }

    func test_threeRingEnvelope_usesCanvasDiameterForClampedStripPadding() throws {
        // Active 1-ring wheel (disc 380) hosted inside a 3-ring session envelope
        // (canvas 740) on a 1280x720 display at 1.25x scale.
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let activeDiscDiameter: CGFloat = 380
        let envelopeCanvasDiameter: CGFloat = 740
        let wheelScale: CGFloat = 1.25
        let panelSide = envelopeCanvasDiameter * wheelScale // 925
        let panelFrame = CGRect(
            x: visible.midX - panelSide / 2,
            y: visible.midY - panelSide / 2,
            width: panelSide,
            height: panelSide
        )

        let visibleBounds = try XCTUnwrap(
            HaloWindow.visibleCanvasBounds(
                visibleFrame: visible,
                panelFrame: panelFrame,
                wheelScale: wheelScale,
                canvasDiameter: envelopeCanvasDiameter
            )
        )
        let expectedUnscaledInset = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: envelopeCanvasDiameter,
            placeBelow: false,
            visibleBounds: visibleBounds
        )
        let singleRingWrongInset = RadialGeometry.profileTabStripVerticalPadding(
            canvasDiameter: 660,
            placeBelow: false,
            visibleBounds: visibleBounds
        )
        XCTAssertNotEqual(expectedUnscaledInset, singleRingWrongInset)

        let backdropReserved = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: activeDiscDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: envelopeCanvasDiameter,
            visibleBounds: visibleBounds
        )
        let onboardingAnchor = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: activeDiscDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: envelopeCanvasDiameter,
            visibleBounds: visibleBounds
        )

        let expectedTop = panelFrame.maxY - expectedUnscaledInset * wheelScale
        XCTAssertEqual(backdropReserved.maxY, expectedTop, accuracy: accuracy)
        XCTAssertEqual(onboardingAnchor.maxY, expectedTop, accuracy: accuracy)
        XCTAssertEqual(visible.maxY - backdropReserved.maxY, 8 * wheelScale, accuracy: accuracy)
        XCTAssertEqual(visible.maxY - onboardingAnchor.maxY, 8 * wheelScale, accuracy: accuracy)
    }

    func test_nilVisibleBounds_preservesLegacyExactParity() {
        let panelFrame = CGRect(x: 200, y: 80, width: 726, height: 726)
        let discDiameter: CGFloat = 380
        let wheelScale: CGFloat = 1.1

        for edgeAnchor: SummonEdgeAnchor in [.none, .bottom, .top] {
            for hasProfileStrip in [false, true] {
                let backdropDefault = StudioBackdropGeometry.visibleReservedFrame(
                    forPanelFrame: panelFrame,
                    discDiameter: discDiameter,
                    wheelScale: wheelScale,
                    hasProfileStrip: hasProfileStrip,
                    edgeAnchor: edgeAnchor
                )
                let backdropExplicitNil = StudioBackdropGeometry.visibleReservedFrame(
                    forPanelFrame: panelFrame,
                    discDiameter: discDiameter,
                    wheelScale: wheelScale,
                    hasProfileStrip: hasProfileStrip,
                    edgeAnchor: edgeAnchor,
                    canvasDiameter: 660,
                    visibleBounds: nil
                )
                XCTAssertEqual(backdropDefault, backdropExplicitNil)

                let onboardingDefault = OnboardingOverlay.visibleAnchorFrame(
                    forPanelFrame: panelFrame,
                    discDiameter: discDiameter,
                    wheelScale: wheelScale,
                    hasProfileStrip: hasProfileStrip,
                    edgeAnchor: edgeAnchor
                )
                let onboardingExplicitNil = OnboardingOverlay.visibleAnchorFrame(
                    forPanelFrame: panelFrame,
                    discDiameter: discDiameter,
                    wheelScale: wheelScale,
                    hasProfileStrip: hasProfileStrip,
                    edgeAnchor: edgeAnchor,
                    canvasDiameter: 660,
                    visibleBounds: nil
                )
                XCTAssertEqual(onboardingDefault, onboardingExplicitNil)
            }
        }
    }

    func test_invalidVisibleBoundsOrCanvasDiameter_degradesSafely() throws {
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let discDiameter: CGFloat = 380
        let canvasDiameter: CGFloat = 660
        let wheelScale: CGFloat = 1.35
        let panelSide = canvasDiameter * wheelScale
        let panelFrame = CGRect(
            x: visible.midX - panelSide / 2,
            y: visible.midY - panelSide / 2,
            width: panelSide,
            height: panelSide
        )

        let legacyBackdrop = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none
        )
        let legacyOnboarding = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none
        )

        // 1. Invalid visibleBounds falls back cleanly to legacy 38 * wheelScale inset.
        let invalidBounds: [CGRect] = [
            .zero,
            .null,
            .infinite,
            CGRect(x: CGFloat.nan, y: -100, width: 300, height: 300),
            CGRect(x: -100, y: CGFloat.infinity, width: 300, height: 300),
            CGRect(x: -100, y: -100, width: 0, height: 300),
            CGRect(x: -100, y: -100, width: 300, height: -50),
        ]
        for bad in invalidBounds {
            let b = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                discDiameter: discDiameter,
                wheelScale: wheelScale,
                hasProfileStrip: true,
                edgeAnchor: .none,
                canvasDiameter: canvasDiameter,
                visibleBounds: bad
            )
            XCTAssertEqual(b, legacyBackdrop)

            let o = OnboardingOverlay.visibleAnchorFrame(
                forPanelFrame: panelFrame,
                discDiameter: discDiameter,
                wheelScale: wheelScale,
                hasProfileStrip: true,
                edgeAnchor: .none,
                canvasDiameter: canvasDiameter,
                visibleBounds: bad
            )
            XCTAssertEqual(o, legacyOnboarding)
        }

        // 2. Invalid canvasDiameter with valid visibleBounds falls back to panelFrame.height / wheelScale.
        let validVisibleBounds = try XCTUnwrap(
            HaloWindow.visibleCanvasBounds(
                visibleFrame: visible,
                panelFrame: panelFrame,
                wheelScale: wheelScale,
                canvasDiameter: canvasDiameter
            )
        )
        let expectedBackdrop = StudioBackdropGeometry.visibleReservedFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: canvasDiameter,
            visibleBounds: validVisibleBounds
        )
        let expectedOnboarding = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: discDiameter,
            wheelScale: wheelScale,
            hasProfileStrip: true,
            edgeAnchor: .none,
            canvasDiameter: canvasDiameter,
            visibleBounds: validVisibleBounds
        )

        for badCanvas: CGFloat in [0, -100, .nan, .infinity, -.infinity] {
            let b = StudioBackdropGeometry.visibleReservedFrame(
                forPanelFrame: panelFrame,
                discDiameter: discDiameter,
                wheelScale: wheelScale,
                hasProfileStrip: true,
                edgeAnchor: .none,
                canvasDiameter: badCanvas,
                visibleBounds: validVisibleBounds
            )
            XCTAssertEqual(b.minX, expectedBackdrop.minX, accuracy: accuracy)
            XCTAssertEqual(b.minY, expectedBackdrop.minY, accuracy: accuracy)
            XCTAssertEqual(b.width, expectedBackdrop.width, accuracy: accuracy)
            XCTAssertEqual(b.height, expectedBackdrop.height, accuracy: accuracy)

            let o = OnboardingOverlay.visibleAnchorFrame(
                forPanelFrame: panelFrame,
                discDiameter: discDiameter,
                wheelScale: wheelScale,
                hasProfileStrip: true,
                edgeAnchor: .none,
                canvasDiameter: badCanvas,
                visibleBounds: validVisibleBounds
            )
            XCTAssertEqual(o.minX, expectedOnboarding.minX, accuracy: accuracy)
            XCTAssertEqual(o.minY, expectedOnboarding.minY, accuracy: accuracy)
            XCTAssertEqual(o.width, expectedOnboarding.width, accuracy: accuracy)
            XCTAssertEqual(o.height, expectedOnboarding.height, accuracy: accuracy)
        }
    }
}
