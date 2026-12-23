#!/usr/bin/env swift
// Renders Halo's app icon at every size required by Apple's .iconset bundle.
// Usage: swift scripts/render-icon.swift [outputDir]   (default: Resources/Halo.iconset)
//
// Drawn entirely with CoreGraphics so it stays razor-sharp at every size
// (16 px to 1024 px) with zero external build dependencies.
//
// Design: "Prismatic Liquid Glass Halo"
// - True Apple macOS continuous squircle (824×824 on 1024×1024 canvas, flat
//   sides + G2 continuous corners, matching Apple's macOS icon grid)
// - Deep midnight obsidian-slate studio glass base with refined top-lit bevel
// - Sculpted 8-sector smoked-glass radial wheel with luminous OKLCH prismatic
//   refraction along each petal's outer rim
// - Hero North-East (1:30) active glass wedge lit from within by electric
//   cyan → azure → cobalt refraction, spilling ambient light across the disc
// - Precision concave center lens with subtle cyan light kiss and a crisp
//   white-glass directional core indicator pointing toward the lit sector

import AppKit
import CoreGraphics
import Foundation
import SwiftUI

let outputDir: String = {
    if CommandLine.arguments.count >= 2 {
        return CommandLine.arguments[1]
    }
    return "Resources/Halo.iconset"
}()

let sizes: [(name: String, pixels: Int)] = [
    ("icon_16x16.png",     16),
    ("icon_16x16@2x.png",  32),
    ("icon_32x32.png",     32),
    ("icon_32x32@2x.png",  64),
    ("icon_128x128.png",   128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png",   256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png",   512),
    ("icon_512x512@2x.png", 1024),
]

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: srgb, components: [r, g, b, a])!
}

/// Exact Apple continuous-corner squircle via SwiftUI's native `.continuous`
/// corner curve (`cornerRadius = 0.2237 × box`), matching official macOS icons
/// pixel-for-pixel with flat sides and silky G2 corner transitions.
func macOSSquirclePath(in rect: CGRect) -> CGPath {
    let radius = min(rect.width, rect.height) * 0.2237
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    return shape.path(in: rect).cgPath
}

/// Annular sector wedge with subtle rounded corners so every glass petal
/// feels precision-milled rather than harshly sharp.
func roundedSectorPath(
    cx: CGFloat, cy: CGFloat,
    innerR: CGFloat, outerR: CGFloat,
    startAngle: CGFloat, endAngle: CGFloat,
    cornerRadius: CGFloat
) -> CGPath {
    let cr = min(cornerRadius, (outerR - innerR) * 0.28)
    let outerDelta = cr / max(outerR, 1)
    let innerDelta = cr / max(innerR, 1)

    func pt(_ r: CGFloat, _ a: CGFloat) -> CGPoint {
        CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
    }

    let p = CGMutablePath()
    // Outer arc from startAngle + outerDelta to endAngle - outerDelta
    p.move(to: pt(outerR, startAngle + outerDelta))
    p.addArc(center: CGPoint(x: cx, y: cy), radius: outerR,
             startAngle: startAngle + outerDelta, endAngle: endAngle - outerDelta, clockwise: false)
    // Outer-end corner → radial line inward
    p.addQuadCurve(to: pt(outerR - cr, endAngle), control: pt(outerR, endAngle))
    p.addLine(to: pt(innerR + cr, endAngle))
    // Inner-end corner → inner arc back to startAngle
    p.addQuadCurve(to: pt(innerR, endAngle - innerDelta), control: pt(innerR, endAngle))
    p.addArc(center: CGPoint(x: cx, y: cy), radius: innerR,
             startAngle: endAngle - innerDelta, endAngle: startAngle + innerDelta, clockwise: true)
    // Inner-start corner → radial line outward
    p.addQuadCurve(to: pt(innerR + cr, startAngle), control: pt(innerR, startAngle))
    p.addLine(to: pt(outerR - cr, startAngle))
    // Outer-start corner closing to outer arc
    p.addQuadCurve(to: pt(outerR, startAngle + outerDelta), control: pt(outerR, startAngle))
    p.closeSubpath()
    return p
}

/// Per-petal OKLCH-inspired prismatic accents (clockwise from 12 o'clock).
let petalHues: [(CGFloat, CGFloat, CGFloat)] = [
    (0.42, 0.56, 1.00), // 0: N  - indigo sapphire
    (0.14, 0.82, 1.00), // 1: NE - electric cyan (hero lit sector)
    (0.16, 0.88, 0.74), // 2: E  - luminous aqua-mint
    (0.36, 0.86, 0.52), // 3: SE - emerald jade
    (0.99, 0.76, 0.24), // 4: S  - warm gold-amber
    (0.99, 0.42, 0.42), // 5: SW - coral ruby
    (0.88, 0.36, 0.82), // 6: W  - vivid orchid
    (0.60, 0.42, 0.99), // 7: NW - amethyst violet
]

func draw(into ctx: CGContext, size: CGFloat) {
    let s = size
    let cx = s * 0.5
    let cy = s * 0.5

    // Official macOS HIG grid: 824×824 squircle centered on 1024×1024 canvas
    let inset = s * (100.0 / 1024.0)
    let bgRect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bgPath = macOSSquirclePath(in: bgRect)

    // ------- 1. Ambient drop shadow under squircle -------
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.013),
        blur: s * 0.026,
        color: rgba(0, 0, 0, 0.40)
    )
    ctx.addPath(bgPath)
    ctx.setFillColor(rgba(0.05, 0.06, 0.10, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip all interior artwork to the squircle
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    // ------- 2. Deep midnight obsidian-slate studio backdrop -------
    if let bgGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(0.145, 0.160, 0.225, 1.0),
            rgba(0.080, 0.088, 0.132, 1.0),
            rgba(0.044, 0.048, 0.076, 1.0),
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    ) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cx, y: bgRect.maxY),
            end:   CGPoint(x: cx, y: bgRect.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Cool overhead studio dome highlight
    if let domeGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(0.55, 0.72, 1.0, 0.16),
            rgba(0.32, 0.48, 0.92, 0.05),
            rgba(0.0, 0.0, 0.0, 0.0),
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    ) {
        ctx.drawRadialGradient(
            domeGrad,
            startCenter: CGPoint(x: cx, y: bgRect.maxY - s * 0.04), startRadius: 0,
            endCenter: CGPoint(x: cx, y: bgRect.maxY - s * 0.08), endRadius: s * 0.54,
            options: []
        )
    }

    // ------- 3. Atmospheric chromatic halo aura behind the glass disc -------
    let outerR = s * 0.304
    let innerR = s * 0.128
    let discR  = outerR + s * 0.024
    let heroAngle: CGFloat = .pi / 4.0 // 1:30 NE

    // Luminous NE cyan-azure light spill behind the active sector
    let heroCenter = CGPoint(
        x: cx + cos(heroAngle) * (outerR * 0.76),
        y: cy + sin(heroAngle) * (outerR * 0.76)
    )
    if let heroBloom = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(0.14, 0.84, 1.0, 0.58),
            rgba(0.18, 0.48, 1.0, 0.24),
            rgba(0.18, 0.48, 1.0, 0.0),
        ] as CFArray,
        locations: [0.0, 0.46, 1.0]
    ) {
        ctx.drawRadialGradient(
            heroBloom,
            startCenter: heroCenter, startRadius: 0,
            endCenter: heroCenter, endRadius: s * 0.40,
            options: []
        )
    }

    // Subtle opposing orchid-coral prismatic glow on lower-left
    let warmCenter = CGPoint(x: cx - s * 0.18, y: cy - s * 0.16)
    if let warmBloom = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(0.88, 0.36, 0.78, 0.22),
            rgba(0.98, 0.44, 0.38, 0.08),
            rgba(0.0, 0.0, 0.0, 0.0),
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    ) {
        ctx.drawRadialGradient(
            warmBloom,
            startCenter: warmCenter, startRadius: 0,
            endCenter: warmCenter, endRadius: s * 0.34,
            options: []
        )
    }

    // ------- 4. Floating convex Liquid Glass housing disc -------
    let discRect = CGRect(x: cx - discR, y: cy - discR, width: discR * 2, height: discR * 2)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.014),
        blur: s * 0.028,
        color: rgba(0, 0, 0, 0.58)
    )
    ctx.addEllipse(in: discRect)
    ctx.setFillColor(rgba(0.08, 0.09, 0.14, 0.90))
    ctx.fillPath()
    ctx.restoreGState()

    // Frosted convex disc surface
    ctx.saveGState()
    ctx.addEllipse(in: discRect)
    ctx.clip()
    if let discGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(0.28, 0.32, 0.44, 0.68),
            rgba(0.12, 0.138, 0.20, 0.88),
            rgba(0.06, 0.068, 0.105, 0.96),
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    ) {
        ctx.drawLinearGradient(
            discGrad,
            start: CGPoint(x: cx, y: cy + discR),
            end:   CGPoint(x: cx, y: cy - discR),
            options: []
        )
    }
    ctx.restoreGState()

    // ------- 5. Seven resting smoked-glass petals with prismatic jewel rims -------
    let petalCount = 8
    let petalSpan = (2.0 * CGFloat.pi) / CGFloat(petalCount)
    let gap: CGFloat = 0.038
    let litSlot = 1
    let petalCorner = s * 0.013

    for slot in 0..<petalCount where slot != litSlot {
        let centerAngle = (.pi / 2.0) - CGFloat(slot) * petalSpan
        let start = centerAngle - petalSpan / 2.0 + gap
        let end   = centerAngle + petalSpan / 2.0 - gap
        let p = roundedSectorPath(
            cx: cx, cy: cy,
            innerR: innerR + s * 0.010, outerR: outerR,
            startAngle: start, endAngle: end,
            cornerRadius: petalCorner
        )
        let (hr, hg, hb) = petalHues[slot]

        ctx.saveGState()
        ctx.addPath(p)
        ctx.clip()

        let outX = cx + cos(centerAngle) * outerR
        let outY = cy + sin(centerAngle) * outerR
        let inX  = cx + cos(centerAngle) * innerR
        let inY  = cy + sin(centerAngle) * innerR

        // Smoked chromatic glass gradient: richer color near the outer rim, calm glass inward
        if let pGrad = CGGradient(
            colorsSpace: srgb,
            colors: [
                rgba(hr, hg, hb, 0.34),
                rgba(hr * 0.65 + 0.18, hg * 0.65 + 0.20, hb * 0.65 + 0.26, 0.15),
                rgba(1.0, 1.0, 1.0, 0.055),
            ] as CFArray,
            locations: [0.0, 0.42, 1.0]
        ) {
            ctx.drawRadialGradient(
                pGrad,
                startCenter: CGPoint(x: outX, y: outY), startRadius: 0,
                endCenter: CGPoint(x: inX, y: inY), endRadius: outerR * 0.72,
                options: [.drawsAfterEndLocation]
            )
        }

        // Silky luminous chromatic outer lip inside each resting petal
        ctx.setStrokeColor(rgba(hr, hg, hb, 0.72))
        ctx.setLineWidth(max(1.4, s * 0.012))
        ctx.setLineCap(.round)
        ctx.addArc(center: CGPoint(x: cx, y: cy), radius: outerR - s * 0.006,
                   startAngle: start + 0.045, endAngle: end - 0.045, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()

        // Hairline frosted glass bevel
        ctx.addPath(p)
        ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.10))
        ctx.setLineWidth(max(0.55, s / 460))
        ctx.strokePath()
    }

    // ------- 6. Hero active petal (slot 1 — NE 1:30): luminous refracted glass -------
    do {
        let centerAngle = (.pi / 2.0) - CGFloat(litSlot) * petalSpan
        let start = centerAngle - petalSpan / 2.0 + gap * 0.78
        let end   = centerAngle + petalSpan / 2.0 - gap * 0.78
        // Sits harmoniously flush with the outer housing with a subtle pride lift
        let heroOuter = outerR + s * 0.008
        let heroInner = innerR + s * 0.008
        let heroPath = roundedSectorPath(
            cx: cx, cy: cy,
            innerR: heroInner, outerR: heroOuter,
            startAngle: start, endAngle: end,
            cornerRadius: petalCorner * 1.15
        )

        // Luminous electric-cyan glow radiating from the lit petal
        ctx.saveGState()
        ctx.setShadow(
            offset: .zero,
            blur: s * 0.048,
            color: rgba(0.12, 0.84, 1.0, 0.90)
        )
        ctx.addPath(heroPath)
        ctx.setFillColor(rgba(0.16, 0.76, 1.0, 0.96))
        ctx.fillPath()
        ctx.restoreGState()

        // Multi-stop optical cyan → azure → royal cobalt glass fill
        ctx.saveGState()
        ctx.addPath(heroPath)
        ctx.clip()

        let gStart = CGPoint(x: cx + cos(centerAngle + 0.24) * heroOuter,
                             y: cy + sin(centerAngle + 0.24) * heroOuter)
        let gEnd   = CGPoint(x: cx + cos(centerAngle - 0.22) * heroInner,
                             y: cy + sin(centerAngle - 0.22) * heroInner)
        if let litGrad = CGGradient(
            colorsSpace: srgb,
            colors: [
                rgba(0.52, 0.97, 1.00, 1.0), // bright ice-cyan rim
                rgba(0.14, 0.76, 1.00, 1.0), // electric sky
                rgba(0.24, 0.42, 0.98, 1.0), // vibrant cobalt
            ] as CFArray,
            locations: [0.0, 0.48, 1.0]
        ) {
            ctx.drawLinearGradient(litGrad, start: gStart, end: gEnd,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

        // Soft top-edge glass sheen (internal refraction, not a harsh white stroke)
        let sheenCenter = CGPoint(x: cx + cos(centerAngle + 0.06) * heroOuter * 0.98,
                                  y: cy + sin(centerAngle + 0.06) * heroOuter * 0.98)
        if let sheenGrad = CGGradient(
            colorsSpace: srgb,
            colors: [
                rgba(1.0, 1.0, 1.0, 0.60),
                rgba(1.0, 1.0, 1.0, 0.12),
                rgba(1.0, 1.0, 1.0, 0.0),
            ] as CFArray,
            locations: [0.0, 0.34, 1.0]
        ) {
            ctx.drawRadialGradient(
                sheenGrad,
                startCenter: sheenCenter, startRadius: 0,
                endCenter: sheenCenter, endRadius: s * 0.19,
                options: []
            )
        }
        ctx.restoreGState()

        // Delicate translucent edge specular (restrained alpha so it reads as glass)
        ctx.addPath(heroPath)
        ctx.setStrokeColor(rgba(0.86, 0.98, 1.0, 0.52))
        ctx.setLineWidth(max(0.7, s / 360))
        ctx.strokePath()
    }

    // ------- 7. Outer Liquid Glass disc rim + 12-o'clock specular highlight -------
    ctx.saveGState()
    ctx.addEllipse(in: discRect)
    ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.16))
    ctx.setLineWidth(max(0.7, s / 340))
    ctx.strokePath()

    let specPath = CGMutablePath()
    specPath.addArc(center: CGPoint(x: cx, y: cy), radius: discR - s * 0.002,
                    startAngle: .pi * 0.24, endAngle: .pi * 0.76, clockwise: false)
    ctx.addPath(specPath)
    ctx.setLineCap(.round)
    ctx.setLineWidth(max(1.0, s / 160))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    if let specGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(1.0, 1.0, 1.0, 0.0),
            rgba(0.94, 0.98, 1.0, 0.90),
            rgba(1.0, 1.0, 1.0, 0.0),
        ] as CFArray,
        locations: [0.0, 0.5, 1.0]
    ) {
        ctx.drawLinearGradient(
            specGrad,
            start: CGPoint(x: cx - discR * 0.78, y: cy + discR),
            end:   CGPoint(x: cx + discR * 0.78, y: cy + discR),
            options: []
        )
    }
    ctx.restoreGState()

    // ------- 8. Concave center dark-glass hub lens -------
    let hubRect = CGRect(x: cx - innerR, y: cy - innerR, width: innerR * 2, height: innerR * 2)
    ctx.saveGState()
    ctx.addEllipse(in: hubRect)
    ctx.clip()

    if let hubGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(0.025, 0.030, 0.048, 0.98),
            rgba(0.068, 0.080, 0.120, 0.96),
            rgba(0.125, 0.148, 0.215, 0.94),
        ] as CFArray,
        locations: [0.0, 0.54, 1.0]
    ) {
        ctx.drawLinearGradient(
            hubGrad,
            start: CGPoint(x: cx, y: cy + innerR),
            end:   CGPoint(x: cx, y: cy - innerR),
            options: []
        )
    }

    // Soft cyan bounce light on the NE wall of the recessed lens
    let kissPoint = CGPoint(x: cx + cos(heroAngle) * innerR, y: cy + sin(heroAngle) * innerR)
    if let kissGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(0.28, 0.88, 1.0, 0.46),
            rgba(0.20, 0.65, 1.0, 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawRadialGradient(
            kissGrad,
            startCenter: kissPoint, startRadius: 0,
            endCenter: kissPoint, endRadius: innerR * 1.15,
            options: []
        )
    }
    ctx.restoreGState()

    // Hub lip glass stroke
    ctx.addEllipse(in: hubRect)
    ctx.setStrokeColor(rgba(1.0, 1.0, 1.0, 0.24))
    ctx.setLineWidth(max(0.7, s / 320))
    ctx.strokePath()

    // ------- 9. Precision directional core mark (clean white glass + NE pointer) -------
    // Soft ambient cyan core aura inside the hub
    if let coreAura = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(0.36, 0.90, 1.0, 0.50),
            rgba(0.18, 0.64, 1.0, 0.10),
            rgba(0.18, 0.64, 1.0, 0.0),
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    ) {
        ctx.drawRadialGradient(
            coreAura,
            startCenter: CGPoint(x: cx, y: cy), startRadius: 0,
            endCenter: CGPoint(x: cx, y: cy), endRadius: innerR * 0.78,
            options: []
        )
    }

    // Crisp directional chevron floating cleanly off the center orb toward NE
    ctx.saveGState()
    ctx.translateBy(x: cx, y: cy)
    ctx.rotate(by: heroAngle)
    let tipDist = innerR * 0.66
    let baseX   = innerR * 0.36
    let wingY   = innerR * 0.16
    let pointer = CGMutablePath()
    pointer.move(to: CGPoint(x: tipDist, y: 0))
    pointer.addLine(to: CGPoint(x: baseX, y: wingY))
    pointer.addLine(to: CGPoint(x: baseX + innerR * 0.08, y: 0))
    pointer.addLine(to: CGPoint(x: baseX, y: -wingY))
    pointer.closeSubpath()
    ctx.addPath(pointer)
    ctx.setFillColor(rgba(0.62, 0.94, 1.0, 0.95))
    ctx.fillPath()
    ctx.restoreGState()

    // Crisp luminous white-glass center dot (echoes Halo's menu bar mark)
    let dotR = s * 0.028
    let dotRect = CGRect(x: cx - dotR, y: cy - dotR, width: dotR * 2, height: dotR * 2)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.016, color: rgba(0.45, 0.92, 1.0, 0.85))
    ctx.addEllipse(in: dotRect)
    ctx.setFillColor(rgba(0.96, 0.99, 1.0, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // ------- 10. Squircle inner glass bevel -------
    ctx.saveGState()
    let bevelRect = bgRect.insetBy(dx: max(0.5, s / 420), dy: max(0.5, s / 420))
    let bevelPath = macOSSquirclePath(in: bevelRect)
    ctx.addPath(bevelPath)
    ctx.setLineWidth(max(0.8, s / 280))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    if let rimGrad = CGGradient(
        colorsSpace: srgb,
        colors: [
            rgba(1.0, 1.0, 1.0, 0.36),
            rgba(1.0, 1.0, 1.0, 0.11),
            rgba(1.0, 1.0, 1.0, 0.04),
            rgba(1.0, 1.0, 1.0, 0.12),
        ] as CFArray,
        locations: [0.0, 0.28, 0.78, 1.0]
    ) {
        ctx.drawLinearGradient(
            rimGrad,
            start: CGPoint(x: cx, y: bgRect.maxY),
            end:   CGPoint(x: cx, y: bgRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // End squircle clip
    ctx.restoreGState()
}

func renderPNG(size: Int, path: String) throws {
    let s = CGFloat(size)
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 32
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    draw(into: ctx, size: s)
    NSGraphicsContext.restoreGraphicsState()

    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "RenderIcon", code: 1)
    }
    let url = URL(fileURLWithPath: path)
    try data.write(to: url)
}

let fm = FileManager.default
try? fm.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
for (name, px) in sizes {
    let out = "\(outputDir)/\(name)"
    try renderPNG(size: px, path: out)
    print("wrote \(out) (\(px)px)")
}
print("done.")
