import SwiftUI
import HaloCore

/// Decoded off the summon path. The value is also frozen for each practice run.
public struct StudioArtwork: Sendable {
    public var theme: StudioTheme
    public var image: CGImage?
    public var texture: CGImage?

    public init(theme: StudioTheme = .init(), image: CGImage? = nil, texture: CGImage? = nil) {
        self.theme = theme
        self.image = image
        self.texture = texture
    }
}

public extension Color {
    init(studioHex hex: String) {
        let rgb = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

struct StudioSectorFill: View {
    let sector: StudioSector
    let artwork: StudioArtwork
    let color: Color
    var discDiameter: CGFloat = HaloUI.Geometry.haloDiameter
    var innerRadius: CGFloat = 0
    var outerRadius: CGFloat? = nil
    var iconRadius: CGFloat = HaloUI.Geometry.iconRadius
    var iconSize: CGFloat = HaloUI.Geometry.iconSize

    private var effectiveOuterRadius: CGFloat {
        outerRadius ?? (discDiameter / 2)
    }

    var body: some View {
        let radius = discDiameter / 2
        ZStack {
            baseFill(radius: radius)

            if let texture = artwork.texture {
                Image(decorative: texture, scale: 1).resizable().scaledToFill()
                    .frame(width: discDiameter, height: discDiameter)
                    .clipShape(sector).opacity(0.72)
            }

            lightingOverlay(radius: radius)

            if sector.shape == .leaf {
                leafDetailOverlay
            } else if sector.shape == .petal {
                petalDetailOverlay
            } else if sector.shape == .bubble {
                bubbleSpecularOverlay
            }

            sector.stroke(rimGradient, lineWidth: sector.shape == .leaf ? 0.95 : 0.8)
        }
        .mask {
            if sector.shape == .glass || sector.shape == .classic {
                // Match `wheelBackground`'s soft-edge fade so `.glass` and textured
                // `.classic` never extend visually past the feathered glass disc.
                Circle()
                    .fill(
                        RadialGradient(
                            stops: [
                                .init(color: .black, location: 0.0),
                                .init(color: .black, location: HaloUI.Geometry.softEdgeStart),
                                .init(color: .clear, location: 1.0),
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: radius
                        )
                    )
            } else {
                Rectangle()
            }
        }
        .opacity(artwork.theme.opacity)
    }

    @ViewBuilder
    private func baseFill(radius: CGFloat) -> some View {
        let gradStart: CGFloat = innerRadius > 0 ? innerRadius : 0
        let gradEnd: CGFloat = innerRadius > 0 ? effectiveOuterRadius : radius
        switch sector.shape {
        case .petal:
            // Soft backlit translucency: luminous blush-white core fading through
            // pure petal tint to an airy silk edge.
            sector.fill(
                RadialGradient(
                    stops: [
                        .init(color: .white.opacity(0.62), location: 0.0),
                        .init(color: color.opacity(0.76), location: 0.34),
                        .init(color: color.opacity(0.92), location: 0.82),
                        .init(color: color.opacity(0.78), location: 1.0),
                    ],
                    center: .center,
                    startRadius: gradStart,
                    endRadius: gradEnd
                )
            )
        case .leaf:
            // Botanical lotus leaf depth: deeper jade at the stem hub, richer leaf
            // body through mid-blade, and sunlit margin at the rim.
            sector.fill(
                RadialGradient(
                    stops: [
                        .init(color: color.opacity(0.45), location: 0.0),
                        .init(color: color.opacity(0.88), location: 0.36),
                        .init(color: color, location: 0.86),
                        .init(color: Color(studioHex: "#D9F4A7").opacity(0.82), location: 1.0),
                    ],
                    center: .center,
                    startRadius: gradStart,
                    endRadius: gradEnd
                )
            )
        case .bubble:
            sector.fill(
                RadialGradient(
                    stops: [
                        .init(color: .white.opacity(0.32), location: 0.0),
                        .init(color: color.opacity(0.62), location: 0.52),
                        .init(color: color.opacity(0.88), location: 1.0),
                    ],
                    center: .center,
                    startRadius: gradStart,
                    endRadius: gradEnd
                )
            )
        default:
            sector.fill(
                RadialGradient(
                    colors: [color.opacity(0.32), color.opacity(0.92), color.opacity(0.82)],
                    center: .center,
                    startRadius: gradStart,
                    endRadius: gradEnd
                )
            )
        }
    }

    @ViewBuilder
    private func lightingOverlay(radius: CGFloat) -> some View {
        switch sector.shape {
        case .petal:
            // Keep petals luminous without heavy gray shadows.
            sector.fill(
                LinearGradient(
                    colors: [.white.opacity(0.36), .white.opacity(0.06), .black.opacity(0.09)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        case .leaf:
            sector.fill(
                LinearGradient(
                    colors: [.white.opacity(0.20), .clear, Color(studioHex: "#06211B").opacity(0.30)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        default:
            sector.fill(
                LinearGradient(
                    colors: [.white.opacity(0.26), .clear, .black.opacity(0.22)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
    }

    private var rimGradient: LinearGradient {
        switch sector.shape {
        case .leaf:
            LinearGradient(
                colors: [Color(studioHex: "#DFF7B5").opacity(0.58), .white.opacity(0.14)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .petal:
            LinearGradient(
                colors: [.white.opacity(0.72), .white.opacity(0.22)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        default:
            LinearGradient(
                colors: [.white.opacity(0.60), .white.opacity(0.14)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var leafDetailOverlay: some View {
        let localInner = innerRadius
        let localOuter = outerRadius
        let localIconRadius = iconRadius
        let localIconSize = iconSize
        let hintRadius: CGFloat
        if localInner > 0 {
            let outerBandHint = effectiveOuterRadius - 6
            let iconOuterHint = localIconRadius + localIconSize / 2 + 6
            hintRadius = min(outerBandHint, max(iconOuterHint, outerBandHint - 2))
        } else {
            hintRadius = max(
                HaloUI.Geometry.visibleOuterRadius - 10,
                localIconRadius + localIconSize / 2 + 10
            )
        }
        return Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            let halfAngle = Double.pi / Double(max(1, sector.count))
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .degrees(360 * Double(sector.index) / Double(max(1, sector.count))))

            let veinTint = Color(studioHex: "#D8F9A6")
            if localInner > 0 {
                let rOut = localOuter ?? radius
                let band = max(1, rOut - localInner)
                let effOuter = min(rOut, localInner + band * CGFloat(max(0, sector.length)))
                let veinStart = max(localInner + 4, radius * 0.24)
                let lateralStart = max(localInner + 3, radius * 0.22)
                let veinEnd = max(veinStart + 2, effOuter * 0.96)
                let lateralEnd = max(lateralStart + 2, min(rOut, effOuter * 0.97))

                var midrib = Path()
                midrib.move(to: CGPoint(x: 0, y: -veinStart))
                midrib.addLine(to: CGPoint(x: 0, y: -veinEnd))
                context.stroke(midrib, with: .color(veinTint.opacity(0.18)), lineWidth: 1.0)

                for branch in [-3, -2, -1, 1, 2, 3] {
                    let frac = Double(branch) / 3.4
                    let angle = halfAngle * frac * 0.88
                    let end = CGPoint(x: CGFloat(sin(angle)) * lateralEnd,
                                      y: -CGFloat(cos(angle)) * lateralEnd)
                    let ctrl = CGPoint(
                        x: end.x * 0.36,
                        y: -lateralStart + (end.y + lateralStart) * 0.56
                    )
                    var vein = Path()
                    vein.move(to: CGPoint(x: 0, y: -lateralStart))
                    vein.addQuadCurve(to: end, control: ctrl)
                    let weight: CGFloat = abs(branch) == 1 ? 0.75 : 0.55
                    let alpha = abs(branch) == 1 ? 0.14 : 0.09
                    context.stroke(vein, with: .color(veinTint.opacity(alpha)), lineWidth: weight)
                }
            } else {
                let effRadius = radius * CGFloat(sector.length)
                // Delicate curved primary midrib and natural lateral veins.
                var midrib = Path()
                midrib.move(to: CGPoint(x: 0, y: -radius * 0.24))
                midrib.addLine(to: CGPoint(x: 0, y: -effRadius * 0.96))
                context.stroke(midrib, with: .color(veinTint.opacity(0.18)), lineWidth: 1.0)

                for branch in [-3, -2, -1, 1, 2, 3] {
                    let frac = Double(branch) / 3.4
                    let angle = halfAngle * frac * 0.88
                    let end = CGPoint(x: CGFloat(sin(angle)) * effRadius * 0.97,
                                      y: -CGFloat(cos(angle)) * effRadius * 0.97)
                    let ctrl = CGPoint(x: end.x * 0.36, y: end.y * 0.64)
                    var vein = Path()
                    vein.move(to: CGPoint(x: 0, y: -radius * 0.22))
                    vein.addQuadCurve(to: end, control: ctrl)
                    let weight: CGFloat = abs(branch) == 1 ? 0.75 : 0.55
                    let alpha = abs(branch) == 1 ? 0.14 : 0.09
                    context.stroke(vein, with: .color(veinTint.opacity(alpha)), lineWidth: weight)
                }
            }

            // Flank-only dewdrops guaranteed clear of center icon and outer digit hint.
            let drops = StudioGeometry.leafDewdrops(
                sectorIndex: sector.index,
                sectorCount: sector.count,
                wheelRadius: radius,
                iconRadius: localIconRadius,
                iconSize: localIconSize,
                hintRadius: hintRadius,
                length: sector.length,
                innerRadius: localInner,
                outerRadius: localOuter
            )
            for drop in drops {
                let r = drop.radius
                let rect = CGRect(x: drop.center.x - r, y: drop.center.y - r, width: r * 2, height: r * 2)
                let shadowRect = rect.offsetBy(dx: r * 0.16, dy: r * 0.24)
                context.fill(Path(ellipseIn: shadowRect), with: .color(Color(studioHex: "#031C14").opacity(0.32)))
                context.fill(
                    Path(ellipseIn: rect),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: .white.opacity(0.88), location: 0.0),
                            .init(color: .white.opacity(0.18), location: 0.30),
                            .init(color: Color(studioHex: "#093326").opacity(0.28), location: 0.72),
                            .init(color: Color(studioHex: "#E3FFF6").opacity(0.52), location: 0.96),
                        ]),
                        center: CGPoint(x: drop.center.x - r * 0.30, y: drop.center.y - r * 0.34),
                        startRadius: 0,
                        endRadius: r * 1.15
                    )
                )
            }
        }
        .clipShape(sector)
    }

    private var petalDetailOverlay: some View {
        let localInner = innerRadius
        let localOuter = outerRadius
        return Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            let halfAngle = Double.pi / Double(max(1, sector.count))
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .degrees(360 * Double(sector.index) / Double(max(1, sector.count))))

            if localInner > 0 {
                let rOut = localOuter ?? radius
                let band = max(1, rOut - localInner)
                let effOuter = min(rOut, localInner + band * CGFloat(max(0, sector.length)))
                let effBand = max(1, effOuter - localInner)
                let sheenCenterY = -(localInner + effBand * 0.58)
                let sheenHeight = effBand * 0.74
                let sheenWidth = min(effBand * 0.96, effOuter * CGFloat(sin(min(.pi / 2, halfAngle))) * 1.5)
                let glowRect = CGRect(
                    x: -sheenWidth / 2,
                    y: sheenCenterY - sheenHeight / 2,
                    width: sheenWidth,
                    height: sheenHeight
                )
                context.fill(
                    Path(ellipseIn: glowRect),
                    with: .radialGradient(
                        Gradient(colors: [.white.opacity(0.26), .white.opacity(0.05), .clear]),
                        center: CGPoint(x: 0, y: sheenCenterY),
                        startRadius: 0,
                        endRadius: max(sheenWidth, sheenHeight) * 0.55
                    )
                )

                let creaseStart = max(localInner + 4, radius * 0.24)
                let creaseEnd = max(creaseStart + 2, min(rOut, effOuter * 0.96))
                let creaseMid = (creaseStart + creaseEnd) * 0.52
                for side in [-1.0, 1.0] {
                    var crease = Path()
                    crease.move(to: CGPoint(x: 0, y: -creaseStart))
                    let tipAngle = halfAngle * 0.34 * side
                    crease.addQuadCurve(
                        to: CGPoint(x: CGFloat(sin(tipAngle)) * creaseEnd,
                                    y: -CGFloat(cos(tipAngle)) * creaseEnd),
                        control: CGPoint(x: CGFloat(sin(tipAngle * 0.45)) * creaseMid,
                                         y: -creaseMid)
                    )
                    context.stroke(crease, with: .color(.white.opacity(0.14)), lineWidth: 0.7)
                }
            } else {
                let effRadius = radius * CGFloat(sector.length)
                // Soft backlit translucent sheen and faint longitudinal silk creases.
                let glowRect = CGRect(x: -effRadius * 0.42, y: -effRadius * 0.94,
                                      width: effRadius * 0.84, height: effRadius * 0.68)
                context.fill(
                    Path(ellipseIn: glowRect),
                    with: .radialGradient(
                        Gradient(colors: [.white.opacity(0.26), .white.opacity(0.05), .clear]),
                        center: CGPoint(x: 0, y: -effRadius * 0.66),
                        startRadius: 0,
                        endRadius: effRadius * 0.46
                    )
                )
                for side in [-1.0, 1.0] {
                    var crease = Path()
                    crease.move(to: CGPoint(x: 0, y: -radius * 0.28))
                    let tipAngle = halfAngle * 0.34 * side
                    crease.addQuadCurve(
                        to: CGPoint(x: CGFloat(sin(tipAngle)) * effRadius * 0.90,
                                    y: -CGFloat(cos(tipAngle)) * effRadius * 0.90),
                        control: CGPoint(x: CGFloat(sin(tipAngle * 0.45)) * effRadius * 0.56,
                                         y: -effRadius * 0.58)
                    )
                    context.stroke(crease, with: .color(.white.opacity(0.14)), lineWidth: 0.7)
                }
            }
        }
        .clipShape(sector)
    }

    private var bubbleSpecularOverlay: some View {
        Canvas { context, size in
            let bubble = sector.bubbleGeometry(in: CGRect(origin: .zero, size: size))
            let cx = bubble.center.x
            let cy = bubble.center.y
            let r = bubble.radius
            guard r > 0 else { return }
            let highlight = CGRect(x: cx - r * 0.58, y: cy - r * 0.64, width: r * 0.68, height: r * 0.42)
            context.fill(
                Path(ellipseIn: highlight),
                with: .radialGradient(
                    Gradient(colors: [.white.opacity(0.55), .clear]),
                    center: CGPoint(x: highlight.midX, y: highlight.midY),
                    startRadius: 0,
                    endRadius: r * 0.42
                )
            )
        }
        .clipShape(sector)
    }
}

struct StudioMount: View {
    let mount: StudioTheme.Mount
    var iconSize: CGFloat = HaloUI.Geometry.iconSize

    var body: some View {
        if mount != .none {
            let tileCornerRadius = max(5, round(iconSize * 0.24))
            let shape = RoundedRectangle(cornerRadius: mount == .drop ? 100 : tileCornerRadius, style: .continuous)
            shape.fill(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.08)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(.white.opacity(0.52), lineWidth: 0.7))
        }
    }
}
