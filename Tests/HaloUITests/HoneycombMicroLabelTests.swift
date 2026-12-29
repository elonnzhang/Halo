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

    // MARK: - Two-pass rendering (all icons before all micro-labels)

    func test_renderPassSequence_drawsAllIconsBeforeAllMicroLabelsWithElevatedLast() {
        XCTAssertEqual(HoneycombLensView.renderPassSequence(items: []), [])

        let inputs: [HoneycombLensView.RenderPassInput] = [
            .init(id: "base-0-labeled", hasMicroLabel: true, isElevated: false),
            .init(id: "elev-selected", hasMicroLabel: true, isElevated: true),
            .init(id: "base-1-unlabeled", hasMicroLabel: false, isElevated: false),
            .init(id: "elev-hovered", hasMicroLabel: true, isElevated: true),
            .init(id: "base-2-labeled", hasMicroLabel: true, isElevated: false),
            .init(id: "elev-no-label", hasMicroLabel: false, isElevated: true),
        ]

        let events = HoneycombLensView.renderPassSequence(items: inputs)

        XCTAssertEqual(
            events,
            [
                // Pass 1: all non-elevated icons, then all elevated icons.
                .icon("base-0-labeled"),
                .icon("base-1-unlabeled"),
                .icon("base-2-labeled"),
                .icon("elev-selected"),
                .icon("elev-hovered"),
                .icon("elev-no-label"),
                // Pass 2: all non-elevated micro-labels, then all elevated micro-labels strictly last.
                .microLabel("base-0-labeled"),
                .microLabel("base-2-labeled"),
                .microLabel("elev-selected"),
                .microLabel("elev-hovered"),
            ]
        )

        let lastIconIndex = events.lastIndex {
            if case .icon = $0 { return true }
            return false
        }
        let firstLabelIndex = events.firstIndex {
            if case .microLabel = $0 { return true }
            return false
        }
        XCTAssertNotNil(lastIconIndex)
        XCTAssertNotNil(firstLabelIndex)
        if let lastIconIndex, let firstLabelIndex {
            XCTAssertLessThan(
                lastIconIndex,
                firstLabelIndex,
                "Every icon must be drawn before the first micro-label"
            )
        }
    }

    func test_narrowedSearch_upperRowMicroLabelIsNotOccludedByLowerRowIcon() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        AppIconResolver._resetCacheForTests()
        defer { AppIconResolver._resetCacheForTests() }

        let prefs = AppPreferences.shared
        let savedHighContrastWheel = prefs.highContrastWheel
        let savedPanelScale = prefs.panelScale
        let savedLensEllipseAuto = prefs.lensEllipseAuto
        let savedLensEllipseRatio = prefs.lensEllipseRatio
        let savedLensTilt = prefs.lensTilt
        let savedLensRimFade = prefs.lensRimFade
        defer {
            prefs.highContrastWheel = savedHighContrastWheel
            prefs.panelScale = savedPanelScale
            prefs.lensEllipseAuto = savedLensEllipseAuto
            prefs.lensEllipseRatio = savedLensEllipseRatio
            prefs.lensTilt = savedLensTilt
            prefs.lensRimFade = savedLensRimFade
        }
        prefs.highContrastWheel = false
        prefs.panelScale = 1.0
        prefs.lensEllipseAuto = true
        prefs.lensEllipseRatio = 1.6
        prefs.lensTilt = HoneycombLensGeometry.maxTilt
        prefs.lensRimFade = HoneycombGeometry.rimDepthDefault

        // Create a temporary file with a solid bright magenta custom icon so
        // lower-row hex icons paint unmistakable RGB(1, 0, 1) pixels.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-b318-icon-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let magentaFileURL = tempDir.appendingPathComponent("LowerIcon.dat")
        try Data([0x01]).write(to: magentaFileURL)
        let magentaImage = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
            NSColor(srgbRed: 1.0, green: 0.0, blue: 1.0, alpha: 1.0).setFill()
            rect.fill()
            return true
        }
        XCTAssertTrue(
            NSWorkspace.shared.setIcon(magentaImage, forFile: magentaFileURL.path, options: []),
            "Expected NSWorkspace.setIcon to attach synthetic magenta icon"
        )

        let upperBundleID = "com.halo.test.upper0"
        let neighborBundleIDs = (1...6).map { "com.halo.test.neighbor\($0)" }
        for bundleID in neighborBundleIDs {
            let cached = AppIconResolver.cgIcon(for: bundleID, url: magentaFileURL)
            XCTAssertNotNil(cached, "Expected cached CGImage for \(bundleID)")
        }

        let gridState = GridState()
        gridState.lens.reduceMotionOverride = true
        // 7 matching results (<= 14) triggers `showSearchLabels` for every visible hex cell.
        // Name the upper app so it sorts into `filteredApps[0]` (center cell `(0, 0)`), with
        // a wide name + running dot so its micro-label pill directly overlaps the top edge of
        // the lower-row neighbors at `(±50, +86.6)`. Keep `selectedBundleID = nil` so the lens
        // stays centered at `.zero` and app 0 remains a non-elevated `baseVisible` item drawn
        // BEFORE the lower-row neighbors in Pass 1 — proving two-pass ordering rather than elevation.
        var testApps: [GridState.GridApp] = [
            GridState.GridApp(
                bundleID: upperBundleID,
                name: "MatchA UpperWideLabelName",
                url: tempDir
            ),
        ]
        for (idx, bundleID) in neighborBundleIDs.enumerated() {
            testApps.append(
                GridState.GridApp(
                    bundleID: bundleID,
                    name: "MatchB Lower\(idx + 1)",
                    url: magentaFileURL
                )
            )
        }
        gridState.apps = testApps
        gridState.runningBundleIDs = [upperBundleID]
        gridState.searchQuery = "Match"
        gridState.selectedBundleID = nil

        let size = NSSize(width: 460, height: 460)
        let topSafeInset: CGFloat = 52
        let view = ZStack {
            Color(red: 0.12, green: 0.14, blue: 0.18)
            HoneycombLensView(
                gridState: gridState,
                active: true,
                topSafeInset: topSafeInset,
                reduceTransparencyOverride: true,
                onCommit: {}
            )
        }
        .frame(width: size.width, height: size.height)

        let (_, rep) = try renderHostedBitmap(view, size: size, colorScheme: .dark, settleDuration: 0.12)

        let metrics = HoneycombLensGeometry.Metrics.scaled(
            HaloUI.Geometry.panelScale,
            viewSize: size,
            ratio: prefs.lensEllipseAuto ? nil : prefs.lensEllipseRatio,
            maxTilt: prefs.lensTilt,
            rimFade: prefs.lensRimFade,
            topInset: topSafeInset
        )
        let centre = CGPoint(x: size.width / 2, y: topSafeInset + (size.height - topSafeInset) / 2)
        let cells = gridState.lens.displayCells
        XCTAssertEqual(cells.count, testApps.count)
        let upperIndex = try XCTUnwrap(
            gridState.filteredApps.firstIndex(where: { $0.bundleID == upperBundleID })
        )

        let upperPlacement = HoneycombLensGeometry.place(
            cell: cells[upperIndex],
            at: gridState.lens.at,
            viewSize: size,
            metrics: metrics,
            zoom: gridState.lens.zoom,
            centre: centre
        )
        let hostHighContrast = prefs.highContrastWheel || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let dotStyle = HoneycombLensView.runningDotChromeStyle(highContrast: hostHighContrast)
        let upperDotSize = max(4, min(6, upperPlacement.size * 0.08)) * dotStyle.sizeScale
        let upperLabelY = upperPlacement.center.y + upperPlacement.size * 0.5 + upperDotSize * 2.2 + 11
        let upperPillApprox = CGRect(
            x: upperPlacement.center.x - 68,
            y: upperLabelY - 9,
            width: 136,
            height: 18
        )

        // Find a lower-row neighbor whose icon top edge directly overlaps app 0's micro-label.
        var overlappingLower: (placement: HoneycombLensGeometry.Placement, overlap: CGRect)?
        for idx in cells.indices where idx != upperIndex {
            let placement = HoneycombLensGeometry.place(
                cell: cells[idx],
                at: gridState.lens.at,
                viewSize: size,
                metrics: metrics,
                zoom: gridState.lens.zoom,
                centre: centre
            )
            guard placement.center.y > upperPlacement.center.y + 40 else { continue }
            let iconRect = CGRect(
                x: placement.center.x - placement.size / 2,
                y: placement.center.y - placement.size / 2,
                width: placement.size,
                height: placement.size
            )
            let overlap = upperPillApprox.intersection(iconRect)
            if !overlap.isNull && overlap.width >= 20 && overlap.height >= 8 {
                overlappingLower = (placement, overlap)
                break
            }
        }

        let target = try XCTUnwrap(
            overlappingLower,
            "Expected at least one lower-row hex icon to overlap the upper-row micro-label band"
        )

        func isBrightMagenta(_ c: NSColor) -> Bool {
            c.redComponent > 0.65
                && c.blueComponent > 0.65
                && (min(c.redComponent, c.blueComponent) - c.greenComponent) > 0.40
        }

        // 1. Verify the lower-row icon body (below the overlap band) really painted bright magenta.
        let lowerBodyRect = CGRect(
            x: target.placement.center.x - 10,
            y: target.placement.center.y + 4,
            width: 20,
            height: 20
        )
        var lowerBodyMagentaPixels = 0
        for y in max(0, Int(lowerBodyRect.minY.rounded(.down)))..<min(rep.pixelsHigh, Int(lowerBodyRect.maxY.rounded(.up))) {
            for x in max(0, Int(lowerBodyRect.minX.rounded(.down)))..<min(rep.pixelsWide, Int(lowerBodyRect.maxX.rounded(.up))) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if isBrightMagenta(c) {
                    lowerBodyMagentaPixels += 1
                }
            }
        }
        XCTAssertGreaterThan(
            lowerBodyMagentaPixels,
            150,
            "Lower-row test icon must render bright magenta so occlusion would be unmistakable"
        )

        // 2. Sample the interior of the overlap band between upper row's micro-label and
        // lower row's top edge. In two-pass rendering the dark pill + white text sits ON TOP
        // of the magenta icon (zero bright magenta bleeding through; dark pill & crisp text visible).
        let overlapInterior = target.overlap.insetBy(dx: 3, dy: 2)
        var overlapMagentaPixels = 0
        var overlapDarkPillPixels = 0
        var overlapTextPixels = 0
        for y in max(0, Int(overlapInterior.minY.rounded(.down)))..<min(rep.pixelsHigh, Int(overlapInterior.maxY.rounded(.up))) {
            for x in max(0, Int(overlapInterior.minX.rounded(.down)))..<min(rep.pixelsWide, Int(overlapInterior.maxX.rounded(.up))) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if isBrightMagenta(c) {
                    overlapMagentaPixels += 1
                }
                let lum = IdentityColor.relativeLuminance(
                    srgbR: Double(c.redComponent),
                    srgbG: Double(c.greenComponent),
                    srgbB: Double(c.blueComponent)
                )
                if lum < 0.08 {
                    overlapDarkPillPixels += 1
                }
                // Crisp white/gray micro-label glyph strokes are near-neutral with strong green.
                if c.greenComponent > 0.35 && abs(c.redComponent - c.greenComponent) < 0.15 {
                    overlapTextPixels += 1
                }
            }
        }

        XCTAssertEqual(
            overlapMagentaPixels,
            0,
            "Lower-row magenta icon must not occlude the upper-row micro-label pill"
        )
        XCTAssertGreaterThan(
            overlapDarkPillPixels,
            40,
            "Upper-row dark micro-label pill must cover the lower-row icon in the overlap band"
        )
        XCTAssertGreaterThan(
            overlapTextPixels,
            5,
            "Upper-row crisp white micro-label text must remain visible above the lower-row icon"
        )
    }
}
