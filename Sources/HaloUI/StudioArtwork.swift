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

    /// Compares theme parameters and decoded `CGImage` object identities.
    public func visuallyEquals(_ other: StudioArtwork) -> Bool {
        theme == other.theme && image === other.image && texture === other.texture
    }
}

/// In-memory cache of decoded per-profile `StudioArtwork` so profile switches
/// avoid redundant disk reads and `CGImage` decodes.
public struct ProfileArtworkCache: Sendable {
    private var entries: [UUID: StudioArtwork] = [:]

    public init() {}

    public func artwork(for profileID: UUID) -> StudioArtwork? {
        entries[profileID]
    }

    public mutating func store(_ artwork: StudioArtwork, for profileID: UUID) {
        entries[profileID] = artwork
    }

    public mutating func remove(for profileID: UUID) {
        entries.removeValue(forKey: profileID)
    }

    public mutating func prune(keeping validIDs: Set<UUID>) {
        entries = entries.filter { validIDs.contains($0.key) }
    }

    public var count: Int {
        entries.count
    }
}

/// Pure transition decision when switching the launcher's active profile
/// artwork, separating synchronous cache hits and stale-artwork resets from
/// asynchronous disk loads.
public enum ProfileArtworkTransition {
    public enum Action: Sendable {
        case keepCurrent
        case applyCached(StudioArtwork)
        case resetToDefaultAndLoad
        case loadWithoutReset
    }

    public static func resolve(
        for profileID: UUID,
        currentArtwork: StudioArtwork,
        cache: ProfileArtworkCache
    ) -> Action {
        if let cached = cache.artwork(for: profileID) {
            return currentArtwork.visuallyEquals(cached) ? .keepCurrent : .applyCached(cached)
        }
        return currentArtwork.visuallyEquals(StudioArtwork()) ? .loadWithoutReset : .resetToDefaultAndLoad
    }

    /// Whether an async Studio artwork reload should reset `currentArtwork` to
    /// default glass before hitting disk. Preserves the displayed artwork on
    /// same-profile reloads so restarts do not flash default glass.
    public static func shouldResetBeforeReload(
        loadedProfileID: UUID?,
        targetProfileID: UUID,
        currentArtwork: StudioArtwork
    ) -> Bool {
        loadedProfileID != targetProfileID && !currentArtwork.visuallyEquals(StudioArtwork())
    }
}

public extension Color {
    init(studioHex hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.hasPrefix("#") ? trimmed.dropFirst() : trimmed[...]
        let rgb: UInt32
        if digits.count == 6,
           digits.unicodeScalars.allSatisfy({
               (0x30...0x39).contains($0.value)
                   || (0x41...0x46).contains($0.value)
                   || (0x61...0x66).contains($0.value)
           }),
           let parsed = UInt32(digits, radix: 16) {
            rgb = parsed
        } else {
            rgb = 0
        }
        self.init(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

extension StudioTheme.Shape {
    var isBotanical: Bool { self == .leaf || self == .petal }
}

struct StudioSectorFill: View {
    let sector: StudioSector
    let artwork: StudioArtwork
    let color: Color
    var discDiameter: CGFloat = HaloUI.Geometry.haloDiameter
    var innerRadius: CGFloat = 0
    var outerRadius: CGFloat? = nil
    var reduceTransparency: Bool = false

    internal static func usesSoftEdgeMask(
        for shape: StudioTheme.Shape,
        reduceTransparency: Bool
    ) -> Bool {
        !reduceTransparency && (shape == .glass || shape == .classic)
    }

    nonisolated internal static func effectiveOpacity(
        themeOpacity: Double,
        shape: StudioTheme.Shape,
        reduceTransparency: Bool
    ) -> Double {
        let safe = themeOpacity.isFinite ? min(max(themeOpacity, 0), 1) : 1
        return (reduceTransparency && shape == .bubble) ? max(0.96, safe) : safe
    }

    nonisolated internal static func usesOpaqueBubbleBacking(
        for shape: StudioTheme.Shape,
        reduceTransparency: Bool
    ) -> Bool {
        reduceTransparency && shape == .bubble
    }

    nonisolated internal static func bubbleBaseGradientGeometry(
        for sector: StudioSector,
        in rect: CGRect
    ) -> (center: CGPoint, startRadius: CGFloat, endRadius: CGFloat)? {
        guard sector.shape == .bubble,
              !rect.isNull, !rect.isInfinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              rect.width > 0, rect.height > 0 else {
            return nil
        }
        let bubble = sector.bubbleGeometry(in: rect)
        guard bubble.center.x.isFinite, bubble.center.y.isFinite,
              bubble.radius.isFinite, bubble.radius > 0 else {
            return nil
        }
        return (center: bubble.center, startRadius: 0, endRadius: bubble.radius)
    }

    private var safeDiscDiameter: CGFloat {
        (discDiameter.isFinite && discDiameter > 0) ? discDiameter : 0
    }

    private var safeInnerRadius: CGFloat {
        (innerRadius.isFinite && innerRadius > 0) ? innerRadius : 0
    }

    private var effectiveOuterRadius: CGFloat {
        let fallback = safeDiscDiameter / 2
        guard let outerRadius, outerRadius.isFinite, outerRadius > 0 else {
            return fallback
        }
        return outerRadius
    }

    var body: some View {
        let diameter = safeDiscDiameter
        let radius = diameter / 2
        ZStack {
            baseFill(radius: radius)

            if let texture = artwork.texture, diameter > 0 {
                Image(decorative: texture, scale: 1).resizable().scaledToFill()
                    .frame(width: diameter, height: diameter)
                    .clipShape(sector).opacity(0.72)
            }

            sector.fill(
                LinearGradient(colors: [.white.opacity(0.26), .clear, .black.opacity(0.22)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            if sector.shape == .bubble {
                bubbleSpecularOverlay
            }
            let rim = LinearGradient(colors: [.white.opacity(0.60), .white.opacity(0.14)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
            sector.stroke(rim, lineWidth: 0.8)
        }
        .mask {
            if Self.usesSoftEdgeMask(for: sector.shape, reduceTransparency: reduceTransparency) {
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
                            endRadius: max(0, radius)
                        )
                    )
            } else {
                Rectangle()
            }
        }
        .opacity(
            Self.effectiveOpacity(
                themeOpacity: artwork.theme.opacity,
                shape: sector.shape,
                reduceTransparency: reduceTransparency
            )
        )
    }

    @ViewBuilder
    private func baseFill(radius: CGFloat) -> some View {
        let gradStart: CGFloat = safeInnerRadius
        let rawEnd: CGFloat = gradStart > 0 ? effectiveOuterRadius : radius
        let gradEnd: CGFloat = max(gradStart, rawEnd)
        if sector.shape == .bubble {
            if Self.usesOpaqueBubbleBacking(for: sector.shape, reduceTransparency: reduceTransparency) {
                sector.fill(color)
            }
            Canvas { context, size in
                guard let grad = Self.bubbleBaseGradientGeometry(
                    for: sector,
                    in: CGRect(origin: .zero, size: size)
                ) else { return }
                context.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: .white.opacity(0.32), location: 0.0),
                            .init(color: color.opacity(0.62), location: 0.52),
                            .init(color: color.opacity(0.88), location: 1.0),
                        ]),
                        center: grad.center,
                        startRadius: grad.startRadius,
                        endRadius: grad.endRadius
                    )
                )
            }
            .clipShape(sector)
        } else {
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

    private var bubbleSpecularOverlay: some View {
        Canvas { context, size in
            guard size.width.isFinite, size.height.isFinite,
                  size.width > 0, size.height > 0 else { return }
            let bubble = sector.bubbleGeometry(in: CGRect(origin: .zero, size: size))
            let cx = bubble.center.x
            let cy = bubble.center.y
            let r = bubble.radius
            guard cx.isFinite, cy.isFinite, r.isFinite, r > 0 else { return }
            let highlight = CGRect(x: cx - r * 0.58, y: cy - r * 0.64, width: r * 0.68, height: r * 0.42)
            let endRadius = r * 0.42
            guard highlight.origin.x.isFinite, highlight.origin.y.isFinite,
                  highlight.size.width.isFinite, highlight.size.height.isFinite,
                  highlight.midX.isFinite, highlight.midY.isFinite,
                  endRadius.isFinite, endRadius > 0 else { return }
            context.fill(
                Path(ellipseIn: highlight),
                with: .radialGradient(
                    Gradient(colors: [.white.opacity(0.55), .clear]),
                    center: CGPoint(x: highlight.midX, y: highlight.midY),
                    startRadius: 0,
                    endRadius: endRadius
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
            let safeIconSize = (iconSize.isFinite && iconSize > 0) ? iconSize : HaloUI.Geometry.iconSize
            let rawCornerRadius = max(5, round(safeIconSize * 0.24))
            let tileCornerRadius = rawCornerRadius.isFinite ? rawCornerRadius : 5
            let shape = RoundedRectangle(cornerRadius: mount == .drop ? 100 : tileCornerRadius, style: .continuous)
            shape.fill(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.08)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(shape.strokeBorder(.white.opacity(0.52), lineWidth: 0.7))
        }
    }
}
