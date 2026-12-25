#!/usr/bin/env swift
// Renders Halo's custom DMG installer window background at 1x (660×440) and
// 2x Retina (1320×880), then combines them into a multi-resolution TIFF via
// `tiffutil -cathidpicheck` so Finder displays razor-sharp artwork on both
// standard and Retina displays at exact 1:1 point coordinates.
//
// Usage:
//   swift scripts/render-dmg-bg.swift [outputDir] [version]
//   Defaults: outputDir = dist/dmg-assets, version = ""
//
// Outputs in outputDir:
//   background.png        (660×440, 72 dpi)
//   background@2x.png     (1320×880, 144 dpi)
//   background.tiff       (multi-rep 1x + 2x for Finder .DS_Store)
//
// Coordinate contract (shared with scripts/build-dmg.sh):
//   Window content area: 660 × 440 pt  (titlebar ~32 pt → window height 472 pt)
//   Icon size:           104 pt
//   Halo.app center:     (178, 224) in top-left Finder coordinates
//   Applications center: (482, 224) in top-left Finder coordinates

import AppKit
import CoreGraphics
import CoreText
import Foundation
import SwiftUI

let outputDir = CommandLine.arguments.count >= 2 ? CommandLine.arguments[1] : "dist/dmg-assets"
let appVersion = CommandLine.arguments.count >= 3 ? CommandLine.arguments[2] : ""

// Logical canvas size (points)
let canvasW: CGFloat = 660
let canvasH: CGFloat = 440

// Finder top-left coordinates for the two icons (iconSize = 104 pt)
let haloX: CGFloat = 178
let appsX: CGFloat = 482
let iconCenterYTop: CGFloat = 224

// Convert Finder top-left Y to CoreGraphics bottom-left Y
func cgY(_ topY: CGFloat) -> CGFloat {
    canvasH - topY
}

let haloCenter = CGPoint(x: haloX, y: cgY(iconCenterYTop))
let appsCenter = CGPoint(x: appsX, y: cgY(iconCenterYTop))

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: srgb, components: [r, g, b, a])!
}

func continuousRoundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
}

/// Draw a single radial glow circle with smooth falloff.
func drawRadialGlow(
    in ctx: CGContext,
    center: CGPoint,
    radius: CGFloat,
    innerColor: CGColor,
    midColor: CGColor? = nil,
    outerColor: CGColor
) {
    let colors: [CGColor]
    let locations: [CGFloat]
    if let mid = midColor {
        colors = [innerColor, mid, outerColor]
        locations = [0.0, 0.45, 1.0]
    } else {
        colors = [innerColor, outerColor]
        locations = [0.0, 1.0]
    }
    guard let grad = CGGradient(colorsSpace: srgb, colors: colors as CFArray, locations: locations) else {
        return
    }
    ctx.drawRadialGradient(
        grad,
        startCenter: center,
        startRadius: 0,
        endCenter: center,
        endRadius: radius,
        options: [.drawsAfterEndLocation]
    )
}

/// Draw centered attributed text at a given top-left optical center Y.
func drawCenteredText(
    _ string: String,
    in ctx: CGContext,
    centerX: CGFloat,
    topY: CGFloat,
    font: NSFont,
    color: NSColor,
    kern: CGFloat = 0
) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .kern: kern,
    ]
    let attrStr = NSAttributedString(string: string, attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrStr)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
    let x = centerX - width / 2.0
    let baselineY = cgY(topY) - (ascent - descent) / 2.0

    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: x, y: baselineY)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

/// Halo's 8-petal OKLCH-inspired prismatic accents (matching scripts/render-icon.swift).
let petalHues: [(CGFloat, CGFloat, CGFloat)] = [
    (0.42, 0.56, 1.00), // 0: N  - indigo sapphire
    (0.14, 0.80, 1.00), // 1: NE - electric cyan (hero lit sector)
    (0.16, 0.84, 0.72), // 2: E  - aqua-mint
    (0.36, 0.82, 0.52), // 3: SE - emerald jade
    (0.96, 0.72, 0.24), // 4: S  - gold-amber (left open for Finder label)
    (0.96, 0.42, 0.44), // 5: SW - coral ruby
    (0.84, 0.38, 0.80), // 6: W  - orchid
    (0.58, 0.44, 0.98), // 7: NW - violet
]

func renderArtwork(into ctx: CGContext) {
    // ------------------------------------------------------------------
    // 1. Studio optical canvas base (light cool pearl → soft silver-blue)
    //    Keeps Finder's black icon labels crisp in both Light & Dark Mode.
    // ------------------------------------------------------------------
    ctx.saveGState()
    let baseGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(0.978, 0.985, 0.997, 1.0), // top pearl
            rgba(0.952, 0.965, 0.986, 1.0), // mid cool alabaster
            rgba(0.926, 0.945, 0.975, 1.0), // bottom atmospheric slate-mist
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        baseGrad,
        start: CGPoint(x: canvasW * 0.5, y: canvasH),
        end: CGPoint(x: canvasW * 0.5, y: 0),
        options: []
    )

    // Subtle overhead studio key-light
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: canvasW * 0.5, y: canvasH * 0.97),
        radius: 420,
        innerColor: rgba(1.0, 1.0, 1.0, 0.88),
        midColor: rgba(1.0, 1.0, 1.0, 0.30),
        outerColor: rgba(1.0, 1.0, 1.0, 0.0)
    )
    ctx.restoreGState()

    // ------------------------------------------------------------------
    // 2. Ambient prismatic light wash behind Halo.app & soft landing glow
    //    behind Applications
    // ------------------------------------------------------------------
    ctx.saveGState()
    // Primary electric-cyan refraction (from Halo's 1:30 hero sector)
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: haloCenter.x + 34, y: haloCenter.y + 32),
        radius: 168,
        innerColor: rgba(0.14, 0.78, 1.00, 0.24),
        midColor: rgba(0.24, 0.68, 1.00, 0.10),
        outerColor: rgba(0.24, 0.68, 1.00, 0.0)
    )
    // Secondary indigo-violet counterweight (NW/W side of Halo)
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: haloCenter.x - 40, y: haloCenter.y + 18),
        radius: 148,
        innerColor: rgba(0.54, 0.44, 0.98, 0.14),
        midColor: rgba(0.46, 0.52, 0.98, 0.05),
        outerColor: rgba(0.46, 0.52, 0.98, 0.0)
    )
    // Warm subtle rose/coral whisper on lower-left petal rim
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: haloCenter.x - 28, y: haloCenter.y - 38),
        radius: 112,
        innerColor: rgba(0.95, 0.46, 0.64, 0.085),
        outerColor: rgba(0.95, 0.46, 0.64, 0.0)
    )
    // Soft azure landing glow behind Applications drop zone
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: appsCenter.x, y: appsCenter.y - 4),
        radius: 152,
        innerColor: rgba(0.18, 0.62, 1.00, 0.15),
        midColor: rgba(0.26, 0.66, 1.00, 0.06),
        outerColor: rgba(0.26, 0.66, 1.00, 0.0)
    )
    ctx.restoreGState()

    // ------------------------------------------------------------------
    // 3. Precision studio dot-matrix (fades smoothly near edges & copy)
    // ------------------------------------------------------------------
    ctx.saveGState()
    let step: CGFloat = 18
    let midStage = CGPoint(x: canvasW * 0.5, y: haloCenter.y)
    var gx: CGFloat = 18
    while gx < canvasW - 10 {
        var gy: CGFloat = 18
        while gy < canvasH - 10 {
            let dx = (gx - midStage.x) / 295.0
            let dy = (gy - midStage.y) / 160.0
            let dist = sqrt(dx * dx + dy * dy)
            if dist < 1.05 {
                let falloff = pow(max(0, 1.0 - dist / 1.05), 1.65)
                let alpha = 0.082 * falloff
                ctx.setFillColor(rgba(0.22, 0.30, 0.46, alpha))
                ctx.fillEllipse(in: CGRect(x: gx - 0.85, y: gy - 0.85, width: 1.7, height: 1.7))
            }
            gy += step
        }
        gx += step
    }
    ctx.restoreGState()

    // ------------------------------------------------------------------
    // 4. Left Stage: Halo Radial Reticle (open cleanly at 6 o'clock so
    //    Finder's "Halo.app" label rests inside a dedicated bezel cutout)
    // ------------------------------------------------------------------
    ctx.saveGState()
    let innerRingR: CGFloat = 67
    let outerRingR: CGFloat = 83
    // 6 o'clock cutout spans CG angles -118° ... -62° (242° ... 298°)
    let cutoutStartRad: CGFloat = -62.0 * .pi / 180.0
    let cutoutEndRad: CGFloat   = 242.0 * .pi / 180.0

    // Subtle luminous glass disc backing behind Halo.app
    drawRadialGlow(
        in: ctx,
        center: haloCenter,
        radius: outerRingR + 14,
        innerColor: rgba(1.0, 1.0, 1.0, 0.58),
        midColor: rgba(1.0, 1.0, 1.0, 0.20),
        outerColor: rgba(1.0, 1.0, 1.0, 0.0)
    )

    // Outer compass arc (open at 6 o'clock for clean label typography)
    ctx.saveGState()
    let outerArc = CGMutablePath()
    outerArc.addArc(
        center: haloCenter,
        radius: outerRingR,
        startAngle: cutoutStartRad,
        endAngle: cutoutEndRad,
        clockwise: false
    )
    ctx.addPath(outerArc)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(rgba(0.18, 0.26, 0.42, 0.11))
    ctx.setLineWidth(1.0)
    ctx.strokePath()
    ctx.restoreGState()

    // Inner dashed calibration arc (also open at 6 o'clock)
    ctx.saveGState()
    let innerArc = CGMutablePath()
    innerArc.addArc(
        center: haloCenter,
        radius: innerRingR,
        startAngle: cutoutStartRad,
        endAngle: cutoutEndRad,
        clockwise: false
    )
    ctx.addPath(innerArc)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(rgba(0.18, 0.26, 0.42, 0.14))
    ctx.setLineWidth(0.9)
    ctx.setLineDash(phase: 2, lengths: [3, 5])
    ctx.strokePath()
    ctx.restoreGState()

    // Radial sector divider ticks & prismatic rim segments (skipping 6 o'clock slot 4)
    for i in 0..<8 {
        if i == 4 { continue } // keep 6 o'clock clear for "Halo.app" label
        let centerDeg: CGFloat = 90.0 - CGFloat(i) * 45.0
        let startRad = (centerDeg - 18.5) * .pi / 180.0
        let endRad   = (centerDeg + 18.5) * .pi / 180.0
        let (r, g, b) = petalHues[i]
        let isHero = (i == 1) // 1:30 NE electric cyan sector

        // Prismatic arc segment along outer ring
        ctx.saveGState()
        let segPath = CGMutablePath()
        segPath.addArc(
            center: haloCenter,
            radius: outerRingR,
            startAngle: startRad,
            endAngle: endRad,
            clockwise: false
        )
        ctx.addPath(segPath)
        ctx.setLineCap(.round)
        if isHero {
            ctx.setShadow(offset: .zero, blur: 7, color: rgba(r, g, b, 0.48))
            ctx.setStrokeColor(rgba(r, g, b, 0.84))
            ctx.setLineWidth(2.6)
        } else {
            ctx.setStrokeColor(rgba(r, g, b, 0.34))
            ctx.setLineWidth(1.6)
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    // 7 radial divider ticks around the open bezel (between sectors)
    for boundaryDeg in [112.5, 67.5, 22.5, -22.5, -157.5, 157.5] as [CGFloat] {
        let tickRad = boundaryDeg * .pi / 180.0
        ctx.saveGState()
        ctx.setStrokeColor(rgba(0.20, 0.28, 0.44, 0.12))
        ctx.setLineWidth(0.85)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(
            x: haloCenter.x + cos(tickRad) * (innerRingR + 3),
            y: haloCenter.y + sin(tickRad) * (innerRingR + 3)
        ))
        ctx.addLine(to: CGPoint(
            x: haloCenter.x + cos(tickRad) * (outerRingR - 3),
            y: haloCenter.y + sin(tickRad) * (outerRingR - 3)
        ))
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Subtle index marker dot at 12 o'clock (matching Halo's slot 0 north anchor)
    let northDot = CGPoint(x: haloCenter.x, y: haloCenter.y + outerRingR + 9.0)
    ctx.setFillColor(rgba(0.22, 0.32, 0.50, 0.28))
    ctx.fillEllipse(in: CGRect(x: northDot.x - 1.6, y: northDot.y - 1.6, width: 3.2, height: 3.2))
    ctx.restoreGState()

    // ------------------------------------------------------------------
    // 5. Right Stage: Liquid Glass Drop Zone framing BOTH the Applications
    //    folder icon AND its Finder filename label with balanced padding.
    //    Icon top = 224-52 = 172, label bottom ≈ 224+74 = 298 → center ≈ 235
    // ------------------------------------------------------------------
    ctx.saveGState()
    let dropW: CGFloat = 158
    let dropH: CGFloat = 166
    let dropCenterTopY: CGFloat = iconCenterYTop + 11 // optically centered around icon + label
    let dropRect = CGRect(
        x: appsCenter.x - dropW / 2,
        y: cgY(dropCenterTopY) - dropH / 2,
        width: dropW,
        height: dropH
    )
    let dropPath = continuousRoundedRect(dropRect, radius: 34)

    // Translucent frosted glass interior
    ctx.saveGState()
    ctx.addPath(dropPath)
    ctx.clip()
    let dropFillGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(1.0, 1.0, 1.0, 0.66),
            rgba(0.95, 0.98, 1.0, 0.38),
            rgba(0.86, 0.93, 1.0, 0.28),
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        dropFillGrad,
        start: CGPoint(x: dropRect.midX, y: dropRect.maxY),
        end: CGPoint(x: dropRect.midX, y: dropRect.minY),
        options: []
    )
    ctx.restoreGState()

    // Dashed target border (subtle cyan-azure)
    ctx.saveGState()
    ctx.addPath(dropPath)
    ctx.setStrokeColor(rgba(0.16, 0.54, 0.92, 0.36))
    ctx.setLineWidth(1.35)
    ctx.setLineCap(.round)
    ctx.setLineDash(phase: 3, lengths: [6.5, 6.5])
    ctx.strokePath()
    ctx.restoreGState()

    // Crisp inner specular rim for liquid-glass polish
    ctx.saveGState()
    let insetRect = dropRect.insetBy(dx: 1.5, dy: 1.5)
    let insetPath = continuousRoundedRect(insetRect, radius: 32.5)
    ctx.addPath(insetPath)
    ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.78))
    ctx.setLineWidth(1.0)
    ctx.strokePath()
    ctx.restoreGState()
    ctx.restoreGState()

    // ------------------------------------------------------------------
    // 6. Central Direction Guide: Symmetric kinetic trail + Glass Pill
    // ------------------------------------------------------------------
    ctx.saveGState()
    let trailStartX = haloCenter.x + outerRingR + 12
    let trailEndX   = appsCenter.x - dropW / 2 - 12
    let midX = (trailStartX + trailEndX) * 0.5
    let midY = haloCenter.y

    let lineGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(0.14, 0.78, 1.00, 0.18),
            rgba(0.14, 0.66, 0.98, 0.56),
            rgba(0.18, 0.52, 0.94, 0.24),
        ] as CFArray,
        locations: [0.0, 0.5, 1.0]
    )!

    ctx.saveGState()
    let guideLine = CGMutablePath()
    guideLine.move(to: CGPoint(x: trailStartX, y: midY))
    guideLine.addLine(to: CGPoint(x: trailEndX, y: midY))
    let dashedGuide = guideLine.copy(dashingWithPhase: 0, lengths: [3.5, 4.5])
    let strokedGuide = dashedGuide.copy(strokingWithWidth: 1.45, lineCap: .round, lineJoin: .round, miterLimit: 4)
    ctx.addPath(strokedGuide)
    ctx.clip()
    ctx.drawLinearGradient(
        lineGrad,
        start: CGPoint(x: trailStartX, y: midY),
        end: CGPoint(x: trailEndX, y: midY),
        options: []
    )
    ctx.restoreGState()

    // Floating liquid-glass capsule badge at exact visual midpoint
    let pillW: CGFloat = 50
    let pillH: CGFloat = 34
    let pillRect = CGRect(x: midX - pillW / 2, y: midY - pillH / 2, width: pillW, height: pillH)
    let pillPath = continuousRoundedRect(pillRect, radius: pillH / 2)

    // Soft elevated ambient shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 13, color: rgba(0.10, 0.24, 0.48, 0.15))
    ctx.addPath(pillPath)
    ctx.setFillColor(rgba(1.0, 1.0, 1.0, 0.90))
    ctx.fillPath()
    ctx.restoreGState()

    // Glass fill + top-lit bevel
    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.clip()
    let pillGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(1.0, 1.0, 1.0, 0.98),
            rgba(0.95, 0.98, 1.0, 0.86),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        pillGrad,
        start: CGPoint(x: pillRect.midX, y: pillRect.maxY),
        end: CGPoint(x: pillRect.midX, y: pillRect.minY),
        options: []
    )
    ctx.restoreGState()

    // Glass rim stroke
    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.setStrokeColor(rgba(0.16, 0.44, 0.78, 0.20))
    ctx.setLineWidth(1.0)
    ctx.strokePath()
    ctx.restoreGState()

    // Crisp right-pointing arrow inside the glass pill (prismatic cyan→blue gradient)
    ctx.saveGState()
    let arrowPath = CGMutablePath()
    let shaftLeft = midX - 8.5
    let shaftRight = midX + 7.5
    let headSpan: CGFloat = 5.6
    arrowPath.move(to: CGPoint(x: shaftLeft, y: midY))
    arrowPath.addLine(to: CGPoint(x: shaftRight, y: midY))
    arrowPath.move(to: CGPoint(x: shaftRight - headSpan, y: midY + headSpan))
    arrowPath.addLine(to: CGPoint(x: shaftRight, y: midY))
    arrowPath.addLine(to: CGPoint(x: shaftRight - headSpan, y: midY - headSpan))

    let strokedArrow = arrowPath.copy(strokingWithWidth: 2.2, lineCap: .round, lineJoin: .round, miterLimit: 4)
    ctx.addPath(strokedArrow)
    ctx.clip()
    let arrowGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(0.10, 0.72, 0.96, 1.0),
            rgba(0.22, 0.44, 0.96, 1.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        arrowGrad,
        start: CGPoint(x: shaftLeft, y: midY),
        end: CGPoint(x: shaftRight + 2, y: midY),
        options: []
    )
    ctx.restoreGState()
    ctx.restoreGState()

    // ------------------------------------------------------------------
    // 7. Editorial header & understated technical footer
    // ------------------------------------------------------------------
    let titleFont = NSFont.systemFont(ofSize: 27, weight: .semibold)
    let subtitleFont = NSFont.systemFont(ofSize: 13.5, weight: .regular)
    let footerFont = NSFont.monospacedSystemFont(ofSize: 10.0, weight: .medium)

    drawCenteredText(
        "Install Halo",
        in: ctx,
        centerX: canvasW * 0.5,
        topY: 48,
        font: titleFont,
        color: NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.18, alpha: 0.94),
        kern: -0.55
    )

    drawCenteredText(
        "Drag Halo into Applications",
        in: ctx,
        centerX: canvasW * 0.5,
        topY: 77,
        font: subtitleFont,
        color: NSColor(calibratedRed: 0.34, green: 0.40, blue: 0.50, alpha: 0.90),
        kern: -0.1
    )

    let footerText: String = {
        if appVersion.isEmpty {
            return "⌘ ⌥ SPACE   ·   RADIAL APP LAUNCHER FOR MACOS"
        } else {
            return "HALO \(appVersion)   ·   ⌘ ⌥ SPACE   ·   RADIAL APP LAUNCHER"
        }
    }()

    drawCenteredText(
        footerText,
        in: ctx,
        centerX: canvasW * 0.5,
        topY: 404,
        font: footerFont,
        color: NSColor(calibratedRed: 0.44, green: 0.50, blue: 0.60, alpha: 0.72),
        kern: 0.85
    )

    // Subtle top-edge specular hairline for clean transition below window titlebar
    ctx.saveGState()
    ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.80))
    ctx.setLineWidth(1.0)
    ctx.move(to: CGPoint(x: 0, y: canvasH - 0.5))
    ctx.addLine(to: CGPoint(x: canvasW, y: canvasH - 0.5))
    ctx.strokePath()
    ctx.restoreGState()
}

func writePNG(scale: Int, to url: URL) throws {
    let pixelW = Int(canvasW) * scale
    let pixelH = Int(canvasH) * scale

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelW,
        pixelsHigh: pixelH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "HaloDMG", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }
    // Setting logical size establishes exact DPI (72 for 1x, 144 for 2x) and
    // configures NSGraphicsContext's CTM automatically.
    rep.size = NSSize(width: canvasW, height: canvasH)

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "HaloDMG", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create NSGraphicsContext"])
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let cgCtx = nsCtx.cgContext
    cgCtx.setAllowsAntialiasing(true)
    cgCtx.setShouldAntialias(true)
    cgCtx.setShouldSmoothFonts(true)
    renderArtwork(into: cgCtx)
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "HaloDMG", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try pngData.write(to: url)
}

let fm = FileManager.default
let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)

let png1x = dirURL.appendingPathComponent("background.png")
let png2x = dirURL.appendingPathComponent("background@2x.png")
let tiffOut = dirURL.appendingPathComponent("background.tiff")

try writePNG(scale: 1, to: png1x)
try writePNG(scale: 2, to: png2x)

// Combine 1x and 2x into a HiDPI multi-representation TIFF for Finder
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
proc.arguments = ["-cathidpicheck", png1x.path, png2x.path, "-out", tiffOut.path]
try proc.run()
proc.waitUntilExit()

if proc.terminationStatus != 0 {
    fputs("error: tiffutil exited with \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}

print("Rendered DMG background:")
print("  1x:   \(png1x.path)")
print("  2x:   \(png2x.path)")
print("  tiff: \(tiffOut.path)")
