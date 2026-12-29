import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class HoneycombMicroLabelTests: XCTestCase {
    // MARK: - Helpers

    private func renderHostedBitmap<V: View>(
        _ view: V,
        size: NSSize,
        colorScheme: ColorScheme = .dark,
        settleDuration: TimeInterval = 0.08
    ) throws -> (fittingSize: NSSize, rep: NSBitmapImageRep) {
        let appearanceName: NSAppearance.Name = colorScheme == .dark ? .darkAqua : .aqua
        let appearance = NSAppearance(named: appearanceName)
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

        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, colorScheme))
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
        return (hosting.fittingSize, rep)
    }

    // MARK: - microLabelChromeStyle matrix

    func test_microLabelChromeStyle_reduceTransparencyMatrix() {
        let std = HoneycombLensView.microLabelChromeStyle(highContrast: false, reduceTransparency: false)
        let hc = HoneycombLensView.microLabelChromeStyle(highContrast: true, reduceTransparency: false)
        let rt = HoneycombLensView.microLabelChromeStyle(highContrast: false, reduceTransparency: true)
        let rtHC = HoneycombLensView.microLabelChromeStyle(highContrast: true, reduceTransparency: true)

        // Default parameter preserves backward-compatible standard / High Contrast values.
        XCTAssertEqual(HoneycombLensView.microLabelChromeStyle(highContrast: false), std)
        XCTAssertEqual(HoneycombLensView.microLabelChromeStyle(highContrast: true), hc)

        // (reduceTransparency: false, highContrast: false)
        XCTAssertEqual(std.backingOpacity, 0.52, accuracy: 0.0001)
        XCTAssertEqual(std.borderOpacity, 0.0, accuracy: 0.0001)
        XCTAssertEqual(std.borderWidth, 0.0, accuracy: 0.0001)
        XCTAssertEqual(std.textOpacity, 0.96, accuracy: 0.0001)

        // (reduceTransparency: false, highContrast: true)
        XCTAssertEqual(hc.backingOpacity, 0.86, accuracy: 0.0001)
        XCTAssertEqual(hc.borderOpacity, 0.58, accuracy: 0.0001)
        XCTAssertEqual(hc.borderWidth, 1.0, accuracy: 0.0001)
        XCTAssertEqual(hc.textOpacity, 1.0, accuracy: 0.0001)

        // (reduceTransparency: true, highContrast: false)
        XCTAssertEqual(rt.backingOpacity, 0.96, accuracy: 0.0001)
        XCTAssertEqual(rt.borderOpacity, 0.38, accuracy: 0.0001)
        XCTAssertEqual(rt.borderWidth, 1.0, accuracy: 0.0001)
        XCTAssertEqual(rt.textOpacity, 1.0, accuracy: 0.0001)

        // (reduceTransparency: true, highContrast: true)
        XCTAssertEqual(rtHC.backingOpacity, 0.96, accuracy: 0.0001)
        XCTAssertEqual(rtHC.borderOpacity, 0.72, accuracy: 0.0001)
        XCTAssertEqual(rtHC.borderWidth, 1.25, accuracy: 0.0001)
        XCTAssertEqual(rtHC.textOpacity, 1.0, accuracy: 0.0001)

        // Monotonic contrast upgrades under Reduce Transparency & High Contrast.
        XCTAssertGreaterThan(rt.backingOpacity, std.backingOpacity)
        XCTAssertGreaterThan(rt.backingOpacity, hc.backingOpacity)
        XCTAssertGreaterThan(rt.borderOpacity, std.borderOpacity)
        XCTAssertGreaterThan(rt.borderWidth, std.borderWidth)
        XCTAssertGreaterThan(rtHC.borderOpacity, rt.borderOpacity)
        XCTAssertGreaterThan(rtHC.borderOpacity, hc.borderOpacity)
        XCTAssertGreaterThan(rtHC.borderWidth, rt.borderWidth)
        XCTAssertGreaterThan(rtHC.borderWidth, hc.borderWidth)
    }

    // MARK: - microLabelRects viewport clamping

    func test_microLabelRects_clampsToAllFourViewportEdgesAndTopSafeInset() {
        let viewport = CGSize(width: 400, height: 300)
        let topSafeInset: CGFloat = 52
        let edgeMargin: CGFloat = 8
        let textSize = CGSize(width: 100, height: 14) // pillW = 114, pillH = 19

        // 1. Interior placement remains centered without shifting.
        let interior = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 200, y: 140),
            labelY: 180,
            viewportSize: viewport,
            topSafeInset: topSafeInset,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(interior.pillRect.midX, 200, accuracy: 0.001)
        XCTAssertEqual(interior.pillRect.midY, 180, accuracy: 0.001)
        XCTAssertEqual(interior.textRect.midX, interior.pillRect.midX, accuracy: 0.001)
        XCTAssertEqual(interior.textRect.midY, interior.pillRect.midY, accuracy: 0.001)
        XCTAssertTrue(interior.pillRect.contains(interior.textRect))

        // 2. Left edge clamp.
        let left = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 12, y: 150),
            labelY: 180,
            viewportSize: viewport,
            topSafeInset: topSafeInset,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(left.pillRect.minX, edgeMargin, accuracy: 0.001)
        XCTAssertLessThanOrEqual(left.pillRect.maxX, viewport.width - edgeMargin + 0.001)
        XCTAssertEqual(left.textRect.midX, left.pillRect.midX, accuracy: 0.001)
        XCTAssertEqual(left.textRect.midY, left.pillRect.midY, accuracy: 0.001)
        XCTAssertTrue(left.pillRect.contains(left.textRect))

        // 3. Right edge clamp.
        let right = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 392, y: 150),
            labelY: 180,
            viewportSize: viewport,
            topSafeInset: topSafeInset,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(right.pillRect.maxX, viewport.width - edgeMargin, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(right.pillRect.minX, edgeMargin - 0.001)
        XCTAssertEqual(right.textRect.midX, right.pillRect.midX, accuracy: 0.001)
        XCTAssertEqual(right.textRect.midY, right.pillRect.midY, accuracy: 0.001)
        XCTAssertTrue(right.pillRect.contains(right.textRect))

        // 4. Bottom edge clamp.
        let bottom = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 200, y: 270),
            labelY: 310,
            viewportSize: viewport,
            topSafeInset: topSafeInset,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(bottom.pillRect.maxY, viewport.height - edgeMargin, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(bottom.pillRect.minY, topSafeInset + edgeMargin - 0.001)
        XCTAssertEqual(bottom.textRect.midX, bottom.pillRect.midX, accuracy: 0.001)
        XCTAssertEqual(bottom.textRect.midY, bottom.pillRect.midY, accuracy: 0.001)
        XCTAssertTrue(bottom.pillRect.contains(bottom.textRect))

        // 5. Top safe inset clamp (keeps pill below top search/filter bar).
        let top = HoneycombLensView.microLabelRects(
            textSize: textSize,
            center: CGPoint(x: 200, y: 10),
            labelY: 22,
            viewportSize: viewport,
            topSafeInset: topSafeInset,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(top.pillRect.minY, topSafeInset + edgeMargin, accuracy: 0.001)
        XCTAssertLessThanOrEqual(top.pillRect.maxY, viewport.height - edgeMargin + 0.001)
        XCTAssertEqual(top.textRect.midX, top.pillRect.midX, accuracy: 0.001)
        XCTAssertEqual(top.textRect.midY, top.pillRect.midY, accuracy: 0.001)
        XCTAssertTrue(top.pillRect.contains(top.textRect))

        // 6. Narrow viewport where pillW + 2 * edgeMargin > viewport.width centers horizontally.
        let narrowViewport = CGSize(width: 90, height: 200)
        let narrow = HoneycombLensView.microLabelRects(
            textSize: CGSize(width: 120, height: 14), // pillW = 134 > 90
            center: CGPoint(x: 5, y: 80),
            labelY: 110,
            viewportSize: narrowViewport,
            topSafeInset: topSafeInset,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(narrow.pillRect.midX, narrowViewport.width / 2, accuracy: 0.001)
        XCTAssertEqual(narrow.textRect.midX, narrow.pillRect.midX, accuracy: 0.001)
        XCTAssertEqual(narrow.textRect.midY, narrow.pillRect.midY, accuracy: 0.001)
        XCTAssertTrue(narrow.pillRect.contains(narrow.textRect))

        // 7. Tight vertical viewport where topSafeInset + edgeMargin > height - pillH.
        let shortViewport = CGSize(width: 400, height: 64)
        let short = HoneycombLensView.microLabelRects(
            textSize: textSize, // pillH = 19 -> height - pillH = 45 < 60
            center: CGPoint(x: 200, y: 20),
            labelY: 10,
            viewportSize: shortViewport,
            topSafeInset: topSafeInset,
            edgeMargin: edgeMargin
        )
        XCTAssertEqual(short.pillRect.minY, shortViewport.height - short.pillRect.height, accuracy: 0.001)
        XCTAssertEqual(short.pillRect.maxY, shortViewport.height, accuracy: 0.001)
        XCTAssertEqual(short.textRect.midY, short.pillRect.midY, accuracy: 0.001)
        XCTAssertTrue(short.pillRect.contains(short.textRect))

        // 8. Non-finite inputs never produce NaN/infinite rects and keep text strictly inside pill.
        let edgeCases: [(CGSize, CGPoint, CGFloat, CGSize?, CGFloat, CGFloat)] = [
            (CGSize(width: CGFloat.nan, height: CGFloat.nan), CGPoint(x: CGFloat.nan, y: CGFloat.nan), .nan, viewport, .nan, .nan),
            (CGSize(width: CGFloat.infinity, height: 14), CGPoint(x: CGFloat.infinity, y: -CGFloat.infinity), .infinity, viewport, .infinity, .infinity),
            (CGSize(width: 80, height: 14), CGPoint(x: -CGFloat.infinity, y: 0), -.infinity, viewport, -20, -10),
            (CGSize(width: 80, height: 14), CGPoint(x: 200, y: 100), 140, CGSize(width: CGFloat.nan, height: 300), 52, 8),
            (CGSize(width: 80, height: 14), CGPoint(x: 200, y: 100), 140, CGSize(width: 0, height: -100), 52, 8),
            (CGSize(width: 80, height: 14), CGPoint(x: CGFloat.greatestFiniteMagnitude, y: 0), .greatestFiniteMagnitude, viewport, 52, 8),
        ]
        for (tSize, center, labelY, vp, inset, margin) in edgeCases {
            let (pillRect, textRect) = HoneycombLensView.microLabelRects(
                textSize: tSize,
                center: center,
                labelY: labelY,
                viewportSize: vp,
                topSafeInset: inset,
                edgeMargin: margin
            )
            XCTAssertTrue(pillRect.origin.x.isFinite && pillRect.origin.y.isFinite)
            XCTAssertTrue(pillRect.width.isFinite && pillRect.height.isFinite)
            XCTAssertTrue(pillRect.maxX.isFinite && pillRect.maxY.isFinite)
            XCTAssertTrue(textRect.origin.x.isFinite && textRect.origin.y.isFinite)
            XCTAssertTrue(textRect.width.isFinite && textRect.height.isFinite)
            XCTAssertTrue(textRect.maxX.isFinite && textRect.maxY.isFinite)
            XCTAssertTrue(pillRect.contains(textRect))
            if let vp, vp.width.isFinite, vp.width > 0, vp.height.isFinite, vp.height > 0 {
                XCTAssertGreaterThanOrEqual(pillRect.minX, 0)
                XCTAssertLessThanOrEqual(pillRect.maxX, vp.width + 0.001)
                XCTAssertGreaterThanOrEqual(pillRect.minY, 0)
                XCTAssertLessThanOrEqual(pillRect.maxY, vp.height + 0.001)
            }
        }
    }

    // MARK: - Off-screen NSHostingView Reduce Transparency rendering smoke test

    func test_honeycombLensView_reduceTransparency_rendersMicroLabelCleanly() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let gridState = GridState()
        gridState.lens.reduceMotionOverride = true
        gridState.apps = [
            GridState.GridApp(
                bundleID: "com.apple.Safari",
                name: "Safari",
                url: URL(fileURLWithPath: "/Applications/Safari.app")
            ),
            GridState.GridApp(
                bundleID: "com.apple.Terminal",
                name: "Terminal",
                url: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
            ),
        ]
        // Narrow search query so `showSearchLabels` draws the inline micro-label beneath Safari.
        gridState.searchQuery = "Saf"
        gridState.selectedBundleID = "com.apple.Safari"

        let size = NSSize(width: 420, height: 320)
        let topSafeInset: CGFloat = 52
        let view = ZStack {
            Color(red: 0.92, green: 0.94, blue: 0.98)
            HoneycombLensView(
                gridState: gridState,
                active: true,
                topSafeInset: topSafeInset,
                reduceTransparencyOverride: true,
                onCommit: {}
            )
        }
        .frame(width: size.width, height: size.height)

        let (fittingSize, rep) = try renderHostedBitmap(view, size: size, colorScheme: .dark)
        XCTAssertGreaterThan(fittingSize.width, 0)
        XCTAssertGreaterThan(fittingSize.height, 0)

        // Compute where the centered Safari icon and its inline micro-label land.
        let metrics = HoneycombLensGeometry.Metrics.scaled(
            HaloUI.Geometry.panelScale,
            viewSize: size,
            topInset: topSafeInset
        )
        let centre = CGPoint(x: size.width / 2, y: topSafeInset + (size.height - topSafeInset) / 2)
        let placement = HoneycombLensGeometry.place(
            cell: .zero,
            at: .zero,
            viewSize: size,
            metrics: metrics,
            zoom: 1,
            centre: centre
        )
        let expectedLabelY = placement.center.y + placement.size * 0.5 + 13
        let sampleRect = CGRect(
            x: placement.center.x - 36,
            y: expectedLabelY - 12,
            width: 72,
            height: 24
        )

        var darkPillPixels = 0
        var minLum = Double.greatestFiniteMagnitude
        var maxLum = -Double.greatestFiniteMagnitude
        for y in max(0, Int(sampleRect.minY.rounded(.down)))..<min(rep.pixelsHigh, Int(sampleRect.maxY.rounded(.up))) {
            for x in max(0, Int(sampleRect.minX.rounded(.down)))..<min(rep.pixelsWide, Int(sampleRect.maxX.rounded(.up))) {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let lum = IdentityColor.relativeLuminance(
                    srgbR: Double(color.redComponent),
                    srgbG: Double(color.greenComponent),
                    srgbB: Double(color.blueComponent)
                )
                minLum = min(minLum, lum)
                maxLum = max(maxLum, lum)
                if lum < 0.08 {
                    darkPillPixels += 1
                }
            }
        }

        XCTAssertGreaterThan(
            darkPillPixels,
            120,
            "Opaque Reduce Transparency micro-label pill must block the bright backdrop below the icon"
        )
        XCTAssertGreaterThanOrEqual(
            IdentityColor.wcagContrastRatio(maxLum, minLum),
            4.5,
            "Reduce Transparency micro-label text must maintain strong contrast over its dark opaque pill"
        )
    }
}
