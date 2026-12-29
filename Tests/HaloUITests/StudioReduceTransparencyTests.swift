import XCTest
import AppKit
import SwiftUI
import HaloCore
@testable import HaloUI

@MainActor
final class StudioReduceTransparencyTests: XCTestCase {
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

    // MARK: - StudioBackground.effectiveBackdropOpacity

    func test_studioBackground_effectiveBackdropOpacity_exhaustiveBackdropMatrix() {
        let allBackdrops = StudioTheme.Backdrop.allCases
        XCTAssertEqual(allBackdrops.count, 8, "Update expectations if StudioTheme.Backdrop gains new cases")

        let finiteOpacities: [Double] = [0.20, 0.78, 1.0]
        let opaqueUnderRT: Set<StudioTheme.Backdrop> = [.blur, .image, .gradient, .pond, .dawn, .night]

        for backdrop in allBackdrops {
            for opacity in finiteOpacities {
                let standard = StudioBackground.effectiveBackdropOpacity(
                    for: backdrop,
                    opacity: opacity,
                    reduceTransparency: false
                )
                let reduced = StudioBackground.effectiveBackdropOpacity(
                    for: backdrop,
                    opacity: opacity,
                    reduceTransparency: true
                )

                switch backdrop {
                case .transparent:
                    XCTAssertEqual(standard, 0.0, accuracy: 0.0001)
                    XCTAssertEqual(reduced, 0.0, accuracy: 0.0001)
                case .dim:
                    XCTAssertEqual(standard, opacity, accuracy: 0.0001)
                    XCTAssertEqual(reduced, opacity, accuracy: 0.0001)
                default:
                    XCTAssertTrue(opaqueUnderRT.contains(backdrop))
                    XCTAssertEqual(standard, opacity, accuracy: 0.0001)
                    XCTAssertEqual(reduced, max(0.96, opacity), accuracy: 0.0001)
                }
            }
        }
    }

    func test_studioBackground_effectiveBackdropOpacity_sanitizesClampedAndNonFiniteInputs() {
        let cases: [(input: Double, expectedSafe: Double)] = [
            (-0.25, 0.0),
            (1.75, 1.0),
            (.nan, 1.0),
            (.infinity, 1.0),
            (-.infinity, 1.0),
        ]

        for backdrop in StudioTheme.Backdrop.allCases {
            for entry in cases {
                let standard = StudioBackground.effectiveBackdropOpacity(
                    for: backdrop,
                    opacity: entry.input,
                    reduceTransparency: false
                )
                let reduced = StudioBackground.effectiveBackdropOpacity(
                    for: backdrop,
                    opacity: entry.input,
                    reduceTransparency: true
                )

                XCTAssertTrue(standard.isFinite)
                XCTAssertTrue(reduced.isFinite)

                switch backdrop {
                case .transparent:
                    XCTAssertEqual(standard, 0.0, accuracy: 0.0001)
                    XCTAssertEqual(reduced, 0.0, accuracy: 0.0001)
                case .dim:
                    XCTAssertEqual(standard, entry.expectedSafe, accuracy: 0.0001)
                    XCTAssertEqual(reduced, entry.expectedSafe, accuracy: 0.0001)
                case .blur, .image, .gradient, .pond, .dawn, .night:
                    XCTAssertEqual(standard, entry.expectedSafe, accuracy: 0.0001)
                    XCTAssertEqual(reduced, max(0.96, entry.expectedSafe), accuracy: 0.0001)
                }
            }
        }
    }

    // MARK: - StudioBotanicalWheel.effectiveOpacity & Equatable

    func test_studioBotanicalWheel_effectiveOpacity_standardReduceTransparencyAndNonFinite() {
        let finiteOpacities: [Double] = [0.20, 0.78, 0.96, 0.99, 1.0]
        for opacity in finiteOpacities {
            XCTAssertEqual(
                StudioBotanicalWheel.effectiveOpacity(themeOpacity: opacity, reduceTransparency: false),
                opacity,
                accuracy: 0.0001
            )
            XCTAssertEqual(
                StudioBotanicalWheel.effectiveOpacity(themeOpacity: opacity, reduceTransparency: true),
                max(0.96, opacity),
                accuracy: 0.0001
            )
        }

        XCTAssertEqual(StudioBotanicalWheel.effectiveOpacity(themeOpacity: -0.5, reduceTransparency: false), 0.0, accuracy: 0.0001)
        XCTAssertEqual(StudioBotanicalWheel.effectiveOpacity(themeOpacity: -0.5, reduceTransparency: true), 0.96, accuracy: 0.0001)
        XCTAssertEqual(StudioBotanicalWheel.effectiveOpacity(themeOpacity: 2.0, reduceTransparency: false), 1.0, accuracy: 0.0001)
        XCTAssertEqual(StudioBotanicalWheel.effectiveOpacity(themeOpacity: 2.0, reduceTransparency: true), 1.0, accuracy: 0.0001)

        for nonFinite in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(StudioBotanicalWheel.effectiveOpacity(themeOpacity: nonFinite, reduceTransparency: false), 1.0, accuracy: 0.0001)
            XCTAssertEqual(StudioBotanicalWheel.effectiveOpacity(themeOpacity: nonFinite, reduceTransparency: true), 1.0, accuracy: 0.0001)
        }
    }

    func test_studioBotanicalWheel_equatableDetectsReduceTransparencyToggle() {
        let layout = RadialGeometry.liveRingLayout(slotCount: 6)
        let slots = (0..<6).map {
            HaloSlot(
                id: $0,
                app: nil,
                identityColor: IdentityColor(lightness: 0.62, chroma: 0.14, hue: 210),
                runState: .launchable,
                isPinned: false
            )
        }

        for shape in [StudioTheme.Shape.leaf, .petal] {
            var theme = StudioTheme()
            theme.shape = shape
            theme.opacity = 0.25
            let artwork = StudioArtwork(theme: theme)

            let standardA = StudioBotanicalWheel(artwork: artwork, layout: layout, slots: slots, reduceTransparency: false)
            let standardB = StudioBotanicalWheel(artwork: artwork, layout: layout, slots: slots)
            let reducedA = StudioBotanicalWheel(artwork: artwork, layout: layout, slots: slots, reduceTransparency: true)
            let reducedB = StudioBotanicalWheel(artwork: artwork, layout: layout, slots: slots, reduceTransparency: true)

            XCTAssertEqual(standardA, standardB, "Default reduceTransparency should equal false for \(shape)")
            XCTAssertEqual(reducedA, reducedB, "Matching reduceTransparency == true should be equal for \(shape)")
            XCTAssertNotEqual(
                standardA,
                reducedA,
                "StudioBotanicalWheel.== must detect Reduce Transparency transitions for \(shape)"
            )
        }
    }

    // MARK: - StudioSectorFill.effectiveOpacity & usesOpaqueBubbleBacking

    func test_studioSectorFill_effectiveOpacityAndOpaqueBubbleBacking_exhaustiveShapeMatrix() {
        let allShapes = StudioTheme.Shape.allCases
        XCTAssertEqual(allShapes.count, 5, "Update expectations if StudioTheme.Shape gains new cases")

        let finiteOpacities: [Double] = [0.20, 0.78, 1.0]

        for shape in allShapes {
            XCTAssertFalse(
                StudioSectorFill.usesOpaqueBubbleBacking(for: shape, reduceTransparency: false),
                "Standard mode must not force opaque bubble backing for \(shape)"
            )
            XCTAssertEqual(
                StudioSectorFill.usesOpaqueBubbleBacking(for: shape, reduceTransparency: true),
                shape == .bubble,
                "Only .bubble should enable opaque bubble backing under Reduce Transparency (shape=\(shape))"
            )

            for opacity in finiteOpacities {
                let standard = StudioSectorFill.effectiveOpacity(
                    themeOpacity: opacity,
                    shape: shape,
                    reduceTransparency: false
                )
                let reduced = StudioSectorFill.effectiveOpacity(
                    themeOpacity: opacity,
                    shape: shape,
                    reduceTransparency: true
                )

                XCTAssertEqual(standard, opacity, accuracy: 0.0001)
                let expectedReduced = (shape == .bubble) ? max(0.96, opacity) : opacity
                XCTAssertEqual(reduced, expectedReduced, accuracy: 0.0001)
            }

            for nonFinite in [Double.nan, .infinity, -.infinity] {
                XCTAssertEqual(
                    StudioSectorFill.effectiveOpacity(themeOpacity: nonFinite, shape: shape, reduceTransparency: false),
                    1.0,
                    accuracy: 0.0001
                )
                XCTAssertEqual(
                    StudioSectorFill.effectiveOpacity(themeOpacity: nonFinite, shape: shape, reduceTransparency: true),
                    1.0,
                    accuracy: 0.0001
                )
            }
        }
    }

    // MARK: - Off-screen bitmap verification

    func test_studioSectorFill_bubbleCenterIsOpaqueUnderReduceTransparencyEvenAtLowOpacity() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let diameter: CGFloat = 240
        let size = NSSize(width: diameter, height: diameter)
        var theme = StudioTheme()
        theme.shape = .bubble
        theme.opacity = 0.20
        let artwork = StudioArtwork(theme: theme)
        let sector = StudioSector(index: 0, count: 6, theme: theme)
        let fillColor = Color(.sRGB, red: 0.20, green: 0.58, blue: 0.90, opacity: 1.0)

        let bubble = sector.bubbleGeometry(in: CGRect(origin: .zero, size: size))
        let sampleX = Int(bubble.center.x.rounded())
        let sampleY = Int(bubble.center.y.rounded())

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
            0.92,
            "Bubble center under Reduce Transparency must be opaque even at low theme opacity (got \(rtPixel.alphaComponent))"
        )
        XCTAssertLessThanOrEqual(
            stdPixel.alphaComponent,
            0.30,
            "Standard bubble center at 0.20 theme opacity should remain translucent (got \(stdPixel.alphaComponent))"
        )
    }

    func test_studioBackground_nonBlurBackdropsRenderOpaqueUnderReduceTransparency() throws {
        try XCTSkipIf(NSScreen.main == nil, "needs a window server")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let size = NSSize(width: 120, height: 80)

        for backdrop in [StudioTheme.Backdrop.gradient, .pond, .dawn, .night] {
            var theme = StudioTheme()
            theme.backdrop = backdrop
            theme.dim = 0.0
            let artwork = StudioArtwork(theme: theme)

            let stdRep = try renderHostedBitmap(
                StudioBackground(
                    artwork: artwork,
                    live: false,
                    animateTransitions: false,
                    opacityOverride: 0.20,
                    reduceTransparencyOverride: false
                ),
                size: size
            )
            let rtRep = try renderHostedBitmap(
                StudioBackground(
                    artwork: artwork,
                    live: false,
                    animateTransitions: false,
                    opacityOverride: 0.20,
                    reduceTransparencyOverride: true
                ),
                size: size
            )

            let stdPixel = try XCTUnwrap(stdRep.colorAt(x: 60, y: 40)?.usingColorSpace(.sRGB))
            let rtPixel = try XCTUnwrap(rtRep.colorAt(x: 60, y: 40)?.usingColorSpace(.sRGB))

            XCTAssertGreaterThanOrEqual(
                rtPixel.alphaComponent,
                0.94,
                "StudioBackground \(backdrop) under Reduce Transparency must clamp opacity >= 0.96 (got \(rtPixel.alphaComponent))"
            )
            XCTAssertLessThanOrEqual(
                stdPixel.alphaComponent,
                0.30,
                "StudioBackground \(backdrop) standard mode at 0.20 opacity should stay translucent (got \(stdPixel.alphaComponent))"
            )
        }
    }
}
