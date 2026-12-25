import SwiftUI
import HaloCore

/// A single painted surface behind the interactive slots. Paint from the
/// outside in, so the shorter, upright petals occlude the longer ones.
struct StudioBotanicalWheel: View {
    let artwork: StudioArtwork
    let layout: RadialRingLayout
    let slots: [HaloSlot]

    var body: some View {
        Canvas { context, size in
            PerfSignpost.measure("Studio.botanicalWheel") {
                context.translateBy(x: size.width / 2, y: size.height / 2)
                let hub = layout.deadzoneRadius
                let opening = CGRect(x: -hub, y: -hub, width: 2 * hub, height: 2 * hub)
                context.clip(to: Path(ellipseIn: opening), options: .inverse)
                for slot in slots.reversed() {
                    guard let ring = layout.ring(forSlot: slot.id) else { continue }
                    let theme = artwork.theme
                    let style = slot.app.flatMap { theme.petals[$0.bundleID] }
                    let sector = StudioSector(slot: slot.id, ring: ring, layout: layout,
                                              theme: theme, length: style?.length ?? 1)
                    let blade = StudioBladeGeometry(sector: sector, radius: layout.discDiameter / 2)
                    let color = Color(studioHex: style?.color ?? theme.color)
                    draw(blade, in: context, color: color, ring: ring, iconScale: style?.iconScale ?? 1)
                }
            }
        }
        .frame(width: layout.discDiameter, height: layout.discDiameter)
        .opacity(artwork.theme.opacity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ blade: StudioBladeGeometry, in context: GraphicsContext,
                      color: Color, ring: RadialRing, iconScale: Double) {
        let outline = blade.outline(underlapping: true)
        let isPetal = blade.sector.shape == .petal
        var local = context
        local.rotate(by: .radians(blade.angle))

        // Broad contact shading where the front layer lifts off the layer below.
        // Offsets are in screen space, independent of the blade's orientation.
        var shadow = context
        shadow.translateBy(x: 1.5, y: 2.5)
        shadow.rotate(by: .radians(blade.angle))
        let shade = isPetal ? Color(studioHex: "#53112F") : Color(studioHex: "#002B23")
        shadow.addFilter(.shadow(color: shade.opacity(0.62), radius: 3.2, options: .shadowOnly))
        if isPetal {
            shadow.fill(outline, with: .color(.black))
        } else {
            shadow.stroke(blade.margin(underlapping: true), with: .color(.black), lineWidth: 5)
        }
        local.fill(outline, with: .color(color))
        if let texture = artwork.texture {
            var textured = local
            textured.clip(to: outline)
            textured.rotate(by: .radians(-blade.angle))
            let diameter = layout.discDiameter
            let size = CGSize(width: texture.width, height: texture.height)
            let rect = StudioGeometry.crop(image: size, in: CGSize(width: diameter, height: diameter), x: 0.5, y: 0.5)
            textured.opacity = 0.72
            textured.draw(Image(decorative: texture, scale: 1), in: rect.offsetBy(dx: -blade.radius, dy: -blade.radius))
        }
        // Project the same upper-left light onto each blade's tangent and axis.
        let incidence = blade.angle + .pi / 4
        let facing = cos(incidence)
        let across = -sin(incidence)
        local.clip(to: outline)
        if isPetal {
            drawPetal(blade, outline: outline, in: local, facing: facing, across: across)
        } else {
            drawLeaf(blade, outline: outline, in: local, facing: facing, across: across)
            drawDew(blade, in: context, ring: ring, iconScale: iconScale)
        }
    }

    private func drawPetal(_ blade: StudioBladeGeometry, outline: Path, in context: GraphicsContext,
                           facing: Double, across: Double) {
        let tip = blade.tip
        let root = Color(studioHex: "#731239")
        let light = Color(studioHex: "#FFF5E9")
        let gradient = Gradient(stops: [
            .init(color: root.opacity(0.68), location: 0),
            .init(color: root.opacity(0.24), location: 0.32),
            .init(color: .clear, location: 0.56),
            .init(color: light.opacity(0.60 + 0.18 * facing), location: 1)
        ])
        context.fill(outline, with: .radialGradient(gradient, center: .zero,
                                                    startRadius: blade.base * 0.78, endRadius: tip))
        let radius = blade.sector.iconRadius * blade.radius
        let fold = Gradient(stops: [
            .init(color: root.opacity(0.28), location: 0),
            .init(color: light.opacity(0.25 - 0.20 * across), location: 0.22),
            .init(color: root.opacity(0.13), location: 0.53),
            .init(color: light.opacity(0.21 + 0.17 * across), location: 0.80),
            .init(color: root.opacity(0.24), location: 1)
        ])
        context.fill(outline, with: .linearGradient(fold, startPoint: blade.point(-1, at: radius),
                                                    endPoint: blade.point(1, at: radius)))
        let silk = Gradient(colors: [root.opacity(0.32), root.opacity(0.14), .clear])
        for index in -6...6 {
            let strand = blade.filament(side: Double(index) / 6)
            let width: CGFloat = index.isMultiple(of: 3) ? 0.82 : 0.38
            context.stroke(strand, with: .linearGradient(silk, startPoint: CGPoint(x: 0, y: -blade.base),
                                                         endPoint: CGPoint(x: 0, y: -tip)), lineWidth: width)
        }
        context.stroke(outline, with: .color(light.opacity(0.44 + facing * 0.20)), lineWidth: 1.2)
    }

    private func drawLeaf(_ blade: StudioBladeGeometry, outline: Path, in context: GraphicsContext,
                          facing: Double, across: Double) {
        let jade = Color(studioHex: "#00352D")
        let sun = Color(studioHex: "#E0F9A4")
        let gradient = Gradient(stops: [
            .init(color: jade.opacity(0.80), location: 0),
            .init(color: jade.opacity(0.28 - facing * 0.15), location: 0.63),
            .init(color: .clear, location: 0.92),
            .init(color: sun.opacity(0.17 + facing * 0.14), location: 1)
        ])
        context.fill(outline, with: .radialGradient(gradient, center: .zero, startRadius: 0, endRadius: blade.tip))
        let folds = Gradient(colors: [jade.opacity(0.25), sun.opacity(0.14 - 0.11 * across),
                                      jade.opacity(0.18), .clear, sun.opacity(0.11 + 0.09 * across),
                                      jade.opacity(0.12), sun.opacity(0.04), jade.opacity(0.25)])
        context.fill(outline, with: .linearGradient(folds, startPoint: blade.point(-1, at: blade.tip),
                                                    endPoint: blade.point(1, at: blade.tip)))
        let veins = blade.veins()
        let veinLight = Gradient(colors: [sun.opacity(0.62), sun.opacity(0.28), sun.opacity(0.11)])
        context.stroke(veins.primary, with: .radialGradient(veinLight, center: .zero, startRadius: 0,
                                                          endRadius: blade.tip), lineWidth: 1.05)
        context.stroke(veins.branches, with: .color(sun.opacity(0.24)), lineWidth: 0.55)
        context.stroke(blade.margin(underlapping: true), with: .color(sun.opacity(0.48 + 0.18 * facing)), lineWidth: 1.6)
    }

    private func drawDew(_ blade: StudioBladeGeometry, in context: GraphicsContext,
                         ring: RadialRing, iconScale: Double) {
        let hint = layout.isMultiRing ? ring.outerRadius - 6 : max(layout.visibleOuterRadius - 10, ring.iconRadius + ring.iconSize / 2 + 10)
        let drops = StudioGeometry.leafDewdrops(
            sectorIndex: blade.sector.index, sectorCount: ring.count, wheelRadius: blade.radius,
            iconRadius: ring.iconRadius, iconSize: ring.iconSize * iconScale, hintRadius: hint,
            length: blade.sector.length, innerRadius: blade.base, outerRadius: ring.outerRadius
        )
        for drop in drops {
            let center = drop.center.applying(CGAffineTransform(rotationAngle: blade.angle))
            let r = drop.radius
            let rect = CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
            let shadow = Path(ellipseIn: rect.offsetBy(dx: r * 0.22, dy: r * 0.32))
            context.fill(shadow, with: .color(.black.opacity(0.28)))
            let bead = Path(ellipseIn: rect)
            let refraction = Gradient(colors: [.white.opacity(0.92), .white.opacity(0.38),
                                               .clear, .black.opacity(0.26)])
            let focus = CGPoint(x: center.x + r * 0.48, y: center.y + r * 0.48)
            context.fill(bead, with: .radialGradient(refraction, center: focus, startRadius: 0, endRadius: r * 1.5))
            context.stroke(bead, with: .color(.white.opacity(0.44)), lineWidth: 0.5)
            let glint = CGRect(x: center.x - 0.60 * r, y: center.y - 0.65 * r, width: r * 0.56, height: r * 0.48)
            context.fill(Path(ellipseIn: glint), with: .color(.white.opacity(0.96)))
        }
    }
}
