import SwiftUI
import HaloCore

/// Studio changes the silhouette, never the angular hit map. All radii are
/// fractions of the live wheel radius, including the two editing handles.
public struct StudioSector: Shape {
    public var index: Int
    public var count: Int
    public var shape: StudioTheme.Shape
    public var curve: Double
    public var shoulder: Double
    public var length: Double
    public var iconRadius: Double
    public var innerRadiusFraction: Double
    public var outerRadiusFraction: Double
    public var gapDegrees: Double?

    public init(
        index: Int,
        count: Int,
        theme: StudioTheme,
        length: Double = 1,
        iconRadius: Double = 0.60,
        innerRadiusFraction: Double = 0,
        outerRadiusFraction: Double = 1,
        gapDegrees: Double? = nil
    ) {
        self.index = index
        self.count = max(1, count)
        self.shape = theme.shape
        self.curve = theme.curve
        self.shoulder = theme.shoulder
        self.length = length
        self.iconRadius = iconRadius
        self.innerRadiusFraction = innerRadiusFraction
        self.outerRadiusFraction = outerRadiusFraction
        self.gapDegrees = gapDegrees
    }

    public var isAnnular: Bool { innerRadiusFraction > 0 }

    private var halfAngle: Double { .pi / Double(count) }

    func sculptedFraction(at fraction: Double) -> Double {
        switch shape {
        case .leaf:
            return 1 - (0.04 + curve * 0.22) * pow(abs(fraction), 2 + shoulder * 4)
        case .petal:
            return 1 - (0.25 + curve * 0.5) * (1 - sqrt(max(0, 1 - pow(abs(fraction), 1.4 + shoulder * 2))))
        default:
            return 1
        }
    }

    func outerFraction(at fraction: Double) -> Double {
        // Native `.classic` is opaque to `0.80R` and feathers smoothly to `1.0R`
        // (perceived rim around `0.88R`). Matching `.leaf` and `.petal` crisp rims
        // to `0.88R` keeps themed wheels visually identical in diameter to `.classic`.
        switch shape {
        case .leaf, .petal:
            return 0.88 * sculptedFraction(at: fraction)
        default:
            return 1
        }
    }

    /// Exact center and radius of a `.bubble` sector in `rect`, shared by
    /// `path(in:)` and `StudioSectorFill.bubbleSpecularOverlay`.
    func bubbleGeometry(in rect: CGRect) -> (center: CGPoint, radius: CGFloat) {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        let angle = 2 * halfAngle * Double(index)
        let p = CGPoint(
            x: center.x + sin(angle) * radius * iconRadius,
            y: center.y - cos(angle) * radius * iconRadius
        )

        if innerRadiusFraction > 0 {
            let rOut = max(0, min(1, outerRadiusFraction)) * radius
            let rIn = max(0, min(innerRadiusFraction * radius, rOut))
            let band = max(0, rOut - rIn)
            let iconR = iconRadius * radius
            let radialMargin = max(0, min(iconR - rIn, rOut - iconR))
            let radialCap = min(band * 0.46, radialMargin * 0.92)
            let chordCap = iconR * sin(min(.pi / 2, halfAngle)) * 0.88
            let baseR = min(radialCap, chordCap)
            let maxSafeR = min(
                band * 0.48,
                radialMargin * 0.96,
                iconR * sin(min(.pi / 2, halfAngle)) * 0.92
            )
            let r = max(0, min(maxSafeR, baseR * length))
            return (p, r)
        }

        let spacing = iconRadius * sin(min(.pi / 2, halfAngle))
        let r = radius * min(0.29, spacing * 0.94) * length
        return (p, r)
    }

    public func path(in rect: CGRect) -> Path {
        if innerRadiusFraction > 0 {
            return annularPath(in: rect)
        }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        let angle = 2 * halfAngle * Double(index)
        func point(_ offset: Double, _ distance: Double) -> CGPoint {
            let a = angle + offset
            return CGPoint(x: center.x + sin(a) * radius * distance, y: center.y - cos(a) * radius * distance)
        }
        guard shape != .classic else {
            let gap = count == 1 ? 0 : max(0.45, min(1.0, 12.0 / Double(count)))
            return SectorShape(index: index, sectorCount: count, gapDegrees: gap).path(in: rect)
        }
        if shape == .bubble {
            let bubble = bubbleGeometry(in: rect)
            let p = bubble.center
            let r = bubble.radius
            return Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        }
        if count == 1 { return Path(ellipseIn: rect) }
        let width = max(0.004, halfAngle - min(0.008, halfAngle * 0.15))
        var path = Path()
        path.move(to: center)
        for sample in -32...32 {
            let fraction = Double(sample) / 32
            let distance = outerFraction(at: fraction)
            path.addLine(to: point(width * fraction, length * distance))
        }
        path.closeSubpath()
        return path
    }

    private func annularPath(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        guard radius > 0 else { return Path() }

        let rOut = max(0, min(1, outerRadiusFraction)) * radius
        let rIn = max(0, min(innerRadiusFraction * radius, rOut - 0.5))
        let band = rOut - rIn
        guard band > 0 else { return Path() }

        if shape == .classic || shape == .glass {
            let resolvedGap = gapDegrees ?? (count == 1 ? 0 : max(0.55, min(1.0, 12.0 / Double(count))))
            return AnnularSectorShape(
                index: index,
                sectorCount: count,
                innerRadius: rIn,
                outerRadius: rOut,
                gapDegrees: resolvedGap
            ).path(in: rect)
        }

        if shape == .bubble {
            let bubble = bubbleGeometry(in: rect)
            guard bubble.radius > 0 else { return Path() }
            return Path(ellipseIn: CGRect(
                x: bubble.center.x - bubble.radius,
                y: bubble.center.y - bubble.radius,
                width: 2 * bubble.radius,
                height: 2 * bubble.radius
            ))
        }

        if count == 1 {
            return AnnularSectorShape(
                index: 0,
                sectorCount: 1,
                innerRadius: rIn,
                outerRadius: rOut,
                gapDegrees: 0
            ).path(in: rect)
        }

        let angle = 2 * halfAngle * Double(index)
        let halfGapRad: Double
        if let gapDegrees {
            halfGapRad = min(max(0, gapDegrees) * .pi / 360.0, halfAngle * 0.25)
        } else {
            halfGapRad = min(0.008, halfAngle * 0.15)
        }
        let width = max(0.004, halfAngle - halfGapRad)
        let minOuterR = min(rOut, rIn + min(6.0, band * 0.5))

        func point(_ offset: Double, _ r: Double) -> CGPoint {
            let a = angle + offset
            return CGPoint(x: center.x + sin(a) * r, y: center.y - cos(a) * r)
        }

        var path = Path()
        path.move(to: point(-width, rIn))
        for sample in -32...32 {
            let fraction = Double(sample) / 32.0
            let rawR = rIn + band * sculptedFraction(at: fraction) * length
            let clampedR = min(rOut, max(minOuterR, rawR))
            path.addLine(to: point(width * fraction, clampedR))
        }
        path.addLine(to: point(width, rIn))
        let innerArcStart = Angle(radians: angle + width - .pi / 2)
        let innerArcEnd = Angle(radians: angle - width - .pi / 2)
        path.addArc(
            center: center,
            radius: rIn,
            startAngle: innerArcStart,
            endAngle: innerArcEnd,
            clockwise: true
        )
        path.closeSubpath()
        return path
    }
}

public struct StudioHandleGeometry {
    public enum Handle { case edge, shoulder }
    public let diameter: CGFloat
    public let center: CGPoint

    public init(size: CGSize) {
        diameter = (size.height - 16) * 2
        center = CGPoint(x: size.width / 2, y: size.height - 6)
    }

    public func point(_ handle: Handle, theme: StudioTheme) -> CGPoint {
        let fraction = handle == .edge ? -1.0 : 0.78
        let angle = (.pi / 5 - 0.008) * fraction
        let radius = StudioSector(index: 0, count: 5, theme: theme).outerFraction(at: fraction) * diameter / 2
        return CGPoint(x: center.x + sin(angle) * radius, y: center.y - cos(angle) * radius)
    }

    public func update(_ handle: Handle, location: CGPoint, theme: StudioTheme) -> StudioTheme {
        var next = theme
        let distance = hypot(location.x - center.x, location.y - center.y)
        let key: WritableKeyPath<StudioTheme, Double> = handle == .edge ? \.curve : \.shoulder
        var low = 0.0
        var high = 1.0
        // Invert the exact rim function, keeping both handles on their rays.
        for _ in 0..<10 {
            let middle = (low + high) / 2
            next[keyPath: key] = middle
            let point = point(handle, theme: next)
            let shorter = hypot(point.x - center.x, point.y - center.y) < distance
            if shorter == (handle == .shoulder) { low = middle } else { high = middle }
        }
        return next
    }
}

public struct StudioDewdrop: Equatable, Sendable {
    public let center: CGPoint
    public let radius: CGFloat
}

public enum StudioGeometry {
    public static func crop(image: CGSize, in size: CGSize, x: Double, y: Double) -> CGRect {
        guard image.width > 0, image.height > 0 else { return .zero }
        let scale = max(size.width / image.width, size.height / image.height)
        let width = image.width * scale
        let height = image.height * scale
        return CGRect(x: (size.width - width) * x, y: (size.height - height) * y, width: width, height: height)
    }

    /// Computes leaf dewdrop placements in sector-local coordinates (centered at
    /// origin, sector pointing toward `-y`) strictly on the angular flanks so
    /// dewdrops never overlap the center app icon or the outer-rim number-key
    /// hint glyph across both single-ring (`1...12`) and concentric multi-ring
    /// (`innerRadius > 0`) lotus leaves.
    public static func leafDewdrops(
        sectorIndex: Int,
        sectorCount: Int,
        wheelRadius: CGFloat,
        iconRadius: CGFloat,
        iconSize: CGFloat,
        hintRadius: CGFloat,
        length: Double = 1.0,
        innerRadius: CGFloat = 0,
        outerRadius: CGFloat? = nil
    ) -> [StudioDewdrop] {
        let count = max(1, sectorCount)
        let halfAngle = Double.pi / Double(count)
        let sideSign: Double = sectorIndex.isMultiple(of: 2) ? 1 : -1

        if innerRadius > 0 {
            let rOut = outerRadius ?? wheelRadius
            let band = rOut - innerRadius
            guard band >= 28, count <= 16 else { return [] }
            let effOuter = min(rOut, innerRadius + band * CGFloat(max(0, length)))
            let effBand = effOuter - innerRadius
            guard effBand >= 24 else { return [] }

            let drop1R = max(1.8, min(3.2, effBand * 0.052))
            let drop2R = max(1.4, min(2.3, effBand * 0.038))
            let candidates: [(angleFrac: Double, bandFrac: CGFloat, radius: CGFloat)] = [
                (sideSign * 0.62, 0.72, drop1R),
                (-sideSign * 0.56, 0.34, drop2R),
            ]

            let iconY = -iconRadius
            let iconClearance = iconSize / 2 + 6
            let hintY = -hintRadius
            let hintClearance: CGFloat = 11

            return candidates.compactMap { item in
                let theta = halfAngle * item.angleFrac
                let dist = innerRadius + effBand * item.bandFrac
                guard dist - item.radius >= innerRadius + 3.5,
                      dist + item.radius <= effOuter - 3.5 else { return nil }
                let edgeClearance = CGFloat(sin(halfAngle * (1.0 - abs(item.angleFrac)))) * dist
                guard edgeClearance >= item.radius + 3.0 else { return nil }

                let p = CGPoint(x: CGFloat(sin(theta)) * dist, y: -CGFloat(cos(theta)) * dist)
                let dIcon = hypot(p.x, p.y - iconY)
                let dHint = hypot(p.x, p.y - hintY)
                guard dIcon >= iconClearance + item.radius,
                      dHint >= hintClearance + item.radius
                else { return nil }
                return StudioDewdrop(center: p, radius: item.radius)
            }
        }

        // Narrow sectors (> 10 slots) have little flank room; keep them clean.
        guard count <= 10 else { return [] }
        let effectiveRadius = wheelRadius * CGFloat(length)

        // Place two subtle drops on opposite flanks well off the center ray (where
        // the icon and the outer-rim digit hint sit) and inside the safe outer band.
        let candidates: [(angleFrac: Double, radialFrac: CGFloat, radius: CGFloat)] = [
            (sideSign * 0.62, 0.72, 3.6),
            (-sideSign * 0.56, 0.50, 2.5),
        ]

        // Exclude zones around icon center and outer-rim digit key hint on the center ray.
        let iconY = -iconRadius
        let iconClearance = iconSize / 2 + 8
        let hintY = -hintRadius
        let hintClearance: CGFloat = 15

        return candidates.compactMap { item in
            let theta = halfAngle * item.angleFrac
            let dist = effectiveRadius * item.radialFrac
            let p = CGPoint(x: CGFloat(sin(theta)) * dist, y: -CGFloat(cos(theta)) * dist)
            let dIcon = hypot(p.x, p.y - iconY)
            let dHint = hypot(p.x, p.y - hintY)
            guard dIcon >= iconClearance + item.radius,
                  dHint >= hintClearance + item.radius
            else { return nil }
            return StudioDewdrop(center: p, radius: item.radius)
        }
    }

    /// Normalized coordinates refer to available travel, so edge placement
    /// stays in bounds when the screen or the widget size changes.
    public static func widget(_ widget: StudioTheme.Widget, size: CGSize, in area: CGRect, avoiding: [CGRect]) -> CGRect? {
        let bounds = area.insetBy(dx: 10, dy: 10)
        guard bounds.width >= size.width, bounds.height >= size.height else { return nil }
        func frame(x: Double, y: Double) -> CGRect {
            CGRect(x: bounds.minX + (bounds.width - size.width) * x,
                   y: bounds.minY + (bounds.height - size.height) * y, width: size.width, height: size.height)
        }
        let candidates = [frame(x: widget.x, y: widget.y), frame(x: 0, y: 0), frame(x: 1, y: 0),
                          frame(x: 0, y: 1), frame(x: 1, y: 1)]
        return candidates.first { rect in !avoiding.contains { $0.insetBy(dx: -8, dy: -8).intersects(rect) } }
    }

    public static func moved(_ start: StudioTheme.Widget, by distance: CGSize, size: CGSize, area: CGSize) -> StudioTheme.Widget {
        var next = start
        next.x = max(0, min(1, start.x + distance.width / max(1, area.width - size.width - 20)))
        next.y = max(0, min(1, start.y + distance.height / max(1, area.height - size.height - 20)))
        return next
    }
}
