import AppKit
import HaloCore
import SwiftUI
import XCTest
@testable import HaloUI

@MainActor
final class StudioClockPausedRenderTests: XCTestCase {
    // MARK: - StudioWidgets.clockRenderMode

    func test_clockRenderMode_exhaustive4CombinationTruthTable() {
        let cases: [(isVisible: Bool, clockActive: Bool, expected: StudioWidgets.ClockRenderMode?)] = [
            (false, false, nil),
            (false, true,  nil),
            (true,  false, .frozenStatic),
            (true,  true,  .liveTimeline),
        ]

        XCTAssertEqual(cases.count, 4)
        var seen = Set<Int>()
        for c in cases {
            let mask = (c.isVisible ? 2 : 0) | (c.clockActive ? 1 : 0)
            seen.insert(mask)
            XCTAssertEqual(
                StudioWidgets.clockRenderMode(isVisible: c.isVisible, clockActive: c.clockActive),
                c.expected,
                "Mismatch for isVisible=\(c.isVisible) clockActive=\(c.clockActive)"
            )
        }
        XCTAssertEqual(seen.count, 4, "Truth table must cover all 4 combinations")
    }

    // MARK: - Off-screen NSHostingView rendering

    private func renderHostedBitmap<V: View>(
        _ view: V,
        size: NSSize,
        settleDuration: TimeInterval = 0.05
    ) throws -> NSBitmapImageRep {
        let appearance = NSAppearance(named: .darkAqua)
        let panel = NSPanel(
            contentRect: NSRect(origin: NSPoint(x: -2000, y: -2000), size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.appearance = appearance

        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        defer {
            panel.orderOut(nil)
            panel.contentView = nil
        }

        panel.orderBack(nil)
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(settleDuration))
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        let pixelW = max(1, Int(size.width.rounded()))
        let pixelH = max(1, Int(size.height.rounded()))
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelW,
                pixelsHigh: pixelH,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .calibratedRGB,
                bytesPerRow: pixelW * 4,
                bitsPerPixel: 32
            )
        )
        rep.size = size
        if let appearance {
            appearance.performAsCurrentDrawingAppearance {
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
            }
        } else {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
        }
        return rep
    }

    private func countBrightPixels(in rep: NSBitmapImageRep, luminanceThreshold: Double = 0.25) -> (count: Int, maxLum: Double) {
        var count = 0
        var maxLum = 0.0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let lum = IdentityColor.relativeLuminance(
                    srgbR: Double(color.redComponent),
                    srgbG: Double(color.greenComponent),
                    srgbB: Double(color.blueComponent)
                )
                if lum > maxLum {
                    maxLum = lum
                }
                if lum >= luminanceThreshold {
                    count += 1
                }
            }
        }
        return (count, maxLum)
    }

    func test_pausedClockRendersVisibleStaticDigitsOnDarkCanvasUnlikeHiddenClock() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let canvasSize = NSSize(width: 480, height: 260)
        let activity = StudioActivity()

        var pausedTheme = StudioTheme()
        pausedTheme.agents.visible = false
        pausedTheme.clock.visible = true
        pausedTheme.clock.x = 0.5
        pausedTheme.clock.y = 0.5
        pausedTheme.clock.scale = 1.0

        var hiddenTheme = pausedTheme
        hiddenTheme.clock.visible = false

        let pausedCanvas = ZStack {
            Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 1)
            StudioWidgets(
                theme: pausedTheme,
                activity: activity,
                avoiding: .zero,
                unit: 1,
                clockActive: false
            )
        }
        .frame(width: canvasSize.width, height: canvasSize.height)

        let hiddenCanvas = ZStack {
            Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 1)
            StudioWidgets(
                theme: hiddenTheme,
                activity: activity,
                avoiding: .zero,
                unit: 1,
                clockActive: false
            )
        }
        .frame(width: canvasSize.width, height: canvasSize.height)

        let pausedRep = try renderHostedBitmap(pausedCanvas, size: canvasSize)
        let hiddenRep = try renderHostedBitmap(hiddenCanvas, size: canvasSize)

        let pausedMetrics = countBrightPixels(in: pausedRep)
        let hiddenMetrics = countBrightPixels(in: hiddenRep)

        XCTAssertEqual(
            hiddenMetrics.count,
            0,
            "Hidden clock (theme.clock.visible == false) must render no bright clock pixels on a dark canvas"
        )
        XCTAssertGreaterThan(
            pausedMetrics.count,
            40,
            "Paused clock (clockActive == false, theme.clock.visible == true) must render visible static clock pixels instead of vanishing into EmptyView()"
        )
        XCTAssertGreaterThan(
            pausedMetrics.maxLum,
            0.5,
            "Paused clock digits must render with bright readable luminance on dark canvas"
        )
    }
}
