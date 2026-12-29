import AppKit
import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class OnboardingVisibleAnchorTests: XCTestCase {
    private let accuracy: CGFloat = 0.001
    private let chipSize = OnboardingOverlay.chipSize
    private let panelSize = OnboardingOverlay.panelSize
    private let defaultDiscDiameter: CGFloat = 380
    private let defaultTotalDiameter: CGFloat = 660
    private let profileStripEdgeInset: CGFloat = 38
    private let profileStripHeight: CGFloat = 36

    private func chipBounds(fromPanelFrame panelFrame: NSRect) -> NSRect {
        NSRect(
            x: panelFrame.midX - chipSize.width / 2,
            y: panelFrame.midY - chipSize.height / 2,
            width: chipSize.width,
            height: chipSize.height
        )
    }

    /// Real `RadialView.profileTabStrip` band in Cocoa screen coordinates (y-up):
    /// `[midY ± (panelFrame.height / 2 - 38 * scale - 36 * scale), midY ± (panelFrame.height / 2 - 38 * scale)]`.
    private func profileTabBarBand(
        in panelFrame: NSRect,
        wheelScale: CGFloat,
        edgeAnchor: SummonEdgeAnchor
    ) -> NSRect {
        let outerOffset = panelFrame.height / 2 - profileStripEdgeInset * wheelScale
        let innerOffset = outerOffset - profileStripHeight * wheelScale
        let minY: CGFloat
        let maxY: CGFloat
        if edgeAnchor == .top {
            minY = panelFrame.midY - outerOffset
            maxY = panelFrame.midY - innerOffset
        } else {
            minY = panelFrame.midY + innerOffset
            maxY = panelFrame.midY + outerOffset
        }
        return NSRect(
            x: panelFrame.minX,
            y: minY,
            width: panelFrame.width,
            height: max(0, maxY - minY)
        )
    }

    private func visibleDiscRect(
        in panelFrame: NSRect,
        discDiameter: CGFloat,
        wheelScale: CGFloat
    ) -> NSRect {
        let radius = min(min(panelFrame.width, panelFrame.height) / 2, (discDiameter * wheelScale) / 2)
        return NSRect(
            x: panelFrame.midX - radius,
            y: panelFrame.midY - radius,
            width: radius * 2,
            height: radius * 2
        )
    }

    func test_centeredSummon_1440x900And1280x800_anchors18ptBelowVisibleDiscWithoutFlipping() {
        let screens = [
            NSRect(x: 0, y: 0, width: 1440, height: 900),
            NSRect(x: 0, y: 0, width: 1280, height: 800),
        ]
        let scales: [CGFloat] = [1.0, 1.25]

        for screen in screens {
            for scale in scales {
                let panelSide = defaultTotalDiameter * scale
                let panelFrame = NSRect(
                    x: screen.midX - panelSide / 2,
                    y: screen.midY - panelSide / 2,
                    width: panelSide,
                    height: panelSide
                )

                let anchor = OnboardingOverlay.visibleAnchorFrame(
                    forPanelFrame: panelFrame,
                    discDiameter: defaultDiscDiameter,
                    wheelScale: scale,
                    hasProfileStrip: true,
                    edgeAnchor: .none
                )

                let discRect = visibleDiscRect(
                    in: panelFrame,
                    discDiameter: defaultDiscDiameter,
                    wheelScale: scale
                )
                let stripBand = profileTabBarBand(
                    in: panelFrame,
                    wheelScale: scale,
                    edgeAnchor: .none
                )

                XCTAssertEqual(anchor.minY, discRect.minY, accuracy: accuracy)
                XCTAssertEqual(anchor.maxY, stripBand.maxY, accuracy: accuracy)

                let overlayPanel = OnboardingOverlay.chipFrame(
                    forHalo: anchor,
                    in: screen,
                    chipSize: chipSize,
                    panelSize: panelSize
                )
                let chip = chipBounds(fromPanelFrame: overlayPanel)

                XCTAssertEqual(
                    chip.maxY,
                    discRect.minY - 18,
                    accuracy: accuracy,
                    "Chip must sit 18pt below visible disc (screen=\(screen.size), scale=\(scale))"
                )
                XCTAssertLessThan(chip.maxY, discRect.minY, "Must not flip to top")
                XCTAssertGreaterThanOrEqual(chip.minY, screen.minY + 8 - accuracy)
                XCTAssertFalse(chip.intersects(discRect), "Chip must not overlap visible disc")
                XCTAssertFalse(chip.intersects(stripBand), "Chip must not overlap ProfileTabBar")
            }
        }
    }

    func test_bottomEdgeSummonWithProfileStrip_flips18ptAboveRealProfileTabBar() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let scale: CGFloat = 1.0
        // Wheel disc resting near bottom edge so chip cannot fit below and flips above.
        let panelFrame = NSRect(
            x: screen.midX - defaultTotalDiameter / 2,
            y: 200 - defaultTotalDiameter / 2,
            width: defaultTotalDiameter,
            height: defaultTotalDiameter
        )

        let anchor = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: defaultDiscDiameter,
            wheelScale: scale,
            hasProfileStrip: true,
            edgeAnchor: .bottom
        )

        let discRect = visibleDiscRect(
            in: panelFrame,
            discDiameter: defaultDiscDiameter,
            wheelScale: scale
        )
        let stripBand = profileTabBarBand(
            in: panelFrame,
            wheelScale: scale,
            edgeAnchor: .bottom
        )
        XCTAssertEqual(anchor.maxY, stripBand.maxY, accuracy: accuracy)
        XCTAssertEqual(anchor.minY, discRect.minY, accuracy: accuracy)

        let overlayPanel = OnboardingOverlay.chipFrame(
            forHalo: anchor,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        let chip = chipBounds(fromPanelFrame: overlayPanel)

        XCTAssertEqual(chip.minY, stripBand.maxY + 18, accuracy: accuracy)
        XCTAssertFalse(chip.intersects(discRect), "Flipped chip must clear visible disc")
        XCTAssertFalse(chip.intersects(stripBand), "Flipped chip must clear real ProfileTabBar band")
        XCTAssertLessThanOrEqual(chip.maxY, screen.maxY - 8 + accuracy)
    }

    func test_topEdgeSummonWithProfileStrip_sits18ptBelowBottomFlippedRealProfileTabBar() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let scale: CGFloat = 1.0
        // Wheel disc near top edge of screen; ProfileTabBar flips below the disc.
        let panelFrame = NSRect(
            x: screen.midX - defaultTotalDiameter / 2,
            y: 700 - defaultTotalDiameter / 2,
            width: defaultTotalDiameter,
            height: defaultTotalDiameter
        )

        let anchor = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: defaultDiscDiameter,
            wheelScale: scale,
            hasProfileStrip: true,
            edgeAnchor: .top
        )

        let discRect = visibleDiscRect(
            in: panelFrame,
            discDiameter: defaultDiscDiameter,
            wheelScale: scale
        )
        let stripBand = profileTabBarBand(
            in: panelFrame,
            wheelScale: scale,
            edgeAnchor: .top
        )
        XCTAssertEqual(anchor.minY, stripBand.minY, accuracy: accuracy)
        XCTAssertEqual(anchor.maxY, discRect.maxY, accuracy: accuracy)

        let overlayPanel = OnboardingOverlay.chipFrame(
            forHalo: anchor,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        let chip = chipBounds(fromPanelFrame: overlayPanel)

        XCTAssertEqual(chip.maxY, stripBand.minY - 18, accuracy: accuracy)
        XCTAssertFalse(chip.intersects(discRect), "Chip must clear visible disc")
        XCTAssertFalse(chip.intersects(stripBand), "Chip must clear bottom-flipped real ProfileTabBar band")
        XCTAssertGreaterThanOrEqual(chip.minY, screen.minY + 8 - accuracy)
    }

    func test_singleRingSizes280_380_440AndScales_clearRealProfileTabBarWith18ptGap() {
        let screen = NSRect(x: 0, y: 0, width: 2560, height: 1440)
        let haloDiameters: [CGFloat] = [280, 380, 440]
        let scales: [CGFloat] = [1.0, 1.25]

        for haloDiameter in haloDiameters {
            let totalDiameter = haloDiameter + 280
            for scale in scales {
                let panelSide = totalDiameter * scale
                let discRadius = (haloDiameter * scale) / 2
                let context = "halo=\(haloDiameter) scale=\(scale)"

                // 1. Centered (.none): 18pt below visible disc.
                let centeredPanel = NSRect(
                    x: screen.midX - panelSide / 2,
                    y: screen.midY - panelSide / 2,
                    width: panelSide,
                    height: panelSide
                )
                let centeredAnchor = OnboardingOverlay.visibleAnchorFrame(
                    forPanelFrame: centeredPanel,
                    discDiameter: haloDiameter,
                    wheelScale: scale,
                    hasProfileStrip: true,
                    edgeAnchor: .none
                )
                let centeredChip = chipBounds(fromPanelFrame: OnboardingOverlay.chipFrame(
                    forHalo: centeredAnchor,
                    in: screen,
                    chipSize: chipSize,
                    panelSize: panelSize
                ))
                let centeredDisc = visibleDiscRect(in: centeredPanel, discDiameter: haloDiameter, wheelScale: scale)
                let centeredStrip = profileTabBarBand(in: centeredPanel, wheelScale: scale, edgeAnchor: .none)
                XCTAssertEqual(centeredChip.maxY, centeredDisc.minY - 18, accuracy: accuracy, context)
                XCTAssertFalse(centeredChip.intersects(centeredDisc), context)
                XCTAssertFalse(centeredChip.intersects(centeredStrip), context)

                // 2. Bottom edge (.bottom): flips 18pt above ProfileTabBar outer edge.
                let bottomPanel = NSRect(
                    x: screen.midX - panelSide / 2,
                    y: (discRadius + 20) - panelSide / 2,
                    width: panelSide,
                    height: panelSide
                )
                let bottomAnchor = OnboardingOverlay.visibleAnchorFrame(
                    forPanelFrame: bottomPanel,
                    discDiameter: haloDiameter,
                    wheelScale: scale,
                    hasProfileStrip: true,
                    edgeAnchor: .bottom
                )
                let bottomChip = chipBounds(fromPanelFrame: OnboardingOverlay.chipFrame(
                    forHalo: bottomAnchor,
                    in: screen,
                    chipSize: chipSize,
                    panelSize: panelSize
                ))
                let bottomDisc = visibleDiscRect(in: bottomPanel, discDiameter: haloDiameter, wheelScale: scale)
                let bottomStrip = profileTabBarBand(in: bottomPanel, wheelScale: scale, edgeAnchor: .bottom)
                XCTAssertEqual(bottomChip.minY, bottomStrip.maxY + 18, accuracy: accuracy, context)
                XCTAssertFalse(bottomChip.intersects(bottomDisc), context)
                XCTAssertFalse(bottomChip.intersects(bottomStrip), context)

                // 3. Top edge (.top): sits 18pt below bottom-flipped ProfileTabBar outer edge.
                let topPanel = NSRect(
                    x: screen.midX - panelSide / 2,
                    y: (screen.maxY - discRadius - 20) - panelSide / 2,
                    width: panelSide,
                    height: panelSide
                )
                let topAnchor = OnboardingOverlay.visibleAnchorFrame(
                    forPanelFrame: topPanel,
                    discDiameter: haloDiameter,
                    wheelScale: scale,
                    hasProfileStrip: true,
                    edgeAnchor: .top
                )
                let topChip = chipBounds(fromPanelFrame: OnboardingOverlay.chipFrame(
                    forHalo: topAnchor,
                    in: screen,
                    chipSize: chipSize,
                    panelSize: panelSize
                ))
                let topDisc = visibleDiscRect(in: topPanel, discDiameter: haloDiameter, wheelScale: scale)
                let topStrip = profileTabBarBand(in: topPanel, wheelScale: scale, edgeAnchor: .top)
                XCTAssertEqual(topChip.maxY, topStrip.minY - 18, accuracy: accuracy, context)
                XCTAssertFalse(topChip.intersects(topDisc), context)
                XCTAssertFalse(topChip.intersects(topStrip), context)
            }
        }
    }

    func test_multiRing18Slots_clearsRealProfileTabBarAcrossAllEdgeAnchorsAndScales() {
        let screen = NSRect(x: 0, y: 0, width: 2560, height: 1440)
        let layout = RadialGeometry.liveRingLayout(slotCount: 18)
        XCTAssertTrue(layout.isMultiRing)
        // Multi-ring envelope adds 200pt breathing room around discDiameter.
        let totalDiameters: [CGFloat] = [layout.totalDiameter, layout.discDiameter + 200]
        let scales: [CGFloat] = [1.0, 1.25]

        for totalDiameter in totalDiameters {
            for scale in scales {
                let panelSide = totalDiameter * scale
                let discRadius = (layout.discDiameter * scale) / 2
                let context = "multiRing18 total=\(totalDiameter) disc=\(layout.discDiameter) scale=\(scale)"

                // 1. Centered (.none): 18pt below visible disc, clear of top ProfileTabBar.
                let centeredPanel = NSRect(
                    x: screen.midX - panelSide / 2,
                    y: screen.midY - panelSide / 2,
                    width: panelSide,
                    height: panelSide
                )
                let centeredAnchor = OnboardingOverlay.visibleAnchorFrame(
                    forPanelFrame: centeredPanel,
                    discDiameter: layout.discDiameter,
                    wheelScale: scale,
                    hasProfileStrip: true,
                    edgeAnchor: .none
                )
                let centeredDisc = visibleDiscRect(in: centeredPanel, discDiameter: layout.discDiameter, wheelScale: scale)
                let centeredStrip = profileTabBarBand(in: centeredPanel, wheelScale: scale, edgeAnchor: .none)
                XCTAssertEqual(centeredAnchor.minY, centeredDisc.minY, accuracy: accuracy, context)
                XCTAssertEqual(centeredAnchor.maxY, centeredStrip.maxY, accuracy: accuracy, context)
                XCTAssertGreaterThan(centeredAnchor.maxY, centeredDisc.maxY, "Strip extends past multi-ring disc (\(context))")

                let centeredChip = chipBounds(fromPanelFrame: OnboardingOverlay.chipFrame(
                    forHalo: centeredAnchor,
                    in: screen,
                    chipSize: chipSize,
                    panelSize: panelSize
                ))
                XCTAssertEqual(centeredChip.maxY, centeredDisc.minY - 18, accuracy: accuracy, context)
                XCTAssertFalse(centeredChip.intersects(centeredDisc), context)
                XCTAssertFalse(centeredChip.intersects(centeredStrip), context)

                // 2. Bottom edge (.bottom): flips 18pt above ProfileTabBar outer edge.
                let bottomPanel = NSRect(
                    x: screen.midX - panelSide / 2,
                    y: (discRadius + 20) - panelSide / 2,
                    width: panelSide,
                    height: panelSide
                )
                let bottomAnchor = OnboardingOverlay.visibleAnchorFrame(
                    forPanelFrame: bottomPanel,
                    discDiameter: layout.discDiameter,
                    wheelScale: scale,
                    hasProfileStrip: true,
                    edgeAnchor: .bottom
                )
                let bottomDisc = visibleDiscRect(in: bottomPanel, discDiameter: layout.discDiameter, wheelScale: scale)
                let bottomStrip = profileTabBarBand(in: bottomPanel, wheelScale: scale, edgeAnchor: .bottom)
                let bottomChip = chipBounds(fromPanelFrame: OnboardingOverlay.chipFrame(
                    forHalo: bottomAnchor,
                    in: screen,
                    chipSize: chipSize,
                    panelSize: panelSize
                ))
                XCTAssertEqual(bottomChip.minY, bottomStrip.maxY + 18, accuracy: accuracy, context)
                XCTAssertFalse(bottomChip.intersects(bottomDisc), context)
                XCTAssertFalse(bottomChip.intersects(bottomStrip), context)

                // 3. Top edge (.top): sits 18pt below bottom-flipped ProfileTabBar outer edge.
                let topPanel = NSRect(
                    x: screen.midX - panelSide / 2,
                    y: (screen.maxY - discRadius - 20) - panelSide / 2,
                    width: panelSide,
                    height: panelSide
                )
                let topAnchor = OnboardingOverlay.visibleAnchorFrame(
                    forPanelFrame: topPanel,
                    discDiameter: layout.discDiameter,
                    wheelScale: scale,
                    hasProfileStrip: true,
                    edgeAnchor: .top
                )
                let topDisc = visibleDiscRect(in: topPanel, discDiameter: layout.discDiameter, wheelScale: scale)
                let topStrip = profileTabBarBand(in: topPanel, wheelScale: scale, edgeAnchor: .top)
                let topChip = chipBounds(fromPanelFrame: OnboardingOverlay.chipFrame(
                    forHalo: topAnchor,
                    in: screen,
                    chipSize: chipSize,
                    panelSize: panelSize
                ))
                XCTAssertEqual(topChip.maxY, topStrip.minY - 18, accuracy: accuracy, context)
                XCTAssertFalse(topChip.intersects(topDisc), context)
                XCTAssertFalse(topChip.intersects(topStrip), context)
            }
        }
    }

    func test_largeDisplay2560x1440_anchors18ptBelowVisibleDiscNot158ptAway() {
        let screen = NSRect(x: 0, y: 0, width: 2560, height: 1440)
        let panelFrame = NSRect(
            x: screen.midX - defaultTotalDiameter / 2,
            y: screen.midY - defaultTotalDiameter / 2,
            width: defaultTotalDiameter,
            height: defaultTotalDiameter
        )

        let anchor = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: defaultDiscDiameter,
            wheelScale: 1.0,
            hasProfileStrip: false,
            edgeAnchor: .none
        )

        let overlayPanel = OnboardingOverlay.chipFrame(
            forHalo: anchor,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        let chip = chipBounds(fromPanelFrame: overlayPanel)
        let discBottomY = panelFrame.midY - defaultDiscDiameter / 2
        let gapFromVisibleDisc = discBottomY - chip.maxY

        XCTAssertEqual(gapFromVisibleDisc, 18, accuracy: accuracy)

        // Contrast against raw panelFrame, which sits 140pt below the disc rim (158pt total gap).
        let legacyPanel = OnboardingOverlay.chipFrame(
            forHalo: panelFrame,
            in: screen,
            chipSize: chipSize,
            panelSize: panelSize
        )
        let legacyChip = chipBounds(fromPanelFrame: legacyPanel)
        XCTAssertEqual(discBottomY - legacyChip.maxY, 158, accuracy: accuracy)
    }

    func test_invalidAndOverflowInputs_fallBackCleanly() {
        let panelFrame = NSRect(
            x: 720 - defaultTotalDiameter / 2,
            y: 450 - defaultTotalDiameter / 2,
            width: defaultTotalDiameter,
            height: defaultTotalDiameter
        )

        // Invalid or overflowing panelFrames fall back cleanly to panelFrame.
        let hugeHalf = CGFloat.greatestFiniteMagnitude * 0.75
        let badPanels: [NSRect] = [
            .zero,
            .null,
            .infinite,
            NSRect(x: 0, y: 0, width: -100, height: 660),
            NSRect(x: CGFloat.nan, y: 0, width: 660, height: 660),
            NSRect(x: 0, y: CGFloat.infinity, width: 660, height: 660),
            NSRect(x: hugeHalf, y: 0, width: hugeHalf, height: 660),
            NSRect(x: 0, y: hugeHalf, width: 660, height: hugeHalf),
        ]
        for badPanel in badPanels {
            let result = OnboardingOverlay.visibleAnchorFrame(
                forPanelFrame: badPanel,
                discDiameter: defaultDiscDiameter,
                wheelScale: 1.0,
                hasProfileStrip: true,
                edgeAnchor: .none
            )
            XCTAssertEqual(result.isNull, badPanel.isNull)
            if !badPanel.isNull && badPanel.origin.x.isFinite && badPanel.origin.y.isFinite {
                XCTAssertEqual(result.origin.x, badPanel.origin.x)
                XCTAssertEqual(result.origin.y, badPanel.origin.y)
            }
        }

        for badScalar in [CGFloat.nan, .infinity, -.infinity, 0, -50] {
            let badDisc = OnboardingOverlay.visibleAnchorFrame(
                forPanelFrame: panelFrame,
                discDiameter: badScalar,
                wheelScale: 1.0,
                hasProfileStrip: true,
                edgeAnchor: .none
            )
            XCTAssertEqual(badDisc, panelFrame)

            let badScale = OnboardingOverlay.visibleAnchorFrame(
                forPanelFrame: panelFrame,
                discDiameter: defaultDiscDiameter,
                wheelScale: badScalar,
                hasProfileStrip: true,
                edgeAnchor: .none
            )
            XCTAssertEqual(badScale, panelFrame)
        }

        // Huge finite wheelScale clamps to panelFrame bounds without overflowing.
        let hugeScale = OnboardingOverlay.visibleAnchorFrame(
            forPanelFrame: panelFrame,
            discDiameter: defaultDiscDiameter,
            wheelScale: .greatestFiniteMagnitude,
            hasProfileStrip: true,
            edgeAnchor: .bottom
        )
        XCTAssertTrue(hugeScale.origin.x.isFinite && hugeScale.origin.y.isFinite)
        XCTAssertEqual(hugeScale.width, panelFrame.width, accuracy: accuracy)
        XCTAssertEqual(hugeScale.height, panelFrame.height, accuracy: accuracy)
    }

    func test_liveOverlay_presentAndRefitToAnchor_usesUpdatedProviderAndFallsBackOnOverflow() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        let screen = try XCTUnwrap(NSScreen.main, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let visible = screen.visibleFrame
        let panelFrame = NSRect(
            x: visible.midX - defaultTotalDiameter / 2,
            y: visible.midY - defaultTotalDiameter / 2,
            width: defaultTotalDiameter,
            height: defaultTotalDiameter
        )
        let anchorPanel = NSPanel(
            contentRect: panelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        anchorPanel.level = .popUpMenu
        anchorPanel.orderFrontRegardless()
        addTeardownBlock { anchorPanel.orderOut(nil) }

        @MainActor
        final class ProviderState {
            var scale: CGFloat = 1.0
            var hasStrip = false
            var edgeAnchor: SummonEdgeAnchor = .none
            var overrideRect: NSRect?
        }
        let providerState = ProviderState()

        let provider: @MainActor (NSWindow) -> NSRect = { [defaultDiscDiameter] panel in
            if let overrideRect = providerState.overrideRect {
                return overrideRect
            }
            return OnboardingOverlay.visibleAnchorFrame(
                forPanelFrame: panel.frame,
                discDiameter: defaultDiscDiameter,
                wheelScale: providerState.scale,
                hasProfileStrip: providerState.hasStrip,
                edgeAnchor: providerState.edgeAnchor
            )
        }

        let overlay = OnboardingOverlay()
        overlay.reduceMotionOverride = true
        addTeardownBlock {
            overlay.dismiss()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        }

        overlay.present(over: anchorPanel, trigger: .leftOption, anchorRectProvider: provider)
        XCTAssertTrue(overlay.isWindowVisible)

        let expectedInitialAnchor = provider(anchorPanel)
        let expectedInitialFrame = OnboardingOverlay.chipFrame(
            forHalo: expectedInitialAnchor,
            in: visible,
            chipSize: chipSize,
            panelSize: panelSize
        )
        let actualInitialFrame = try XCTUnwrap(overlay.windowFrame)
        XCTAssertEqual(actualInitialFrame.origin.x, expectedInitialFrame.origin.x, accuracy: 1.0)
        XCTAssertEqual(actualInitialFrame.origin.y, expectedInitialFrame.origin.y, accuracy: 1.0)

        // Update provider state (e.g. top-edge flip with profile strip + larger scale) and refit.
        providerState.scale = 1.15
        providerState.hasStrip = true
        providerState.edgeAnchor = .top
        overlay.refitToAnchor()

        let expectedUpdatedAnchor = provider(anchorPanel)
        XCTAssertNotEqual(expectedUpdatedAnchor.minY, expectedInitialAnchor.minY)
        let expectedUpdatedFrame = OnboardingOverlay.chipFrame(
            forHalo: expectedUpdatedAnchor,
            in: visible,
            chipSize: chipSize,
            panelSize: panelSize
        )
        let actualUpdatedFrame = try XCTUnwrap(overlay.windowFrame)
        XCTAssertEqual(actualUpdatedFrame.origin.x, expectedUpdatedFrame.origin.x, accuracy: 1.0)
        XCTAssertEqual(actualUpdatedFrame.origin.y, expectedUpdatedFrame.origin.y, accuracy: 1.0)

        // Huge-origin overflowing rect returned by provider (origin + size overflows
        // IEEE-754 maxX/midX to infinity) falls back cleanly to anchorPanel.frame.
        let hugeHalf = CGFloat.greatestFiniteMagnitude * 0.75
        providerState.overrideRect = NSRect(
            x: hugeHalf,
            y: hugeHalf,
            width: hugeHalf,
            height: hugeHalf
        )
        overlay.refitToAnchor()

        let expectedFallbackFrame = OnboardingOverlay.chipFrame(
            forHalo: anchorPanel.frame,
            in: visible,
            chipSize: chipSize,
            panelSize: panelSize
        )
        let actualFallbackFrame = try XCTUnwrap(overlay.windowFrame)
        XCTAssertTrue(actualFallbackFrame.origin.x.isFinite && actualFallbackFrame.origin.y.isFinite)
        XCTAssertEqual(actualFallbackFrame.origin.x, expectedFallbackFrame.origin.x, accuracy: 1.0)
        XCTAssertEqual(actualFallbackFrame.origin.y, expectedFallbackFrame.origin.y, accuracy: 1.0)
    }
}
