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

    public init(index: Int, count: Int, theme: StudioTheme, length: Double = 1, iconRadius: Double = 0.60) {
        self.index = index
        self.count = max(1, count)
        self.shape = theme.shape
        self.curve = theme.curve
        self.shoulder = theme.shoulder
        self.length = length
        self.iconRadius = iconRadius
    }

    private var halfAngle: Double { .pi / Double(count) }

    func outerFraction(at fraction: Double) -> Double {
        // Native `.classic` is opaque to `0.80R` and feathers smoothly to `1.0R`
        // (perceived rim around `0.88R`). Matching `.leaf` and `.petal` crisp rims
        // to `0.88R` keeps themed wheels visually identical in diameter to `.classic`.
        switch shape {
        case .leaf:
            return 0.88 * (1 - (0.04 + curve * 0.22) * pow(abs(fraction), 2 + shoulder * 4))
        case .petal:
            return 0.88 * (1 - (0.25 + curve * 0.5) * (1 - sqrt(max(0, 1 - pow(abs(fraction), 1.4 + shoulder * 2)))))
        default:
            return 1
        }
    }

    public func path(in rect: CGRect) -> Path {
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
            let p = point(0, iconRadius)
            let spacing = iconRadius * sin(min(.pi / 2, halfAngle))
            let r = radius * min(0.29, spacing * 0.94) * length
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
    /// hint glyph across any slot count (`1...12`).
    public static func leafDewdrops(
        sectorIndex: Int,
        sectorCount: Int,
        wheelRadius: CGFloat,
        iconRadius: CGFloat,
        iconSize: CGFloat,
        hintRadius: CGFloat,
        length: Double = 1.0
    ) -> [StudioDewdrop] {
        let count = max(1, sectorCount)
        // Narrow sectors (> 10 slots) have little flank room; keep them clean.
        guard count <= 10 else { return [] }
        let halfAngle = Double.pi / Double(count)
        let effectiveRadius = wheelRadius * CGFloat(length)
        let sideSign: Double = sectorIndex.isMultiple(of: 2) ? 1 : -1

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
