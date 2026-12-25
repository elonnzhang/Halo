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

    init(slot: Int, ring: RadialRing, layout: RadialRingLayout, theme: StudioTheme, length: Double) {
        let radius = layout.discDiameter / 2
        self.init(
            index: slot - ring.startIndex, count: ring.count, theme: theme, length: length,
            iconRadius: ring.iconRadius / radius,
            innerRadiusFraction: layout.isMultiRing ? ring.innerRadius / radius : 0,
            outerRadiusFraction: layout.isMultiRing ? ring.outerRadius / radius : 1,
            gapDegrees: layout.isMultiRing ? ring.gapDegrees : nil
        )
    }

    /// Profile on a ray from the midrib (0) to either shoulder (±1).
    /// Keep the single-ring reach at 0.88R and apply length inside each band.
    func outerFraction(at fraction: Double) -> Double {
        let side = min(1, abs(fraction))
        let falloff: Double
        switch shape {
        case .petal:
            // A soft point rolls into broad shoulders, then returns steeply to the root.
            let arch = pow(side, 0.78 + 0.57 * shoulder)
            let roll = 1 - sqrt(max(0, 1 - side * side))
            let depth = (isAnnular ? 0.72 : 0.48) + 0.24 * curve
            let curl = 0.18 * sin(Double(index) * 2.4 + 0.7) * fraction * (1 - side)
            falloff = depth * (0.68 * arch + 0.32 * roll + curl)
        case .leaf:
            // A broad blade with a folded, gently undulating margin between ribs.
            let bearing = halfAngle * (2 * Double(index) + fraction)
            let wave = sin(5 * bearing) * sin(3 * bearing)
            let fold = sin(.pi * fraction + 0.6 * sin(7 * bearing))
            falloff = (0.05 + curve * 0.15) * pow(side, 1.8 + shoulder * 3)
                + (0.034 * fold * fold + 0.024 * wave * wave) * (0.6 + curve)
        default:
            return length
        }
        let limit = isAnnular ? outerRadiusFraction : 0.88
        let span = limit - innerRadiusFraction
        let reach = length * (1 - falloff)
        return innerRadiusFraction + span * (isAnnular ? min(1, reach) : reach)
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
        if shape.isBotanical {
            let blade = StudioBladeGeometry(sector: self, radius: min(rect.width, rect.height) / 2)
            let placement = CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: blade.angle)
            return blade.outline(underlapping: false).applying(placement)
        }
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
            path.addLine(to: point(width * fraction, length))
        }
        path.closeSubpath()
        return path
    }

    private func annularPath(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        guard radius > 0 else { return Path() }

        let rOut = max(0, min(1, outerRadiusFraction)) * radius
        let rIn = max(0, min(innerRadiusFraction * radius, rOut - 0.5))
        let band = rOut - rIn
        guard band > 0 else { return Path() }

        if shape == .bubble {
            let bubble = bubbleGeometry(in: rect)
            let r = bubble.radius
            return Path(ellipseIn: CGRect(x: bubble.center.x - r, y: bubble.center.y - r, width: 2 * r, height: 2 * r))
        }
        return AnnularSectorShape(
            index: index, sectorCount: count, innerRadius: rIn, outerRadius: rOut,
            gapDegrees: gapDegrees ?? (count == 1 ? 0 : max(0.55, min(1, 12.0 / Double(count))))
        ).path(in: rect)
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
        let annular = innerRadius > 0
        let limit = annular ? (outerRadius ?? wheelRadius) : wheelRadius * 0.88
        let span = (limit - innerRadius) * min(1, length)
        guard span >= 28 else { return [] }

        // A stable distribution keeps beads in the same hollows while editing.
        // A second, smaller bead only forms where a large one has collected.
        let phase = Double(sectorIndex) * 2.4 + Double(count) * 0.7
        let wetness = 0.5 + 0.5 * cos(phase)
        guard wetness > 0.35 else { return [] }
        let side = sin(phase) < 0 ? -1.0 : 1.0
        let size = min(6.0, span * 0.09) * (0.48 + wetness * 0.52)
        let position = innerRadius + span * (0.71 + 0.10 * sin(phase))
        let angle = halfAngle * side * (0.54 + 0.15 * wetness)
        let iconClearance = iconSize / 2 + (annular ? 6 : 8)
        let hintClearance: CGFloat = annular ? 11 : 15

        func bead(angle: Double, distance: CGFloat, radius: CGFloat) -> StudioDewdrop? {
            let point = CGPoint(x: sin(angle) * distance, y: -cos(angle) * distance)
            let flank = distance * sin(min(.pi / 2, halfAngle - abs(angle)))
            guard flank >= radius + 2,
                  distance - radius >= innerRadius + 3.5,
                  distance + radius <= innerRadius + span - 3.5,
                  hypot(point.x, point.y + iconRadius) >= iconClearance + radius,
                  hypot(point.x, point.y + hintRadius) >= hintClearance + radius else { return nil }
            return StudioDewdrop(center: point, radius: radius)
        }
        guard let first = bead(angle: angle, distance: position, radius: size) else { return [] }
        if wetness > 0.86, let second = bead(angle: angle * 0.90, distance: position - 1.85 * size, radius: size * 0.43) {
            return [first, second]
        }
        return [first]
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
