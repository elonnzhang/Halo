import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class HoneycombSelectionBadgeLayoutTests: XCTestCase {
    // MARK: - Pure width clamping policy

    func test_selectionBadgeNameMaxWidth_clampsAcrossDisplayWidthsAndInvalidInputs() {
        // Non-finite, zero, and negative viewport widths safely return the 80pt floor.
        for badWidth: CGFloat in [.nan, -.infinity, .infinity, 0, -100] {
            let maxW = HoneycombGridView.selectionBadgeNameMaxWidth(viewportWidth: badWidth)
            XCTAssertTrue(maxW.isFinite, "Expected finite result for viewportWidth=\(badWidth)")
            XCTAssertEqual(maxW, 80, accuracy: 0.001, "Expected 80pt floor for viewportWidth=\(badWidth)")
        }

        // Narrow and portrait viewports stay clamped below the 420pt ceiling.
        XCTAssertEqual(HoneycombGridView.selectionBadgeNameMaxWidth(viewportWidth: 320), 152, accuracy: 0.001)
        XCTAssertEqual(HoneycombGridView.selectionBadgeNameMaxWidth(viewportWidth: 480), 312, accuracy: 0.001)

        // Standard and ultrawide displays cap cleanly at 420pt.
        XCTAssertEqual(HoneycombGridView.selectionBadgeNameMaxWidth(viewportWidth: 1440), 420, accuracy: 0.001)
        XCTAssertEqual(HoneycombGridView.selectionBadgeNameMaxWidth(viewportWidth: 3840), 420, accuracy: 0.001)

        // Monotonicity, [80, 420] bounds, and reserved chrome budget across widths.
        var previous: CGFloat = 0
        for width in stride(from: CGFloat(100), through: 4000, by: 20) {
            let maxW = HoneycombGridView.selectionBadgeNameMaxWidth(viewportWidth: width)
            XCTAssertTrue(maxW.isFinite)
            XCTAssertGreaterThanOrEqual(maxW, 80)
            XCTAssertLessThanOrEqual(maxW, 420)
            XCTAssertGreaterThanOrEqual(maxW, previous)
            previous = maxW

            if width >= 248 {
                // Badge chrome (~136pt) plus capped name width remains strictly inside viewportWidth
                // with at least 32pt outer horizontal margin preserved.
                XCTAssertLessThanOrEqual(
                    maxW + 168,
                    width + 0.001,
                    "Expected maxW + reservedChrome <= viewportWidth for width=\(width)"
                )
                XCTAssertLessThan(
                    maxW + 136,
                    width,
                    "Expected total badge width < viewportWidth for width=\(width)"
                )
            }
        }
    }

    // MARK: - Off-screen NSHostingView layout regression

    func test_honeycombGridView_longAppNameSelectionBadge_fitsWithinCompactViewport() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let viewportSize = NSSize(width: 420, height: 360)
        let longName = String(repeating: "UltraLongApplicationDisplayName", count: 4) // 124 chars
        XCTAssertGreaterThanOrEqual(longName.count, 120)
        let shortName = "Safari"

        func measureBadgeWidth(appName: String, viewportWidth: CGFloat) -> CGFloat {
            let gridState = GridState()
            let bundleID = "com.example.badge.test"
            gridState.apps = [
                GridState.GridApp(
                    bundleID: bundleID,
                    name: appName,
                    url: URL(fileURLWithPath: "/Applications/Safari.app")
                )
            ]
            gridState.runningBundleIDs = [bundleID]
            gridState.selectedBundleID = bundleID

            let badge = SelectionBadgeOverlay(
                gridState: gridState,
                selection: gridState.selection,
                runningBundleIDs: gridState.runningBundleIDs,
                appsRevision: gridState.filteredAppsRevision,
                viewportWidth: viewportWidth,
                highContrast: false,
                reduceTransparency: true,
                isDark: true
            )
            let hosting = NSHostingView(rootView: badge.environment(\.colorScheme, .dark))
            hosting.frame = NSRect(x: 0, y: 0, width: viewportWidth, height: 60)
            hosting.layoutSubtreeIfNeeded()
            return hosting.fittingSize.width
        }

        let longBadgeWidth = measureBadgeWidth(appName: longName, viewportWidth: viewportSize.width)
        let shortBadgeWidth = measureBadgeWidth(appName: shortName, viewportWidth: viewportSize.width)

        XCTAssertGreaterThan(longBadgeWidth, 0)
        XCTAssertLessThanOrEqual(
            longBadgeWidth,
            viewportSize.width,
            "120+ char app name SelectionBadgeOverlay must fit inside a 420pt compact viewport (got \(longBadgeWidth))"
        )
        XCTAssertGreaterThan(shortBadgeWidth, 0)
        XCTAssertLessThan(
            shortBadgeWidth,
            longBadgeWidth - 80,
            "Short app name badge (\(shortBadgeWidth)) must hug its text width and stay much narrower than the clamped long badge (\(longBadgeWidth))"
        )

        // End-to-end off-screen HoneycombGridView host check inside a 420x360 viewport.
        let state = HaloState()
        state.isGridMode = true
        state.gridState.apps = [
            GridState.GridApp(
                bundleID: "com.example.long",
                name: longName,
                url: URL(fileURLWithPath: "/Applications/Safari.app")
            )
        ]
        state.gridState.runningBundleIDs = ["com.example.long"]
        state.gridState.selectedBundleID = "com.example.long"

        let panel = NSPanel(
            contentRect: NSRect(origin: NSPoint(x: -2000, y: -2000), size: viewportSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true

        let hosting = NSHostingView(
            rootView: HoneycombGridView(state: state, reduceTransparencyOverride: true)
                .environment(\.colorScheme, .dark)
        )
        hosting.frame = NSRect(origin: .zero, size: viewportSize)
        panel.contentView = hosting
        defer {
            panel.orderOut(nil)
            panel.contentView = nil
        }

        panel.orderBack(nil)
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        hosting.layoutSubtreeIfNeeded()

        XCTAssertLessThanOrEqual(
            hosting.fittingSize.width,
            viewportSize.width + 0.5,
            "HoneycombGridView with 120+ char selected app name must not overflow 420pt compact viewport (got \(hosting.fittingSize.width))"
        )
    }
}
