import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

final class ConstellationFooterLayoutTests: XCTestCase {
    private let sampleColor = IdentityColor(lightness: 0.72, chroma: 0.14, hue: 215)

    private func makeNodes(includeOpenSource: Bool) -> [ConstellationNodeInput] {
        var nodes: [ConstellationNodeInput] = [
            ConstellationNodeInput(
                id: "com.microsoft.VSCode",
                label: "Visual Studio Code",
                activations7d: 142,
                normalizedScore: 1.0,
                activationShare: 0.385,
                source: .pinned,
                isSlotted: true,
                slotIndex: 0,
                color: sampleColor
            ),
            ConstellationNodeInput(
                id: "com.apple.Safari",
                label: "Safari",
                activations7d: 96,
                normalizedScore: 0.72,
                activationShare: 0.24,
                source: .mfu,
                isSlotted: true,
                slotIndex: 1,
                color: sampleColor
            ),
            ConstellationNodeInput(
                id: "com.apple.Terminal",
                label: "Terminal",
                activations7d: 64,
                normalizedScore: 0.55,
                activationShare: 0.16,
                source: .mru,
                isSlotted: true,
                slotIndex: 2,
                color: sampleColor
            ),
            ConstellationNodeInput(
                id: "com.apple.Notes",
                label: "Notes",
                activations7d: 18,
                normalizedScore: 0.18,
                activationShare: 0.045,
                source: .empty,
                isSlotted: false,
                slotIndex: nil,
                color: sampleColor
            ),
        ]
        if includeOpenSource {
            nodes.insert(
                ConstellationNodeInput(
                    id: "com.apple.Preview",
                    label: "Preview",
                    activations7d: 32,
                    normalizedScore: 0.35,
                    activationShare: 0.08,
                    source: .openApp,
                    isSlotted: true,
                    slotIndex: 3,
                    color: sampleColor
                ),
                at: 3
            )
        }
        return nodes
    }

    // MARK: - Policy thresholds & fallbacks

    func testFooterLayoutPolicyConstantsAndLegendThresholds() {
        typealias Policy = AppConstellationView.FooterLayoutPolicy

        XCTAssertEqual(Policy.singleRowMinHeight, 38)
        XCTAssertEqual(Policy.verticalPadding, 7)
        XCTAssertEqual(Policy.singleRowAppNameMinWidth, 72)

        // Legend without Open source: threshold 550 pt.
        XCTAssertTrue(Policy.usesCompactLegendLayout(availableWidth: 549.5, hasOpenSource: false))
        XCTAssertFalse(Policy.usesCompactLegendLayout(availableWidth: 550, hasOpenSource: false))
        XCTAssertFalse(Policy.usesCompactLegendLayout(availableWidth: 560, hasOpenSource: false))
        XCTAssertFalse(Policy.usesCompactLegendLayout(availableWidth: 820, hasOpenSource: false))

        // Legend with Open source: threshold 600 pt.
        XCTAssertTrue(Policy.usesCompactLegendLayout(availableWidth: 560, hasOpenSource: true))
        XCTAssertTrue(Policy.usesCompactLegendLayout(availableWidth: 599.5, hasOpenSource: true))
        XCTAssertFalse(Policy.usesCompactLegendLayout(availableWidth: 600, hasOpenSource: true))
        XCTAssertFalse(Policy.usesCompactLegendLayout(availableWidth: 820, hasOpenSource: true))

        // Non-finite and non-positive widths safely fall back to compact layout.
        for invalid: CGFloat in [0, -1, -500, .nan, .infinity, -.infinity] {
            XCTAssertTrue(
                Policy.usesCompactLegendLayout(availableWidth: invalid, hasOpenSource: false),
                "Expected compact fallback for width=\(invalid)"
            )
            XCTAssertTrue(
                Policy.usesCompactLegendLayout(availableWidth: invalid, hasOpenSource: true),
                "Expected compact fallback with Open source for width=\(invalid)"
            )
        }
    }

    func testFooterLayoutPolicyDetailsThresholdsAndFallbacks() {
        typealias Policy = AppConstellationView.FooterLayoutPolicy

        // Details without Pin button: threshold 520 pt.
        XCTAssertTrue(Policy.usesCompactDetailsLayout(availableWidth: 519.5, showsPinButton: false))
        XCTAssertFalse(Policy.usesCompactDetailsLayout(availableWidth: 520, showsPinButton: false))
        XCTAssertFalse(Policy.usesCompactDetailsLayout(availableWidth: 560, showsPinButton: false))
        XCTAssertFalse(Policy.usesCompactDetailsLayout(availableWidth: 820, showsPinButton: false))

        // Details with Pin button: threshold 600 pt.
        XCTAssertTrue(Policy.usesCompactDetailsLayout(availableWidth: 560, showsPinButton: true))
        XCTAssertTrue(Policy.usesCompactDetailsLayout(availableWidth: 599.5, showsPinButton: true))
        XCTAssertFalse(Policy.usesCompactDetailsLayout(availableWidth: 600, showsPinButton: true))
        XCTAssertFalse(Policy.usesCompactDetailsLayout(availableWidth: 820, showsPinButton: true))

        // Non-finite and non-positive widths safely fall back to compact layout.
        for invalid: CGFloat in [0, -10, -400, .nan, .infinity, -.infinity] {
            XCTAssertTrue(
                Policy.usesCompactDetailsLayout(availableWidth: invalid, showsPinButton: false),
                "Expected compact fallback for width=\(invalid)"
            )
            XCTAssertTrue(
                Policy.usesCompactDetailsLayout(availableWidth: invalid, showsPinButton: true),
                "Expected compact fallback with Pin button for width=\(invalid)"
            )
        }
    }

    // MARK: - NSHostingView responsive layout verification

    @MainActor
    private func measureFittingSize<V: View>(of view: V, width: CGFloat) -> CGSize {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let host = NSHostingView(rootView: view.frame(width: width))
        host.frame = NSRect(x: 0, y: 0, width: width, height: 240)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    @MainActor
    func testConstellationFooterBarHoverDetailsExpandsAt560AndStaysSingleRowAt820() {
        let nodes = makeNodes(includeOpenSource: true)
        let selectedNode = nodes[0]

        let detailsBar = ConstellationFooterBar(
            activeNode: selectedNode,
            hasOpenSource: true,
            isSelected: true,
            isPinned: true,
            canTogglePin: true,
            isInteractive: true,
            onTogglePin: { _ in }
        )
        .environment(\.colorScheme, .dark)

        let narrowSize = measureFittingSize(of: detailsBar, width: 560)
        let wideSize = measureFittingSize(of: detailsBar, width: 820)

        XCTAssertTrue(narrowSize.height.isFinite && wideSize.height.isFinite)
        XCTAssertGreaterThan(
            narrowSize.height,
            42,
            "Selected-node details footer at 560 pt should wrap cleanly into 2-row layout (> 42 pt)"
        )
        XCTAssertLessThanOrEqual(
            wideSize.height,
            42,
            "Selected-node details footer at 820 pt should stay single-row (~38 pt)"
        )
        XCTAssertGreaterThanOrEqual(
            wideSize.height,
            AppConstellationView.FooterLayoutPolicy.singleRowMinHeight,
            "Single-row details footer must respect the 38 pt minimum height"
        )
        XCTAssertGreaterThan(narrowSize.height, wideSize.height + 4)
    }

    @MainActor
    func testConstellationFooterBarLegendExpandsWhenNarrowAndStaysSingleRowAt820() {
        let legendBar = ConstellationFooterBar(
            activeNode: nil,
            hasOpenSource: true,
            isSelected: false,
            isPinned: false,
            canTogglePin: true,
            isInteractive: true,
            onTogglePin: { _ in }
        )
        .environment(\.colorScheme, .dark)

        let narrowSize = measureFittingSize(of: legendBar, width: 460)
        let wideSize = measureFittingSize(of: legendBar, width: 820)

        XCTAssertTrue(narrowSize.height.isFinite && wideSize.height.isFinite)
        XCTAssertGreaterThan(
            narrowSize.height,
            42,
            "Legend footer constrained to 460 pt should genuinely expand into compact 2-row layout (> 42 pt)"
        )
        XCTAssertLessThanOrEqual(
            wideSize.height,
            42,
            "Legend footer at 820 pt should stay single-row (~38 pt)"
        )
        XCTAssertEqual(
            wideSize.height,
            AppConstellationView.FooterLayoutPolicy.singleRowMinHeight,
            accuracy: 2
        )
        XCTAssertGreaterThan(narrowSize.height, wideSize.height + 4)
    }

    @MainActor
    func testAppConstellationViewMountsCleanlyWithLegendAndSelectedNode() {
        let nodes = makeNodes(includeOpenSource: true)
        let selectedNode = nodes[0]

        let legendConstellation = AppConstellationView(
            nodes: nodes,
            canTogglePin: true,
            pinnedBundleIDs: [selectedNode.id],
            onTogglePin: { _ in },
            isPrefetchEnabled: false,
            isInteractive: true,
            initialSelectedID: nil
        )
        let selectedConstellation = AppConstellationView(
            nodes: nodes,
            canTogglePin: true,
            pinnedBundleIDs: [selectedNode.id],
            onTogglePin: { _ in },
            isPrefetchEnabled: false,
            isInteractive: true,
            initialSelectedID: selectedNode.id
        )

        let legendNarrow = measureFittingSize(of: legendConstellation, width: 460)
        let legendWide = measureFittingSize(of: legendConstellation, width: 820)
        XCTAssertTrue(legendNarrow.width.isFinite && legendNarrow.height.isFinite)
        XCTAssertTrue(legendWide.width.isFinite && legendWide.height.isFinite)
        XCTAssertGreaterThan(legendNarrow.height, legendWide.height + 4)

        let selectedNarrow = measureFittingSize(of: selectedConstellation, width: 560)
        let selectedWide = measureFittingSize(of: selectedConstellation, width: 820)
        XCTAssertTrue(selectedNarrow.width.isFinite && selectedNarrow.height.isFinite)
        XCTAssertTrue(selectedWide.width.isFinite && selectedWide.height.isFinite)
        XCTAssertGreaterThan(selectedNarrow.height, selectedWide.height + 4)
    }
}
