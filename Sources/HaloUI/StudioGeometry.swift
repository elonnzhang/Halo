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
        self.curve = Self.unitClamped(theme.curve, default: 0.54)
        self.shoulder = Self.unitClamped(theme.shoulder, default: 0.75)
        self.length = Self.nonNegativeFinite(length, default: 1)
        self.iconRadius = Self.nonNegativeFinite(iconRadius, default: 0.60)
        self.innerRadiusFraction = Self.unitClamped(innerRadiusFraction, default: 0)
        self.outerRadiusFraction = Self.unitClamped(outerRadiusFraction, default: 1)
        self.gapDegrees = gapDegrees.flatMap { $0.isFinite ? max(0, $0) : nil }
    }

    public var isAnnular: Bool { innerRadiusFraction.isFinite && innerRadiusFraction > 0 }

    private var safeCount: Int { max(1, count) }

    private var halfAngle: Double { .pi / Double(safeCount) }

    private static func unitClamped(_ value: Double, default fallback: Double) -> Double {
        value.isFinite ? max(0, min(1, value)) : fallback
    }

    private static func nonNegativeFinite(_ value: Double, default fallback: Double) -> Double {
        value.isFinite ? max(0, value) : fallback
    }

    private static func validRect(_ rect: CGRect) -> (center: CGPoint, radius: CGFloat)? {
        guard !rect.isNull, !rect.isInfinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite,
              rect.size.width > 0, rect.size.height > 0 else {
            return nil
        }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        guard center.x.isFinite, center.y.isFinite, radius.isFinite, radius > 0 else {
            return nil
        }
        return (center, radius)
    }

    internal var sanitized: StudioSector {
        var copy = self
        copy.count = safeCount
        copy.curve = Self.unitClamped(curve, default: 0.54)
        copy.shoulder = Self.unitClamped(shoulder, default: 0.75)
        copy.length = Self.nonNegativeFinite(length, default: 1)
        copy.iconRadius = Self.nonNegativeFinite(iconRadius, default: 0.60)
        copy.innerRadiusFraction = Self.unitClamped(innerRadiusFraction, default: 0)
        copy.outerRadiusFraction = Self.unitClamped(outerRadiusFraction, default: 1)
        copy.gapDegrees = gapDegrees.flatMap { $0.isFinite ? max(0, $0) : nil }
        return copy
    }

    init(slot: Int, ring: RadialRing, layout: RadialRingLayout, theme: StudioTheme, length: Double) {
        let radius = layout.discDiameter / 2
        let hasValidRadius = radius.isFinite && radius > 0
        self.init(
            index: slot - ring.startIndex, count: ring.count, theme: theme, length: length,
            iconRadius: hasValidRadius ? ring.iconRadius / radius : 0.60,
            innerRadiusFraction: (layout.isMultiRing && hasValidRadius) ? ring.innerRadius / radius : 0,
            outerRadiusFraction: (layout.isMultiRing && hasValidRadius) ? ring.outerRadius / radius : 1,
            gapDegrees: layout.isMultiRing ? ring.gapDegrees : nil
        )
    }

    /// Profile on a ray from the midrib (0) to either shoulder (±1).
    /// Keep the single-ring reach at 0.88R and apply length inside each band.
    func outerFraction(at fraction: Double) -> Double {
        let safeFraction = fraction.isFinite ? fraction : 0
        let safeCurve = Self.unitClamped(curve, default: 0.54)
        let safeShoulder = Self.unitClamped(shoulder, default: 0.75)
        let safeLength = Self.nonNegativeFinite(length, default: 1)
        let safeInner = Self.unitClamped(innerRadiusFraction, default: 0)
        let safeOuter = Self.unitClamped(outerRadiusFraction, default: 1)
        let annular = safeInner > 0

        let side = min(1, abs(safeFraction))
        let falloff: Double
        switch shape {
        case .petal:
            // A soft point rolls into broad shoulders, then returns steeply to the root.
            let arch = pow(side, 0.78 + 0.57 * safeShoulder)
            let roll = 1 - sqrt(max(0, 1 - side * side))
            let depth = (annular ? 0.72 : 0.48) + 0.24 * safeCurve
            let curl = 0.18 * sin(Double(index) * 2.4 + 0.7) * safeFraction * (1 - side)
            falloff = depth * (0.68 * arch + 0.32 * roll + curl)
        case .leaf:
            // A broad blade with a folded, gently undulating margin between ribs.
            let bearing = halfAngle * (2 * Double(index) + safeFraction)
            let wave = sin(5 * bearing) * sin(3 * bearing)
            let fold = sin(.pi * safeFraction + 0.6 * sin(7 * bearing))
            falloff = (0.05 + safeCurve * 0.15) * pow(side, 1.8 + safeShoulder * 3)
                + (0.034 * fold * fold + 0.024 * wave * wave) * (0.6 + safeCurve)
        default:
            return safeLength
        }
        let limit = annular ? safeOuter : 0.88
        let span = max(0, limit - safeInner)
        let reach = safeLength * (1 - falloff)
        let result = safeInner + span * (annular ? min(1, reach) : reach)
        return result.isFinite ? result : safeInner
    }

    /// Exact center and radius of a `.bubble` sector in `rect`, shared by
    /// `path(in:)` and `StudioSectorFill.bubbleSpecularOverlay`.
    func bubbleGeometry(in rect: CGRect) -> (center: CGPoint, radius: CGFloat) {
        guard let (center, radius) = Self.validRect(rect) else {
            let fallbackCenter = (!rect.isNull && rect.midX.isFinite && rect.midY.isFinite)
                ? CGPoint(x: rect.midX, y: rect.midY)
                : .zero
            return (fallbackCenter, 0)
        }
        return sanitized.sanitizedBubbleGeometry(center: center, radius: radius)
    }

    public func path(in rect: CGRect) -> Path {
        guard let (center, radius) = Self.validRect(rect) else { return Path() }
        let s = sanitized
        if s.shape.isBotanical {
            let blade = StudioBladeGeometry(sector: s, radius: radius)
            let placement = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: blade.angle)
            return blade.outline(underlapping: false).applying(placement)
        }
        if s.innerRadiusFraction > 0 {
            return s.annularPath(in: rect, radius: radius)
        }
        let angle = 2 * s.halfAngle * Double(s.index)
        func point(_ offset: Double, _ distance: Double) -> CGPoint {
            let a = angle + offset
            return CGPoint(x: center.x + sin(a) * radius * distance, y: center.y - cos(a) * radius * distance)
        }
        guard s.shape != .classic else {
            let gap = s.count == 1 ? 0 : max(0.45, min(1.0, 12.0 / Double(s.count)))
            return SectorShape(index: s.index, sectorCount: s.count, gapDegrees: gap).path(in: rect)
        }
        if s.shape == .bubble {
            return s.bubblePath(center: center, radius: radius)
        }
        if s.count == 1 {
            let r = radius * s.length
            let diameter = r * 2
            guard r > 0, r.isFinite, diameter.isFinite,
                  (center.x - r).isFinite, (center.x + r).isFinite,
                  (center.y - r).isFinite, (center.y + r).isFinite else {
                return Path()
            }
            return Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: diameter, height: diameter))
        }
        guard s.length > 0 else { return Path() }
        let width = max(0.004, s.halfAngle - min(0.008, s.halfAngle * 0.15))
        var path = Path()
        path.move(to: center)
        for sample in -32...32 {
            let fraction = Double(sample) / 32
            let pt = point(width * fraction, s.length)
            guard pt.x.isFinite, pt.y.isFinite else { return Path() }
            path.addLine(to: pt)
        }
        path.closeSubpath()
        return path
    }

    /// Expects `self` to be sanitized and `center`/`radius` validated.
    private func bubblePath(center: CGPoint, radius: CGFloat) -> Path {
        let bubble = sanitizedBubbleGeometry(center: center, radius: radius)
        let p = bubble.center
        let r = bubble.radius
        let diameter = 2 * r
        guard r > 0, r.isFinite, diameter.isFinite,
              p.x.isFinite, p.y.isFinite,
              (p.x - r).isFinite, (p.x + r).isFinite,
              (p.y - r).isFinite, (p.y + r).isFinite else {
            return Path()
        }
        return Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: diameter, height: diameter))
    }

    private func sanitizedBubbleGeometry(center: CGPoint, radius: CGFloat) -> (center: CGPoint, radius: CGFloat) {
        let angle = 2 * halfAngle * Double(index)
        let p = CGPoint(
            x: center.x + sin(angle) * radius * iconRadius,
            y: center.y - cos(angle) * radius * iconRadius
        )
        guard p.x.isFinite, p.y.isFinite else { return (center, 0) }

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
            return (p, r.isFinite ? r : 0)
        }

        let spacing = iconRadius * sin(min(.pi / 2, halfAngle))
        let r = max(0, radius * min(0.29, spacing * 0.94) * length)
        return (p, r.isFinite ? r : 0)
    }

    private func annularPath(in rect: CGRect, radius: CGFloat) -> Path {
        guard radius.isFinite, radius > 0,
              innerRadiusFraction.isFinite, outerRadiusFraction.isFinite else {
            return Path()
        }

        let rIn = max(0, min(1, innerRadiusFraction)) * radius
        let rOut = max(0, min(1, outerRadiusFraction)) * radius
        guard rIn.isFinite, rOut.isFinite, rOut > rIn else { return Path() }
        let band = rOut - rIn

        if shape == .bubble {
            return bubblePath(center: CGPoint(x: rect.midX, y: rect.midY), radius: radius)
        }

        let effectiveOut: CGFloat
        if shape == .glass {
            let clampedLength = length.isFinite ? min(1.0, max(0.0, length)) : 1.0
            guard clampedLength > 0 else { return Path() }
            if clampedLength >= 1.0 {
                effectiveOut = rOut
            } else {
                effectiveOut = min(rOut, rIn + band * CGFloat(clampedLength))
            }
            guard effectiveOut.isFinite, effectiveOut > rIn else { return Path() }
        } else {
            effectiveOut = rOut
        }

        return AnnularSectorShape(
            index: index, sectorCount: count, innerRadius: rIn, outerRadius: effectiveOut,
            gapDegrees: gapDegrees ?? (count == 1 ? 0 : max(0.55, min(1, 12.0 / Double(count))))
        ).path(in: rect)
    }
}

public struct StudioHandleGeometry {
    public enum Handle { case edge, shoulder }
    public let diameter: CGFloat
    public let center: CGPoint

    public init(size: CGSize) {
        let safeWidth = size.width.isFinite ? size.width : 0
        let safeHeight = size.height.isFinite ? size.height : 0
        let rawDiameter = (safeHeight - 16) * 2
        diameter = rawDiameter.isFinite ? max(0, rawDiameter) : 0
        center = CGPoint(x: safeWidth / 2, y: safeHeight - 6)
    }

    private static func fraction(for handle: Handle) -> Double {
        handle == .edge ? -1.0 : 0.78
    }

    private static func rayAngle(for handle: Handle) -> Double {
        (.pi / 5 - 0.008) * fraction(for: handle)
    }

    private func radius(for handle: Handle, theme: StudioTheme) -> CGFloat {
        let fraction = Self.fraction(for: handle)
        return CGFloat(StudioSector(index: 0, count: 5, theme: theme).outerFraction(at: fraction)) * diameter / 2
    }

    public func point(_ handle: Handle, theme: StudioTheme) -> CGPoint {
        let angle = Self.rayAngle(for: handle)
        let r = radius(for: handle, theme: theme)
        return CGPoint(x: center.x + sin(angle) * r, y: center.y - cos(angle) * r)
    }

    public func update(_ handle: Handle, location: CGPoint, theme: StudioTheme) -> StudioTheme {
        guard theme.shape.isBotanical,
              diameter > 0, diameter.isFinite,
              center.x.isFinite, center.y.isFinite,
              location.x.isFinite, location.y.isFinite else {
            return theme
        }
        let angle = Self.rayAngle(for: handle)
        let projected = (location.x - center.x) * CGFloat(sin(angle))
            - (location.y - center.y) * CGFloat(cos(angle))
        guard projected.isFinite else { return theme }

        var next = theme
        let key: WritableKeyPath<StudioTheme, Double> = handle == .edge ? \.curve : \.shoulder

        func radius(at value: Double) -> CGFloat {
            var probe = theme
            probe[keyPath: key] = value
            return self.radius(for: handle, theme: probe)
        }

        let rAt0 = radius(at: 0.0)
        let rAt1 = radius(at: 1.0)
        guard rAt0.isFinite, rAt1.isFinite, rAt0 != rAt1 else {
            return theme
        }

        let ascending = rAt1 > rAt0
        if projected <= min(rAt0, rAt1) {
            next[keyPath: key] = ascending ? 0.0 : 1.0
            return next
        }
        if projected >= max(rAt0, rAt1) {
            next[keyPath: key] = ascending ? 1.0 : 0.0
            return next
        }

        var low = 0.0
        var high = 1.0
        // Invert the exact rim function, keeping both handles on their rays.
        for _ in 0..<16 {
            let middle = (low + high) / 2
            if (radius(at: middle) < projected) == ascending {
                low = middle
            } else {
                high = middle
            }
        }
        next[keyPath: key] = (low + high) / 2
        return next
    }
}

public struct StudioDewdrop: Equatable, Sendable {
    public let center: CGPoint
    public let radius: CGFloat
}

public enum StudioGeometry {
    public static func crop(image: CGSize, in size: CGSize, x: Double, y: Double) -> CGRect {
        guard image.width.isFinite, image.height.isFinite,
              size.width.isFinite, size.height.isFinite,
              image.width > 0, image.height > 0,
              size.width > 0, size.height > 0 else {
            return .zero
        }
        let safeX = x.isFinite ? x : 0.5
        let safeY = y.isFinite ? y : 0.5
        let scale = max(size.width / image.width, size.height / image.height)
        let width = image.width * scale
        let height = image.height * scale
        guard scale.isFinite, width.isFinite, height.isFinite else { return .zero }
        let originX = (size.width - width) * safeX
        let originY = (size.height - height) * safeY
        guard originX.isFinite, originY.isFinite else { return .zero }
        return CGRect(x: originX, y: originY, width: width, height: height)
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
        guard wheelRadius.isFinite, wheelRadius > 0,
              iconRadius.isFinite, iconSize.isFinite,
              hintRadius.isFinite,
              length.isFinite, length > 0,
              innerRadius.isFinite, innerRadius >= 0,
              outerRadius?.isFinite ?? true else {
            return []
        }
        let count = max(1, sectorCount)
        let halfAngle = Double.pi / Double(count)
        let annular = innerRadius > 0
        let limit = annular ? (outerRadius ?? wheelRadius) : wheelRadius * 0.88
        let span = (limit - innerRadius) * min(1, length)
        guard span.isFinite, span >= 28 else { return [] }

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

    private static func widgetBounds(in area: CGRect, for size: CGSize) -> CGRect? {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0,
              !area.isNull, !area.isInfinite,
              area.origin.x.isFinite, area.origin.y.isFinite,
              area.size.width.isFinite, area.size.height.isFinite,
              area.maxX.isFinite, area.maxY.isFinite,
              area.size.width > 0, area.size.height > 0 else {
            return nil
        }
        let bounds = area.insetBy(dx: 10, dy: 10)
        guard !bounds.isNull,
              bounds.minX.isFinite, bounds.minY.isFinite,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.maxX.isFinite, bounds.maxY.isFinite,
              bounds.width >= size.width, bounds.height >= size.height else {
            return nil
        }
        return bounds
    }

    private static func widgetFrame(
        _ widget: StudioTheme.Widget,
        size: CGSize,
        inBounds bounds: CGRect
    ) -> CGRect {
        let safeX = widget.x.isFinite ? max(0, min(1, widget.x)) : 0.5
        let safeY = widget.y.isFinite ? max(0, min(1, widget.y)) : 0.5
        return CGRect(
            x: bounds.minX + (bounds.width - size.width) * safeX,
            y: bounds.minY + (bounds.height - size.height) * safeY,
            width: size.width,
            height: size.height
        )
    }

    private static func overlapsObstacles(_ rect: CGRect, avoiding: [CGRect]) -> Bool {
        avoiding.contains { obstacle in
            guard !obstacle.isNull, !obstacle.isInfinite,
                  obstacle.origin.x.isFinite, obstacle.origin.y.isFinite,
                  obstacle.size.width.isFinite, obstacle.size.height.isFinite,
                  obstacle.maxX.isFinite, obstacle.maxY.isFinite,
                  obstacle.size.width > 0, obstacle.size.height > 0 else {
                return false
            }
            let expanded = obstacle.insetBy(dx: -8, dy: -8)
            guard !expanded.isNull, !expanded.isInfinite,
                  expanded.minX.isFinite, expanded.maxX.isFinite,
                  expanded.minY.isFinite, expanded.maxY.isFinite,
                  expanded.size.width.isFinite, expanded.size.height.isFinite else {
                return false
            }
            return expanded.intersects(rect)
        }
    }

    /// Normalized coordinates refer to available travel, so edge placement
    /// stays in bounds when the screen or the widget size changes. When the
    /// preferred frame is occluded, relocates to the nearest unobstructed
    /// corner (breaking exact distance ties in canonical top-left → top-right →
    /// bottom-left → bottom-right order).
    public static func widget(_ widget: StudioTheme.Widget, size: CGSize, in area: CGRect, avoiding: [CGRect]) -> CGRect? {
        guard let bounds = widgetBounds(in: area, for: size) else {
            return nil
        }
        let preferred = widgetFrame(widget, size: size, inBounds: bounds)
        if !overlapsObstacles(preferred, avoiding: avoiding) {
            return preferred
        }

        let safeX = widget.x.isFinite ? max(0, min(1, widget.x)) : 0.5
        let safeY = widget.y.isFinite ? max(0, min(1, widget.y)) : 0.5
        let spanX = bounds.width - size.width
        let spanY = bounds.height - size.height
        let corners: [(Double, Double)] = [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)]

        var best: (rect: CGRect, dist: CGFloat)?
        for (cx, cy) in corners {
            let rect = CGRect(
                x: bounds.minX + spanX * cx,
                y: bounds.minY + spanY * cy,
                width: size.width,
                height: size.height
            )
            guard !overlapsObstacles(rect, avoiding: avoiding) else { continue }
            let dx = (spanX * (cx - safeX)) * 0.25
            let dy = (spanY * (cy - safeY)) * 0.25
            let rawDist = hypot(dx, dy)
            let dist = rawDist.isFinite ? rawDist : .greatestFiniteMagnitude
            if let current = best {
                if dist < current.dist {
                    best = (rect, dist)
                }
            } else {
                best = (rect, dist)
            }
        }
        return best?.rect
    }

    /// Converts a visible widget frame back to clamped `[0, 1]` normalized
    /// coordinates inside `area` (exact inverse of `widget(_:size:in:avoiding:)`),
    /// preserving non-position properties on `base`.
    public static func normalizedWidget(
        _ base: StudioTheme.Widget,
        forFrame frame: CGRect,
        in area: CGRect
    ) -> StudioTheme.Widget {
        guard !frame.isNull, !frame.isInfinite,
              frame.origin.x.isFinite, frame.origin.y.isFinite,
              frame.size.width.isFinite, frame.size.height.isFinite,
              frame.maxX.isFinite, frame.maxY.isFinite,
              frame.size.width > 0, frame.size.height > 0,
              !area.isNull, !area.isInfinite,
              area.origin.x.isFinite, area.origin.y.isFinite,
              area.size.width.isFinite, area.size.height.isFinite,
              area.maxX.isFinite, area.maxY.isFinite,
              area.size.width > 0, area.size.height > 0 else {
            return base
        }
        let bounds = area.insetBy(dx: 10, dy: 10)
        guard !bounds.isNull,
              bounds.minX.isFinite, bounds.minY.isFinite,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width >= frame.width, bounds.height >= frame.height else {
            return base
        }

        let fallbackX = base.x.isFinite ? max(0, min(1, base.x)) : 0.5
        let fallbackY = base.y.isFinite ? max(0, min(1, base.y)) : 0.5
        let spanX = bounds.width - frame.width
        let spanY = bounds.height - frame.height

        var next = base
        if spanX > 0 {
            let rawX = Double((frame.minX - bounds.minX) / spanX)
            next.x = rawX.isFinite ? max(0, min(1, rawX)) : fallbackX
        } else {
            next.x = fallbackX
        }
        if spanY > 0 {
            let rawY = Double((frame.minY - bounds.minY) / spanY)
            next.y = rawY.isFinite ? max(0, min(1, rawY)) : fallbackY
        } else {
            next.y = fallbackY
        }
        return next
    }

    /// Resolves `candidate` against `blocked` obstacles via `widget(_:size:in:avoiding:)`
    /// and returns normalized `[0, 1]` coordinates matching the settled visible frame.
    public static func settledWidget(
        _ candidate: StudioTheme.Widget,
        size: CGSize,
        in area: CGRect,
        avoiding blocked: [CGRect]
    ) -> StudioTheme.Widget {
        guard let settled = widget(candidate, size: size, in: area, avoiding: blocked) else {
            var fallback = candidate
            fallback.x = candidate.x.isFinite ? max(0, min(1, candidate.x)) : 0.5
            fallback.y = candidate.y.isFinite ? max(0, min(1, candidate.y)) : 0.5
            return fallback
        }
        return normalizedWidget(candidate, forFrame: settled, in: area)
    }

    /// Moves `start` by `step` for keyboard nudging without corner teleportation.
    /// When the full step would enter an obstacle's 8pt safety margin from a clear
    /// starting position, binary-searches along the step segment to stop flush
    /// against the margin. Falls back to `settledWidget` only if `start` already
    /// overlaps an obstacle (e.g. after a window shrink).
    public static func nudgedWidget(
        _ start: StudioTheme.Widget,
        by step: CGSize,
        size: CGSize,
        in area: CGRect,
        avoiding blocked: [CGRect]
    ) -> StudioTheme.Widget {
        guard step.width.isFinite, step.height.isFinite,
              let bounds = widgetBounds(in: area, for: size) else {
            return start
        }

        func overlaps(_ candidate: StudioTheme.Widget) -> Bool {
            overlapsObstacles(widgetFrame(candidate, size: size, inBounds: bounds), avoiding: blocked)
        }

        let fullMoved = moved(start, by: step, size: size, area: area.size)
        if !overlaps(fullMoved) {
            return fullMoved
        }

        if !overlaps(start) {
            var lo = 0.0
            var hi = 1.0
            var best = start
            for _ in 0..<12 {
                let mid = (lo + hi) * 0.5
                let candidate = moved(
                    start,
                    by: CGSize(width: step.width * mid, height: step.height * mid),
                    size: size,
                    area: area.size
                )
                if !overlaps(candidate) {
                    best = candidate
                    lo = mid
                } else {
                    hi = mid
                }
            }
            return best
        }

        return settledWidget(fullMoved, size: size, in: area, avoiding: blocked)
    }

    public static func moved(_ start: StudioTheme.Widget, by distance: CGSize, size: CGSize, area: CGSize) -> StudioTheme.Widget {
        var next = start
        let startX = start.x.isFinite ? max(0, min(1, start.x)) : 0.5
        let startY = start.y.isFinite ? max(0, min(1, start.y)) : 0.5
        let dx = distance.width.isFinite ? distance.width : 0
        let dy = distance.height.isFinite ? distance.height : 0

        let deltaX: Double
        if area.width.isFinite, area.width > 0, size.width.isFinite, size.width > 0 {
            let spanX = area.width - size.width - 20
            deltaX = (spanX.isFinite && spanX > 0) ? dx / max(1, spanX) : 0
        } else {
            deltaX = 0
        }

        let deltaY: Double
        if area.height.isFinite, area.height > 0, size.height.isFinite, size.height > 0 {
            let spanY = area.height - size.height - 20
            deltaY = (spanY.isFinite && spanY > 0) ? dy / max(1, spanY) : 0
        } else {
            deltaY = 0
        }

        let rawX = startX + deltaX
        let rawY = startY + deltaY
        next.x = rawX.isFinite ? max(0, min(1, rawX)) : startX
        next.y = rawY.isFinite ? max(0, min(1, rawY)) : startY
        return next
    }
}
