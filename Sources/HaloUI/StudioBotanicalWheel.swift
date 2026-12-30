import SwiftUI
import HaloCore

/// A single painted surface behind the interactive slots. Paint from the
/// outside in, so the shorter, upright petals occlude the longer ones.
struct StudioBotanicalWheel: View, Equatable {
    private struct SlotKey: Equatable, Sendable {
        let id: Int
        let bundleID: String?
    }

    let artwork: StudioArtwork
    let layout: RadialRingLayout
    let reduceTransparency: Bool
    private let slotKeys: [SlotKey]

    private static let petalShadeColor = Color(studioHex: "#53112F")
    private static let leafShadeColor  = Color(studioHex: "#002B23")
    private static let petalRootColor  = Color(studioHex: "#731239")
    private static let petalLightColor = Color(studioHex: "#FFF5E9")
    private static let leafJadeColor   = Color(studioHex: "#00352D")
    private static let leafSunColor    = Color(studioHex: "#E0F9A4")

    init(
        artwork: StudioArtwork,
        layout: RadialRingLayout,
        slots: [HaloSlot],
        reduceTransparency: Bool = false
    ) {
        self.artwork = artwork
        self.layout = layout
        self.reduceTransparency = reduceTransparency
        self.slotKeys = slots.map { SlotKey(id: $0.id, bundleID: $0.app?.bundleID) }
    }

    nonisolated static func == (lhs: StudioBotanicalWheel, rhs: StudioBotanicalWheel) -> Bool {
        lhs.artwork.theme == rhs.artwork.theme
            && lhs.artwork.texture === rhs.artwork.texture
            && lhs.layout == rhs.layout
            && lhs.reduceTransparency == rhs.reduceTransparency
            && lhs.slotKeys == rhs.slotKeys
    }

    nonisolated internal static func effectiveOpacity(
        themeOpacity: Double,
        reduceTransparency: Bool
    ) -> Double {
        let safe = themeOpacity.isFinite ? min(max(themeOpacity, 0), 1) : 1
        return reduceTransparency ? max(0.96, safe) : safe
    }

    private var safeDiscDiameter: CGFloat {
        (layout.discDiameter.isFinite && layout.discDiameter > 0) ? layout.discDiameter : 0
    }

    var body: some View {
        let discDiameter = safeDiscDiameter
        Canvas { context, size in
            guard discDiameter > 0,
                  size.width.isFinite, size.height.isFinite,
                  size.width > 0, size.height > 0 else { return }
            PerfSignpost.measure("Studio.botanicalWheel") {
                context.translateBy(x: size.width / 2, y: size.height / 2)
                let hub = layout.deadzoneRadius
                if hub.isFinite, hub > 0 {
                    let opening = CGRect(x: -hub, y: -hub, width: 2 * hub, height: 2 * hub)
                    if opening.origin.x.isFinite, opening.size.width.isFinite {
                        context.clip(to: Path(ellipseIn: opening), options: .inverse)
                    }
                }
                let discRadius = discDiameter / 2
                let resolvedTexture: (image: GraphicsContext.ResolvedImage, rect: CGRect)? = {
                    guard let texture = artwork.texture else { return nil }
                    let imageSize = CGSize(width: texture.width, height: texture.height)
                    let rect = StudioGeometry.crop(
                        image: imageSize,
                        in: CGSize(width: discDiameter, height: discDiameter),
                        x: 0.5,
                        y: 0.5
                    )
                    let offsetRect = rect.offsetBy(dx: -discRadius, dy: -discRadius)
                    guard rect.width > 0, rect.height > 0,
                          offsetRect.origin.x.isFinite, offsetRect.origin.y.isFinite,
                          offsetRect.size.width.isFinite, offsetRect.size.height.isFinite else {
                        return nil
                    }
                    return (context.resolve(Image(decorative: texture, scale: 1)), offsetRect)
                }()
                let theme = artwork.theme
                for slot in slotKeys.reversed() {
                    guard let ring = layout.ring(forSlot: slot.id) else { continue }
                    let style = slot.bundleID.flatMap { theme.petal(for: $0) }
                    let rawLength = style?.length ?? 1
                    let safeLength = (rawLength.isFinite && rawLength > 0) ? rawLength : 1
                    let rawIconScale = style?.iconScale ?? 1
                    let safeIconScale = (rawIconScale.isFinite && rawIconScale > 0) ? rawIconScale : 1
                    let sector = StudioSector(slot: slot.id, ring: ring, layout: layout,
                                              theme: theme, length: safeLength)
                    let blade = StudioBladeGeometry(sector: sector, radius: discRadius)
                    let color = Color(studioHex: style?.color ?? theme.color)
                    draw(blade, in: context, color: color, ring: ring, iconScale: safeIconScale,
                         resolvedTexture: resolvedTexture)
                }
            }
        }
        .frame(width: discDiameter, height: discDiameter)
        .opacity(Self.effectiveOpacity(themeOpacity: artwork.theme.opacity, reduceTransparency: reduceTransparency))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ blade: StudioBladeGeometry, in context: GraphicsContext,
                      color: Color, ring: RadialRing, iconScale: Double,
                      resolvedTexture: (image: GraphicsContext.ResolvedImage, rect: CGRect)?) {
        let outline = blade.outline(underlapping: true)
        guard !outline.isEmpty, blade.angle.isFinite, blade.radius.isFinite, blade.radius > 0 else {
            return
        }
        let isPetal = blade.sector.shape == .petal
        var local = context
        local.rotate(by: .radians(blade.angle))

        // Broad contact shading where the front layer lifts off the layer below.
        // Offsets are in screen space, independent of the blade's orientation.
        var shadow = context
        shadow.translateBy(x: 1.5, y: 2.5)
        shadow.rotate(by: .radians(blade.angle))
        let shade = isPetal ? Self.petalShadeColor : Self.leafShadeColor
        shadow.addFilter(.shadow(color: shade.opacity(0.62), radius: 3.2, options: .shadowOnly))
        if isPetal {
            shadow.fill(outline, with: .color(.black))
        } else {
            shadow.stroke(blade.margin(underlapping: true), with: .color(.black), lineWidth: 5)
        }
        local.fill(outline, with: .color(color))
        if let resolvedTexture {
            var textured = local
            textured.clip(to: outline)
            textured.rotate(by: .radians(-blade.angle))
            textured.opacity = 0.72
            textured.draw(resolvedTexture.image, in: resolvedTexture.rect)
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
        let base = blade.base
        guard tip.isFinite, tip > 0, base.isFinite, base >= 0 else { return }
        let startRadius = min(max(0, base * 0.78), tip)
        let root = Self.petalRootColor
        let light = Self.petalLightColor
        let gradient = Gradient(stops: [
            .init(color: root.opacity(0.68), location: 0),
            .init(color: root.opacity(0.24), location: 0.32),
            .init(color: .clear, location: 0.56),
            .init(color: light.opacity(0.60 + 0.18 * facing), location: 1)
        ])
        context.fill(outline, with: .radialGradient(gradient, center: .zero,
                                                    startRadius: startRadius, endRadius: tip))
        let radius = blade.sector.iconRadius * blade.radius
        if radius.isFinite, radius > 0 {
            let fold = Gradient(stops: [
                .init(color: root.opacity(0.28), location: 0),
                .init(color: light.opacity(0.25 - 0.20 * across), location: 0.22),
                .init(color: root.opacity(0.13), location: 0.53),
                .init(color: light.opacity(0.21 + 0.17 * across), location: 0.80),
                .init(color: root.opacity(0.24), location: 1)
            ])
            let span = blade.foldSpanPoints(at: radius)
            context.fill(outline, with: .linearGradient(fold, startPoint: span.start,
                                                        endPoint: span.end))
        }
        let silk = Gradient(colors: [root.opacity(0.32), root.opacity(0.14), .clear])
        for index in -6...6 {
            let strand = blade.filament(side: Double(index) / 6)
            let width: CGFloat = index.isMultiple(of: 3) ? 0.82 : 0.38
            context.stroke(strand, with: .linearGradient(silk, startPoint: CGPoint(x: 0, y: -base),
                                                         endPoint: CGPoint(x: 0, y: -tip)), lineWidth: width)
        }
        context.stroke(outline, with: .color(light.opacity(0.44 + facing * 0.20)), lineWidth: 1.2)
    }

    private func drawLeaf(_ blade: StudioBladeGeometry, outline: Path, in context: GraphicsContext,
                          facing: Double, across: Double) {
        let tip = blade.tip
        let base = blade.base
        guard tip.isFinite, tip > 0, base.isFinite, base >= 0 else { return }
        let startRadius = blade.leafGradientStartRadius
        let jade = Self.leafJadeColor
        let sun = Self.leafSunColor
        let gradient = Gradient(stops: [
            .init(color: jade.opacity(0.80), location: 0),
            .init(color: jade.opacity(0.28 - facing * 0.15), location: 0.63),
            .init(color: .clear, location: 0.92),
            .init(color: sun.opacity(0.17 + facing * 0.14), location: 1)
        ])
        context.fill(outline, with: .radialGradient(gradient, center: .zero,
                                                    startRadius: startRadius, endRadius: tip))
        let folds = Gradient(colors: [jade.opacity(0.25), sun.opacity(0.14 - 0.11 * across),
                                      jade.opacity(0.18), .clear, sun.opacity(0.11 + 0.09 * across),
                                      jade.opacity(0.12), sun.opacity(0.04), jade.opacity(0.25)])
        let span = blade.foldSpanPoints(at: tip)
        context.fill(outline, with: .linearGradient(folds, startPoint: span.start,
                                                    endPoint: span.end))
        let veins = blade.veins()
        let veinLight = Gradient(colors: [sun.opacity(0.62), sun.opacity(0.28), sun.opacity(0.11)])
        context.stroke(veins.primary, with: .radialGradient(veinLight, center: .zero,
                                                            startRadius: startRadius,
                                                            endRadius: tip), lineWidth: 1.05)
        context.stroke(veins.branches, with: .color(sun.opacity(0.24)), lineWidth: 0.55)
        context.stroke(blade.margin(underlapping: true), with: .color(sun.opacity(0.48 + 0.18 * facing)), lineWidth: 1.6)
    }

    private func drawDew(_ blade: StudioBladeGeometry, in context: GraphicsContext,
                         ring: RadialRing, iconScale: Double) {
        let hint = layout.isMultiRing ? ring.outerRadius - 6 : max(layout.visibleOuterRadius - 10, ring.iconRadius + ring.iconSize / 2 + 10)
        guard hint.isFinite, blade.angle.isFinite, blade.radius.isFinite, blade.radius > 0 else { return }
        let drops = StudioGeometry.leafDewdrops(
            sectorIndex: blade.sector.index, sectorCount: ring.count, wheelRadius: blade.radius,
            iconRadius: ring.iconRadius, iconSize: ring.iconSize * iconScale, hintRadius: hint,
            length: blade.sector.length, innerRadius: blade.base, outerRadius: ring.outerRadius
        )
        for drop in drops {
            let r = drop.radius
            guard r.isFinite, r > 0,
                  drop.center.x.isFinite, drop.center.y.isFinite else { continue }
            let center = drop.center.applying(CGAffineTransform(rotationAngle: blade.angle))
            let endRadius = r * 1.5
            let rect = CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
            guard center.x.isFinite, center.y.isFinite,
                  endRadius.isFinite, endRadius > 0,
                  rect.origin.x.isFinite, rect.origin.y.isFinite,
                  rect.size.width.isFinite, rect.size.height.isFinite else { continue }
            let shadow = Path(ellipseIn: rect.offsetBy(dx: r * 0.22, dy: r * 0.32))
            context.fill(shadow, with: .color(.black.opacity(0.28)))
            let bead = Path(ellipseIn: rect)
            let refraction = Gradient(colors: [.white.opacity(0.92), .white.opacity(0.38),
                                               .clear, .black.opacity(0.26)])
            let focus = CGPoint(x: center.x + r * 0.48, y: center.y + r * 0.48)
            context.fill(bead, with: .radialGradient(refraction, center: focus, startRadius: 0, endRadius: endRadius))
            context.stroke(bead, with: .color(.white.opacity(0.44)), lineWidth: 0.5)
            let glint = CGRect(x: center.x - 0.60 * r, y: center.y - 0.65 * r, width: r * 0.56, height: r * 0.48)
            context.fill(Path(ellipseIn: glint), with: .color(.white.opacity(0.96)))
        }
    }
}
