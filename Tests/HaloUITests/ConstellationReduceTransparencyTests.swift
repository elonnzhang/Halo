import AppKit
import SwiftUI
import XCTest
import HaloCore
@testable import HaloUI

@MainActor
final class ConstellationReduceTransparencyTests: XCTestCase {
    private let accuracy: Double = 0.0001
    private let cgAccuracy: CGFloat = 0.0001

    private func makeSampleNodes() -> [ConstellationNodeInput] {
        let color = IdentityColor(lightness: 0.72, chroma: 0.14, hue: 215)
        return [
            ConstellationNodeInput(
                id: "com.microsoft.VSCode",
                label: "Visual Studio Code",
                activations7d: 142,
                normalizedScore: 1.0,
                activationShare: 0.42,
                source: .pinned,
                isSlotted: true,
                slotIndex: 0,
                color: color
            ),
            ConstellationNodeInput(
                id: "com.apple.Safari",
                label: "Safari",
                activations7d: 96,
                normalizedScore: 0.74,
                activationShare: 0.28,
                source: .mfu,
                isSlotted: true,
                slotIndex: 1,
                color: color
            ),
            ConstellationNodeInput(
                id: "com.apple.Terminal",
                label: "Terminal",
                activations7d: 58,
                normalizedScore: 0.50,
                activationShare: 0.18,
                source: .openApp,
                isSlotted: true,
                slotIndex: 2,
                color: color
            ),
            ConstellationNodeInput(
                id: "com.apple.Notes",
                label: "Notes",
                activations7d: 18,
                normalizedScore: 0.18,
                activationShare: 0.05,
                source: .empty,
                isSlotted: false,
                slotIndex: nil,
                color: color
            ),
        ]
    }

    func test_constellationChromeStyle_standardAndHighContrastWithoutReduceTransparencyUnchanged() {
        for isDark in [true, false] {
            let stdDefault = AppConstellationView.chromeStyle(highContrast: false, isDark: isDark)
            let stdExplicit = AppConstellationView.chromeStyle(
                highContrast: false,
                reduceTransparency: false,
                isDark: isDark
            )
            XCTAssertEqual(stdDefault, stdExplicit)
            XCTAssertEqual(stdDefault.innerOrbitOpacity, 0.10, accuracy: accuracy)
            XCTAssertEqual(stdDefault.outerOrbitOpacity, 0.09, accuracy: accuracy)
            XCTAssertEqual(stdDefault.orbitLineWidth, 0.75, accuracy: cgAccuracy)
            XCTAssertEqual(stdDefault.stageBorderTopOpacity, 0.22, accuracy: accuracy)
            XCTAssertEqual(stdDefault.stageBorderWidth, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(stdDefault.footerBackgroundOpacity, 0.18, accuracy: accuracy)
            XCTAssertEqual(stdDefault.footerDividerOpacity, 0.07, accuracy: accuracy)
            XCTAssertEqual(stdDefault.footerDividerHeight, 0.75, accuracy: cgAccuracy)
            XCTAssertEqual(stdDefault.secondaryTextOpacity, 0.62, accuracy: accuracy)
            XCTAssertEqual(stdDefault.sourceBadgeBorderOpacity, 0.0, accuracy: accuracy)
            XCTAssertEqual(stdDefault.sourceBadgeBorderWidth, 0.0, accuracy: cgAccuracy)
            XCTAssertEqual(stdDefault.starDiscFillOpacity, 0.38, accuracy: accuracy)
            XCTAssertEqual(stdDefault.nebulaOpacityMultiplier, 1.0, accuracy: accuracy)
            XCTAssertFalse(stdDefault.sourceBadgeUsesOpaqueBase)
            XCTAssertEqual(stdDefault.sourceBadgeTintOverlayOpacity, 0.16, accuracy: accuracy)

            let hcDefault = AppConstellationView.chromeStyle(highContrast: true, isDark: isDark)
            let hcExplicit = AppConstellationView.chromeStyle(
                highContrast: true,
                reduceTransparency: false,
                isDark: isDark
            )
            XCTAssertEqual(hcDefault, hcExplicit)
            XCTAssertEqual(hcDefault.innerOrbitOpacity, isDark ? 0.34 : 0.38, accuracy: accuracy)
            XCTAssertEqual(hcDefault.outerOrbitOpacity, isDark ? 0.30 : 0.34, accuracy: accuracy)
            XCTAssertEqual(hcDefault.orbitLineWidth, 1.25, accuracy: cgAccuracy)
            XCTAssertEqual(hcDefault.stageBorderTopOpacity, isDark ? 0.62 : 0.54, accuracy: accuracy)
            XCTAssertEqual(hcDefault.stageBorderWidth, 1.5, accuracy: cgAccuracy)
            XCTAssertEqual(hcDefault.footerBackgroundOpacity, isDark ? 0.34 : 0.38, accuracy: accuracy)
            XCTAssertEqual(hcDefault.footerDividerOpacity, isDark ? 0.34 : 0.38, accuracy: accuracy)
            XCTAssertEqual(hcDefault.footerDividerHeight, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(hcDefault.secondaryTextOpacity, isDark ? 0.88 : 0.90, accuracy: accuracy)
            XCTAssertEqual(hcDefault.sourceBadgeBorderOpacity, 0.72, accuracy: accuracy)
            XCTAssertEqual(hcDefault.sourceBadgeBorderWidth, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(hcDefault.starDiscFillOpacity, 0.38, accuracy: accuracy)
            XCTAssertEqual(hcDefault.nebulaOpacityMultiplier, 1.0, accuracy: accuracy)
            XCTAssertFalse(hcDefault.sourceBadgeUsesOpaqueBase)
            XCTAssertEqual(hcDefault.sourceBadgeTintOverlayOpacity, 0.16, accuracy: accuracy)
        }
    }

    func test_constellationChromeStyle_reduceTransparencySwitchesToOpaqueFooterStarAndBorderedBadge() {
        for isDark in [true, false] {
            let std = AppConstellationView.chromeStyle(
                highContrast: false,
                reduceTransparency: false,
                isDark: isDark
            )
            let rt = AppConstellationView.chromeStyle(
                highContrast: false,
                reduceTransparency: true,
                isDark: isDark
            )
            let rtHC = AppConstellationView.chromeStyle(
                highContrast: true,
                reduceTransparency: true,
                isDark: isDark
            )

            // RT (standard contrast): opaque footer, opaque star disc, zero nebula, bordered opaque-base badge.
            XCTAssertEqual(rt.starDiscFillOpacity, 0.94, accuracy: accuracy)
            XCTAssertEqual(rt.nebulaOpacityMultiplier, 0.0, accuracy: accuracy)
            XCTAssertTrue(rt.sourceBadgeUsesOpaqueBase)
            XCTAssertEqual(rt.sourceBadgeOpaqueBaseWhite, 0.12, accuracy: accuracy)
            XCTAssertEqual(rt.sourceBadgeTintOverlayOpacity, 0.24, accuracy: accuracy)
            XCTAssertEqual(rt.footerBackgroundOpacity, 0.96, accuracy: accuracy)
            XCTAssertEqual(rt.footerDividerOpacity, 0.26, accuracy: accuracy)
            XCTAssertEqual(rt.footerDividerHeight, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(rt.innerOrbitOpacity, 0.24, accuracy: accuracy)
            XCTAssertEqual(rt.outerOrbitOpacity, 0.20, accuracy: accuracy)
            XCTAssertEqual(rt.orbitLineWidth, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(rt.stageBorderTopOpacity, 0.36, accuracy: accuracy)
            XCTAssertEqual(rt.stageBorderWidth, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(rt.sourceBadgeBorderWidth, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(rt.sourceBadgeBorderOpacity, 0.58, accuracy: accuracy)
            XCTAssertEqual(rt.secondaryTextOpacity, 0.82, accuracy: accuracy)

            XCTAssertGreaterThan(rt.footerBackgroundOpacity, std.footerBackgroundOpacity)
            XCTAssertGreaterThan(rt.footerDividerOpacity, std.footerDividerOpacity)
            XCTAssertGreaterThan(rt.starDiscFillOpacity, std.starDiscFillOpacity)
            XCTAssertGreaterThan(rt.sourceBadgeBorderWidth, std.sourceBadgeBorderWidth)
            XCTAssertGreaterThan(rt.innerOrbitOpacity, std.innerOrbitOpacity)
            XCTAssertGreaterThan(rt.outerOrbitOpacity, std.outerOrbitOpacity)

            // RT + HC: strictly strengthens every chrome token over RT-only.
            XCTAssertEqual(rtHC.starDiscFillOpacity, 0.98, accuracy: accuracy)
            XCTAssertEqual(rtHC.nebulaOpacityMultiplier, 0.0, accuracy: accuracy)
            XCTAssertTrue(rtHC.sourceBadgeUsesOpaqueBase)
            XCTAssertEqual(rtHC.sourceBadgeOpaqueBaseWhite, 0.08, accuracy: accuracy)
            XCTAssertEqual(rtHC.sourceBadgeTintOverlayOpacity, 0.28, accuracy: accuracy)
            XCTAssertEqual(rtHC.footerBackgroundOpacity, 0.98, accuracy: accuracy)
            XCTAssertEqual(rtHC.footerDividerOpacity, 0.44, accuracy: accuracy)
            XCTAssertEqual(rtHC.footerDividerHeight, 1.0, accuracy: cgAccuracy)
            XCTAssertEqual(rtHC.innerOrbitOpacity, 0.40, accuracy: accuracy)
            XCTAssertEqual(rtHC.outerOrbitOpacity, 0.36, accuracy: accuracy)
            XCTAssertEqual(rtHC.orbitLineWidth, 1.25, accuracy: cgAccuracy)
            XCTAssertEqual(rtHC.stageBorderTopOpacity, 0.66, accuracy: accuracy)
            XCTAssertEqual(rtHC.stageBorderWidth, 1.5, accuracy: cgAccuracy)
            XCTAssertEqual(rtHC.sourceBadgeBorderWidth, 1.25, accuracy: cgAccuracy)
            XCTAssertEqual(rtHC.sourceBadgeBorderOpacity, 0.82, accuracy: accuracy)
            XCTAssertEqual(rtHC.secondaryTextOpacity, 0.92, accuracy: accuracy)

            XCTAssertGreaterThan(rtHC.starDiscFillOpacity, rt.starDiscFillOpacity)
            XCTAssertGreaterThan(rtHC.footerBackgroundOpacity, rt.footerBackgroundOpacity)
            XCTAssertGreaterThan(rtHC.footerDividerOpacity, rt.footerDividerOpacity)
            XCTAssertGreaterThan(rtHC.innerOrbitOpacity, rt.innerOrbitOpacity)
            XCTAssertGreaterThan(rtHC.outerOrbitOpacity, rt.outerOrbitOpacity)
            XCTAssertGreaterThan(rtHC.orbitLineWidth, rt.orbitLineWidth)
            XCTAssertGreaterThan(rtHC.stageBorderTopOpacity, rt.stageBorderTopOpacity)
            XCTAssertGreaterThan(rtHC.stageBorderWidth, rt.stageBorderWidth)
            XCTAssertGreaterThan(rtHC.sourceBadgeBorderWidth, rt.sourceBadgeBorderWidth)
            XCTAssertGreaterThan(rtHC.sourceBadgeBorderOpacity, rt.sourceBadgeBorderOpacity)
            XCTAssertGreaterThan(rtHC.secondaryTextOpacity, rt.secondaryTextOpacity)
        }
    }

    func test_appConstellationViewAndFooterBar_mountCleanlyWithReduceTransparencyOverride() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let nodes = makeSampleNodes()
        let selected = nodes[0]

        for highContrast in [false, true] {
            for reduceTransparency in [false, true] {
                let constellation = AppConstellationView(
                    nodes: nodes,
                    canTogglePin: true,
                    pinnedBundleIDs: [selected.id],
                    onTogglePin: { _ in },
                    highContrastOverride: highContrast,
                    reduceTransparencyOverride: reduceTransparency,
                    isPrefetchEnabled: false,
                    isInteractive: true,
                    initialSelectedID: selected.id
                )
                let constellationHost = NSHostingView(rootView: constellation.frame(width: 640, height: 280))
                constellationHost.frame = NSRect(x: 0, y: 0, width: 640, height: 280)
                constellationHost.layoutSubtreeIfNeeded()
                XCTAssertTrue(constellationHost.fittingSize.width.isFinite)
                XCTAssertTrue(constellationHost.fittingSize.height.isFinite)
                XCTAssertGreaterThan(constellationHost.fittingSize.width, 0)
                XCTAssertGreaterThan(constellationHost.fittingSize.height, 0)

                let detailsFooter = ConstellationFooterBar(
                    activeNode: selected,
                    hasOpenSource: true,
                    isSelected: true,
                    isPinned: true,
                    canTogglePin: true,
                    isInteractive: true,
                    highContrastOverride: highContrast,
                    reduceTransparencyOverride: reduceTransparency,
                    hostIsDarkOverride: true,
                    onTogglePin: { _ in }
                )
                .environment(\.colorScheme, .dark)
                let detailsHost = NSHostingView(rootView: detailsFooter.frame(width: 640))
                detailsHost.frame = NSRect(x: 0, y: 0, width: 640, height: 120)
                detailsHost.layoutSubtreeIfNeeded()
                XCTAssertTrue(detailsHost.fittingSize.height.isFinite)
                XCTAssertGreaterThanOrEqual(
                    detailsHost.fittingSize.height,
                    AppConstellationView.FooterLayoutPolicy.singleRowMinHeight
                )

                let legendFooter = ConstellationFooterBar(
                    activeNode: nil,
                    hasOpenSource: true,
                    isSelected: false,
                    isPinned: false,
                    canTogglePin: false,
                    isInteractive: true,
                    highContrastOverride: highContrast,
                    reduceTransparencyOverride: reduceTransparency,
                    hostIsDarkOverride: false,
                    onTogglePin: nil
                )
                .environment(\.colorScheme, .dark)
                let legendHost = NSHostingView(rootView: legendFooter.frame(width: 640))
                legendHost.frame = NSRect(x: 0, y: 0, width: 640, height: 120)
                legendHost.layoutSubtreeIfNeeded()
                XCTAssertTrue(legendHost.fittingSize.height.isFinite)
                XCTAssertGreaterThanOrEqual(
                    legendHost.fittingSize.height,
                    AppConstellationView.FooterLayoutPolicy.singleRowMinHeight
                )
            }
        }
    }
}
