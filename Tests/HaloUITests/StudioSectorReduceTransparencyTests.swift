import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class StudioSectorReduceTransparencyTests: XCTestCase {
    // MARK: - Helpers

    private func renderHostedBitmap<V: View>(
        _ view: V,
        size: NSSize,
        colorScheme: ColorScheme = .dark,
        settleDuration: TimeInterval = 0.05
    ) throws -> NSBitmapImageRep {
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
        return rep
    }

    private func makeSolidTexture(width: Int = 32, height: Int = 32) throws -> CGImage {
        let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(srgbRed: 0.85, green: 0.45, blue: 0.20, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(ctx.makeImage())
    }

    // MARK: - Exhaustive shape × reduceTransparency policy matrix

    func test_studioSectorFill_usesSoftEdgeMask_exhaustiveShapeAndReduceTransparencyMatrix() {
        let allShapes = StudioTheme.Shape.allCases
        XCTAssertEqual(allShapes.count, 5, "Update matrix expectations if StudioTheme.Shape gains new cases")

        let expectedWhenStandard: [StudioTheme.Shape: Bool] = [
            .classic: true,
            .glass: true,
            .leaf: false,
            .petal: false,
            .bubble: false,
        ]

        for shape in allShapes {
            let expectedStandard = expectedWhenStandard[shape]
            XCTAssertNotNil(expectedStandard, "Missing expected soft-edge value for \(shape)")
            XCTAssertEqual(
                StudioSectorFill.usesSoftEdgeMask(for: shape, reduceTransparency: false),
                expectedStandard,
                "Standard soft-edge mask mismatch for \(shape)"
            )
            XCTAssertEqual(
                StudioSectorFill.usesSoftEdgeMask(for: shape, reduceTransparency: false),
                RadialView.usesSoftEdgeSectorMask(for: shape),
                "StudioSectorFill must stay in lockstep with RadialView.usesSoftEdgeSectorMask for \(shape)"
            )
            XCTAssertFalse(
                StudioSectorFill.usesSoftEdgeMask(for: shape, reduceTransparency: true),
                "Reduce Transparency must disable soft-edge feathering for \(shape)"
            )
        }
    }

    // MARK: - Off-screen bitmap alpha verification at outer rim

    func test_studioSectorFill_reduceTransparency_keepsOuterRimOpaqueInRenderedBitmap() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let diameter: CGFloat = 240
        let radius = diameter / 2
        let size = NSSize(width: diameter, height: diameter)
        // Slot 0 sits centered at 12 o'clock (angle = 0): (x = radius, y = radius - 0.92 * radius).
        let sampleX = Int(radius.rounded())
        let sampleY = Int((radius - 0.92 * radius).rounded())

        let texture = try makeSolidTexture()

        let cases: [(label: String, shape: StudioTheme.Shape, texture: CGImage?)] = [
            ("glass", .glass, nil),
            ("textured classic", .classic, texture),
        ]

        for entry in cases {
            var theme = StudioTheme()
            theme.shape = entry.shape
            theme.opacity = 1.0
            let artwork = StudioArtwork(theme: theme, image: nil, texture: entry.texture)
            let sector = StudioSector(index: 0, count: 6, theme: theme)
            let fillColor = Color(.sRGB, red: 0.22, green: 0.56, blue: 0.92, opacity: 1.0)

            let standardView = StudioSectorFill(
                sector: sector,
                artwork: artwork,
                color: fillColor,
                discDiameter: diameter,
                reduceTransparency: false
            )
            .frame(width: diameter, height: diameter)

            let reducedView = StudioSectorFill(
                sector: sector,
                artwork: artwork,
                color: fillColor,
                discDiameter: diameter,
                reduceTransparency: true
            )
            .frame(width: diameter, height: diameter)

            let stdRep = try renderHostedBitmap(standardView, size: size)
            let rtRep = try renderHostedBitmap(reducedView, size: size)

            let stdPixel = try XCTUnwrap(stdRep.colorAt(x: sampleX, y: sampleY)?.usingColorSpace(.sRGB))
            let rtPixel = try XCTUnwrap(rtRep.colorAt(x: sampleX, y: sampleY)?.usingColorSpace(.sRGB))

            XCTAssertGreaterThanOrEqual(
                rtPixel.alphaComponent,
                0.75,
                "\(entry.label) outer rim at 0.92R must stay opaque under Reduce Transparency (got \(rtPixel.alphaComponent))"
            )
            XCTAssertGreaterThan(
                rtPixel.alphaComponent - stdPixel.alphaComponent,
                0.25,
                "\(entry.label) outer rim alpha at 0.92R must be significantly higher under Reduce Transparency (rt=\(rtPixel.alphaComponent), std=\(stdPixel.alphaComponent))"
            )
        }
    }
}
