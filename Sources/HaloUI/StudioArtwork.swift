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

    var body: some View {
        let radius = HaloUI.Geometry.haloDiameter / 2
        ZStack {
            baseFill(radius: radius)

            if let texture = artwork.texture {
                Image(decorative: texture, scale: 1).resizable().scaledToFill()
                    .frame(width: HaloUI.Geometry.haloDiameter, height: HaloUI.Geometry.haloDiameter)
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
                    startRadius: 0,
                    endRadius: radius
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
                    startRadius: 0,
                    endRadius: radius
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
                    startRadius: 0,
                    endRadius: radius
                )
            )
        default:
            sector.fill(
                RadialGradient(
                    colors: [color.opacity(0.32), color.opacity(0.92), color.opacity(0.82)],
                    center: .center,
                    startRadius: 0,
                    endRadius: radius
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
        let iconRadius = HaloUI.Geometry.iconRadius
        let iconSize = HaloUI.Geometry.iconSize
        let hintRadius = max(
            HaloUI.Geometry.visibleOuterRadius - 10,
            iconRadius + iconSize / 2 + 10
        )
        return Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            let effRadius = radius * CGFloat(sector.length)
            let halfAngle = Double.pi / Double(max(1, sector.count))
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .degrees(360 * Double(sector.index) / Double(max(1, sector.count))))

            // Delicate curved primary midrib and natural lateral veins.
            let veinTint = Color(studioHex: "#D8F9A6")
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

            // Flank-only dewdrops guaranteed clear of center icon and outer digit hint.
            let drops = StudioGeometry.leafDewdrops(
                sectorIndex: sector.index,
                sectorCount: sector.count,
                wheelRadius: radius,
                iconRadius: iconRadius,
                iconSize: iconSize,
                hintRadius: hintRadius,
                length: sector.length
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
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            let effRadius = radius * CGFloat(sector.length)
            let halfAngle = Double.pi / Double(max(1, sector.count))
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .degrees(360 * Double(sector.index) / Double(max(1, sector.count))))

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
        .clipShape(sector)
    }

    private var bubbleSpecularOverlay: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            let halfAngle = Double.pi / Double(max(1, sector.count))
            let angle = 2 * halfAngle * Double(sector.index)
            let cx = size.width / 2 + CGFloat(sin(angle)) * radius * CGFloat(sector.iconRadius)
            let cy = size.height / 2 - CGFloat(cos(angle)) * radius * CGFloat(sector.iconRadius)
            let spacing = sector.iconRadius * sin(min(.pi / 2, halfAngle))
            let r = radius * CGFloat(min(0.29, spacing * 0.94) * sector.length)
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

    var body: some View {
        if mount != .none {
            let shape = RoundedRectangle(cornerRadius: mount == .drop ? 100 : 12, style: .continuous)
            shape.fill(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.08)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(.white.opacity(0.52), lineWidth: 0.7))
        }
    }
}
