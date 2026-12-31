import AppKit
import SwiftUI
import HaloCore

public struct StudioBackground: View {
    /// Identity for discrete backdrop transitions. Intentionally excludes
    /// continuous Studio controls (`dim`, `cropX`, `cropY`, gradient color
    /// pickers) so live slider/picker drags stay 60fps without cross-fading.
    internal struct BackdropTransitionKey: Equatable, Hashable {
        let backdrop: StudioTheme.Backdrop
        let pictureID: UUID?
        let imageID: ObjectIdentifier?

        init(artwork: StudioArtwork) {
            let theme = artwork.theme
            self.backdrop = theme.backdrop
            if theme.backdrop == .image {
                self.pictureID = theme.picture
                self.imageID = artwork.image.map(ObjectIdentifier.init)
            } else {
                self.pictureID = nil
                self.imageID = nil
            }
        }
    }

    let artwork: StudioArtwork
    let center: UnitPoint
    let live: Bool
    let animateTransitions: Bool
    let opacityOverride: Double?
    let reduceTransparencyOverride: Bool?
    let prefs: AppPreferences

    public init(
        artwork: StudioArtwork,
        center: UnitPoint = .center,
        live: Bool = false,
        animateTransitions: Bool = true,
        opacityOverride: Double? = nil,
        reduceTransparencyOverride: Bool? = nil,
        prefs: AppPreferences = .shared
    ) {
        self.artwork = artwork
        self.center = center
        self.live = live
        self.animateTransitions = animateTransitions
        self.opacityOverride = opacityOverride
        self.reduceTransparencyOverride = reduceTransparencyOverride
        self.prefs = prefs
    }

    internal var backdropTransitionKey: BackdropTransitionKey {
        BackdropTransitionKey(artwork: artwork)
    }

    internal var observesSharedPreferences: Bool {
        opacityOverride == nil
    }

    nonisolated public static func blurBackdropUsesVisualEffect(reduceTransparency: Bool) -> Bool {
        !reduceTransparency
    }

    nonisolated internal static func effectiveBackdropOpacity(
        for backdrop: StudioTheme.Backdrop,
        opacity: Double,
        reduceTransparency: Bool
    ) -> Double {
        let safe = opacity.isFinite ? min(max(opacity, 0), 1) : 1
        switch backdrop {
        case .transparent:
            return 0
        case .dim:
            return safe
        case .blur, .image, .gradient, .pond, .dawn, .night:
            return reduceTransparency ? max(0.96, safe) : safe
        }
    }

    nonisolated internal static func effectiveDimOpacity(
        for backdrop: StudioTheme.Backdrop,
        dim: Double,
        effectiveBackdropOpacity: Double
    ) -> Double {
        guard backdrop != .transparent else { return 0 }
        let safeDim = dim.isFinite ? min(max(dim, 0), 0.85) : 0
        let safeOpacity = effectiveBackdropOpacity.isFinite ? min(max(effectiveBackdropOpacity, 0), 1) : 0
        return safeDim * safeOpacity
    }

    nonisolated public static func shouldAnimateBackdropTransition(
        from previous: StudioTheme.Backdrop,
        to next: StudioTheme.Backdrop,
        animateTransitions: Bool
    ) -> Bool {
        animateTransitions && previous != .blur && next != .blur
    }

    internal static func transitionAnimation(
        animateTransitions: Bool,
        reduceMotion: Bool
    ) -> Animation? {
        animateTransitions ? Animation.Halo.surface(reduceMotion: reduceMotion) : nil
    }

    public var body: some View {
        if let opacityOverride {
            StudioBackgroundContent(
                artwork: artwork,
                center: center,
                live: live,
                animateTransitions: animateTransitions,
                effectiveOpacity: opacityOverride,
                reduceTransparencyOverride: reduceTransparencyOverride
            )
        } else {
            StudioBackgroundPreferencesReader(
                artwork: artwork,
                center: center,
                live: live,
                animateTransitions: animateTransitions,
                reduceTransparencyOverride: reduceTransparencyOverride,
                prefs: prefs
            )
        }
    }
}

private struct StudioBackgroundPreferencesReader: View {
    let artwork: StudioArtwork
    let center: UnitPoint
    let live: Bool
    let animateTransitions: Bool
    let reduceTransparencyOverride: Bool?
    @ObservedObject var prefs: AppPreferences

    var body: some View {
        StudioBackgroundContent(
            artwork: artwork,
            center: center,
            live: live,
            animateTransitions: animateTransitions,
            effectiveOpacity: prefs.backdropOpacity,
            reduceTransparencyOverride: reduceTransparencyOverride
        )
    }
}

private struct StudioBackgroundContent: View {
    let artwork: StudioArtwork
    let center: UnitPoint
    let live: Bool
    let animateTransitions: Bool
    let effectiveOpacity: Double
    let reduceTransparencyOverride: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @State private var lastBackdrop: StudioTheme.Backdrop

    init(
        artwork: StudioArtwork,
        center: UnitPoint,
        live: Bool,
        animateTransitions: Bool,
        effectiveOpacity: Double,
        reduceTransparencyOverride: Bool? = nil
    ) {
        self.artwork = artwork
        self.center = center
        self.live = live
        self.animateTransitions = animateTransitions
        self.effectiveOpacity = effectiveOpacity
        self.reduceTransparencyOverride = reduceTransparencyOverride
        self._lastBackdrop = State(initialValue: artwork.theme.backdrop)
    }

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    var body: some View {
        let theme = artwork.theme
        let backdropKey = StudioBackground.BackdropTransitionKey(artwork: artwork)
        let transitionAnimation = StudioBackground.transitionAnimation(
            animateTransitions: animateTransitions,
            reduceMotion: reduceMotion
        )
        let animateChange = StudioBackground.shouldAnimateBackdropTransition(
            from: lastBackdrop,
            to: theme.backdrop,
            animateTransitions: animateTransitions
        )
        let effectiveAnimation = animateChange ? transitionAnimation : nil
        let resolvedOpacity = StudioBackground.effectiveBackdropOpacity(
            for: theme.backdrop,
            opacity: effectiveOpacity,
            reduceTransparency: effectiveReduceTransparency
        )
        let resolvedDimOpacity = StudioBackground.effectiveDimOpacity(
            for: theme.backdrop,
            dim: theme.dim,
            effectiveBackdropOpacity: resolvedOpacity
        )

        ZStack {
            ZStack {
                backdropLayer(for: theme, opacity: resolvedOpacity)
                    .id(backdropKey)
                    .transition(animateChange ? .opacity : .identity)
            }
            .animation(effectiveAnimation, value: backdropKey)

            Color.black
                .opacity(resolvedDimOpacity)
                .animation(effectiveAnimation, value: theme.backdrop)
        }
        .compatOnChange(of: theme.backdrop) { next in
            lastBackdrop = next
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func backdropLayer(for theme: StudioTheme, opacity: Double) -> some View {
        switch theme.backdrop {
        case .transparent, .dim:
            Color.clear
        case .blur:
            if StudioBackground.blurBackdropUsesVisualEffect(reduceTransparency: effectiveReduceTransparency) {
                VisualEffectBackground(
                    material: .hudWindow,
                    blendingMode: live ? .behindWindow : .withinWindow,
                    alpha: CGFloat(opacity)
                )
            } else {
                LinearGradient(
                    colors: [
                        Color(.sRGB, red: 0.10, green: 0.11, blue: 0.14),
                        Color(.sRGB, red: 0.06, green: 0.07, blue: 0.09),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .opacity(opacity)
            }
        case .image:
            if let image = artwork.image {
                GeometryReader { proxy in
                    let rect = StudioGeometry.crop(image: CGSize(width: image.width, height: image.height),
                                                   in: proxy.size, x: theme.cropX, y: theme.cropY)
                    Image(decorative: image, scale: 1).resizable().interpolation(.high)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                .clipped()
                .opacity(opacity)
            } else {
                Color.clear
            }
        case .gradient:
            LinearGradient(colors: [Color(studioHex: theme.backgroundColor), Color(studioHex: theme.color)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity(opacity)
        case .pond, .night, .dawn:
            let pond = theme.backdrop == .pond
            let night = theme.backdrop == .night
            let palette = pond ? ["#4A8479", "#174A4C", "#071E2A"] :
                (night ? ["#5B4684", "#24325B", "#0B1226"] : ["#FBD0A0", "#D38792", "#594472"])
            GeometryReader { proxy in
                RadialGradient(colors: palette.map { Color(studioHex: $0) },
                               center: pond ? center : .bottomLeading, startRadius: 0,
                               endRadius: max(proxy.size.width, proxy.size.height) * (pond ? 0.74 : 1.08))
                    .overlay {
                        Canvas { context, size in
                            guard size.width.isFinite, size.height.isFinite,
                                  size.width > 0, size.height > 0 else { return }
                            if pond {
                                drawPond(context, size: size)
                            } else {
                                drawSpecks(context, size: size, stars: night)
                            }
                        }
                    }
            }
            .opacity(opacity)
        }
    }

    private func drawSpecks(_ context: GraphicsContext, size: CGSize, stars: Bool) {
        // Stable deterministic positions avoid reshuffling on hover or edits.
        for i in 1...(stars ? 280 : 64) {
            let x = abs(sin(Double(i) * 47.47)) * size.width
            let y = abs(sin(Double(i) * 11.35)) * size.height
            let radius = CGFloat(i % 4 + 1) * (stars ? 0.55 : 2.3)
            let rect = CGRect(x: x, y: y, width: radius, height: stars ? radius : radius * 0.48)
            context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.12 + Double(i % 7) * 0.08)))
        }
    }

    private func drawPond(_ context: GraphicsContext, size: CGSize) {
        let unit = min(size.width, size.height)
        let point = CGPoint(x: size.width * center.x, y: size.height * center.y)

        // 1. Soft water caustic glow near wheel center + gentle upper-left sky reflection.
        let sheenCenter = CGPoint(x: size.width * 0.34, y: size.height * 0.26)
        let sheenRect = CGRect(x: sheenCenter.x - unit * 0.55, y: sheenCenter.y - unit * 0.42,
                               width: unit * 1.1, height: unit * 0.84)
        context.fill(
            Path(ellipseIn: sheenRect),
            with: .radialGradient(
                Gradient(colors: [Color(studioHex: "#A4DFD2").opacity(0.15), Color(studioHex: "#5CA89B").opacity(0.05), .clear]),
                center: sheenCenter, startRadius: 0, endRadius: unit * 0.52
            )
        )

        // 2. Tapered organic ripples radiating softly from the wheel center.
        for i in 1...10 {
            let t = Double(i) / 10.0
            let radius = unit * (0.23 + pow(Double(i), 1.28) * 0.022)
            let ring = CGRect(x: point.x - radius, y: point.y - radius * 0.92,
                              width: radius * 2, height: radius * 1.84)
            let highlight = 0.13 * (1 - t * 0.78)
            let shadow = 0.06 * (1 - t * 0.7)
            context.stroke(
                Path(ellipseIn: ring),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: Color(studioHex: "#C7F2E6").opacity(highlight), location: 0.0),
                        .init(color: .clear, location: 0.45),
                        .init(color: Color(studioHex: "#04161D").opacity(shadow), location: 0.75),
                        .init(color: Color(studioHex: "#A8DDD1").opacity(highlight * 0.7), location: 1.0),
                    ]),
                    startPoint: CGPoint(x: ring.minX, y: ring.minY),
                    endPoint: CGPoint(x: ring.maxX, y: ring.maxY)
                ),
                lineWidth: max(0.7, 1.35 - t * 0.6)
            )
        }

        // 3. Botanical corner lily pads with lotus notch, underwater shadow, and curved veins.
        let pads: [(origin: CGPoint, scale: CGFloat, notchDeg: Double)] = [
            (CGPoint(x: size.width * 0.03, y: size.height * 0.96), 1.06, -34),
            (CGPoint(x: size.width * 0.93, y: size.height * 1.03), 1.12, -132),
            (CGPoint(x: size.width * 0.21, y: -0.08 * unit), 0.92, 108),
        ]
        for padSpec in pads {
            drawLilyPad(context, origin: padSpec.origin, scale: unit / 580 * padSpec.scale, notchDeg: padSpec.notchDeg)
        }

        // 4. Layered lotus blossom resting on the lower-left pad.
        drawLotusBlossom(context, origin: CGPoint(x: size.width * 0.09, y: size.height * 0.855), scale: unit / 620)
    }

    private func drawLilyPad(_ context: GraphicsContext, origin: CGPoint, scale: CGFloat, notchDeg: Double) {
        var pad = context
        pad.translateBy(x: origin.x, y: origin.y)
        pad.scaleBy(x: scale, y: scale)
        pad.rotate(by: .degrees(notchDeg))

        // Build notched circular pad silhouette.
        var shape = Path()
        shape.move(to: .zero)
        let steps = 56
        let startAngle = 0.20
        let endAngle = 2 * Double.pi - 0.20
        for step in 0...steps {
            let a = startAngle + (endAngle - startAngle) * Double(step) / Double(steps)
            let wave = 1.0 + 0.018 * sin(a * 9)
            shape.addLine(to: CGPoint(x: cos(a) * 104 * wave, y: sin(a) * 97 * wave))
        }
        shape.closeSubpath()

        // Cast soft depth shadow onto the pond water.
        var shadow = pad
        shadow.translateBy(x: 6, y: 10)
        shadow.fill(shape, with: .color(Color(studioHex: "#03141A").opacity(0.36)))

        // Layered botanical fill + subtle sunlit rim.
        pad.fill(
            shape,
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: Color(studioHex: "#4D8567"), location: 0.0),
                    .init(color: Color(studioHex: "#245746"), location: 0.52),
                    .init(color: Color(studioHex: "#0D3530"), location: 1.0),
                ]),
                center: CGPoint(x: -14, y: -12),
                startRadius: 4,
                endRadius: 112
            )
        )
        pad.stroke(shape, with: .color(Color(studioHex: "#A4DFBD").opacity(0.18)), lineWidth: 1.0)

        // Delicate curved botanical veins radiating from pad center.
        for i in 0..<13 {
            let a = startAngle + 0.16 + (endAngle - startAngle - 0.32) * Double(i) / 12.0
            var vein = Path()
            vein.move(to: .zero)
            let ctrl = CGPoint(x: cos(a + 0.07) * 52, y: sin(a + 0.07) * 48)
            let end = CGPoint(x: cos(a) * 94, y: sin(a) * 88)
            vein.addQuadCurve(to: end, control: ctrl)
            pad.stroke(vein, with: .color(Color(studioHex: "#C7F2B4").opacity(0.11)), lineWidth: 0.9)
        }
    }

    private func drawLotusBlossom(_ context: GraphicsContext, origin: CGPoint, scale: CGFloat) {
        var flower = context
        flower.translateBy(x: origin.x, y: origin.y)
        flower.scaleBy(x: scale, y: scale)

        // Soft ambient shadow beneath the lotus.
        flower.fill(
            Path(ellipseIn: CGRect(x: -44, y: -38, width: 92, height: 86)),
            with: .radialGradient(
                Gradient(colors: [Color(studioHex: "#04161A").opacity(0.42), .clear]),
                center: CGPoint(x: 3, y: 5), startRadius: 6, endRadius: 46
            )
        )

        func pointedPetal(length: CGFloat, width: CGFloat) -> Path {
            var p = Path()
            p.move(to: .zero)
            p.addQuadCurve(to: CGPoint(x: 0, y: -length), control: CGPoint(x: -width, y: -length * 0.56))
            p.addQuadCurve(to: .zero, control: CGPoint(x: width, y: -length * 0.56))
            p.closeSubpath()
            return p
        }

        // Outer petals (soft rose-magenta).
        for i in 0..<9 {
            var p = flower
            p.rotate(by: .degrees(Double(i) * 40.0 + 12.0))
            let petal = pointedPetal(length: 44, width: 14)
            p.fill(petal, with: .linearGradient(
                Gradient(colors: [Color(studioHex: "#FBD0E1"), Color(studioHex: "#C45B82"), Color(studioHex: "#873355")]),
                startPoint: CGPoint(x: 0, y: -44), endPoint: .zero))
            p.stroke(petal, with: .color(.white.opacity(0.22)), lineWidth: 0.6)
        }
        // Inner translucent blush petals.
        for i in 0..<7 {
            var p = flower
            p.rotate(by: .degrees(Double(i) * (360.0 / 7.0) - 8.0))
            let petal = pointedPetal(length: 30, width: 11)
            p.fill(petal, with: .linearGradient(
                Gradient(colors: [Color(studioHex: "#FFF0F6"), Color(studioHex: "#F0A2BE")]),
                startPoint: CGPoint(x: 0, y: -30), endPoint: .zero))
        }
        // Warm golden stamen center with soft glow.
        flower.fill(
            Path(ellipseIn: CGRect(x: -10, y: -10, width: 20, height: 20)),
            with: .radialGradient(
                Gradient(colors: [Color(studioHex: "#FFE98A"), Color(studioHex: "#E3A736"), Color(studioHex: "#B8721E").opacity(0.7)]),
                center: .zero, startRadius: 1, endRadius: 10
            )
        )
    }
}

/// Shared by Halo Studio and the launcher backdrop. Reports only tasks submitted
/// from Halo Studio, scoped per profile so switching profiles never leaks status.
@MainActor
public final class StudioActivity: ObservableObject {
    public enum Status: String, Sendable { case running, needsInput, done, failed }

    public struct Entry: Equatable, Sendable {
        public let status: Status
        public let tool: String

        public init(status: Status, tool: String) {
            self.status = status
            self.tool = tool
        }
    }

    @Published public private(set) var status: Status?
    @Published public private(set) var tool = ""
    @Published private var entries: [UUID: Entry] = [:]
    private var activeProfileID: UUID?
    private var publishedProfileID: UUID?

    public init() {}

    public static func shouldReport(isTest: Bool) -> Bool { !isTest }

    public func selectProfile(_ profileID: UUID) {
        activeProfileID = profileID
        publishedProfileID = profileID
        syncPublished(for: profileID)
    }

    public func prune(keeping liveProfileIDs: Set<UUID>) {
        let filtered = entries.filter { liveProfileIDs.contains($0.key) }
        let removedAny = filtered.count != entries.count
        if removedAny {
            entries = filtered
        }
        if let active = activeProfileID, !liveProfileIDs.contains(active) {
            activeProfileID = nil
            publishedProfileID = nil
            setPublished(status: nil, tool: "")
        } else if activeProfileID == nil,
                  let published = publishedProfileID,
                  !liveProfileIDs.contains(published) {
            syncFallbackPublished()
        }
    }

    public func report(_ status: Status?, tool: String, for profileID: UUID? = nil) {
        let target = profileID ?? activeProfileID
        if let target {
            if let status {
                let nextEntry = Entry(status: status, tool: tool)
                if entries[target] != nextEntry {
                    entries[target] = nextEntry
                }
            } else if entries[target] != nil {
                entries.removeValue(forKey: target)
            }

            if let activeProfileID {
                if target == activeProfileID {
                    publishedProfileID = target
                    syncPublished(for: target)
                }
            } else if status != nil {
                publishedProfileID = target
                syncPublished(for: target)
            } else if publishedProfileID == target {
                syncFallbackPublished()
            }
        } else {
            publishedProfileID = nil
            setPublished(status: status, tool: status == nil ? "" : tool)
        }
    }

    public func entry(for profileID: UUID?) -> Entry? {
        if let profileID {
            return entries[profileID]
        }
        guard let status else { return nil }
        return Entry(status: status, tool: tool)
    }

    private func syncPublished(for profileID: UUID? = nil) {
        let id = profileID ?? activeProfileID
        if let id, let entry = entries[id] {
            setPublished(status: entry.status, tool: entry.tool)
        } else {
            setPublished(status: nil, tool: "")
        }
    }

    private func syncFallbackPublished() {
        if let fallback = fallbackEntry() {
            publishedProfileID = fallback.id
            setPublished(status: fallback.entry.status, tool: fallback.entry.tool)
        } else {
            publishedProfileID = nil
            setPublished(status: nil, tool: "")
        }
    }

    private func setPublished(status nextStatus: Status?, tool nextTool: String) {
        if status != nextStatus {
            status = nextStatus
        }
        if tool != nextTool {
            tool = nextTool
        }
    }

    private static func fallbackPriority(for status: Status) -> Int {
        switch status {
        case .running: return 0
        case .needsInput: return 1
        case .done: return 2
        case .failed: return 3
        }
    }

    private func fallbackEntry() -> (id: UUID, entry: Entry)? {
        entries.min { lhs, rhs in
            let lhsPriority = Self.fallbackPriority(for: lhs.value.status)
            let rhsPriority = Self.fallbackPriority(for: rhs.value.status)
            if lhsPriority != rhsPriority {
                return lhsPriority < rhsPriority
            }
            return lhs.key.uuidString < rhs.key.uuidString
        }.map { (id: $0.key, entry: $0.value) }
    }
}

public struct StudioWidgets: View {
    public enum Kind: Hashable, Sendable { case clock, agents }

    internal enum ClockRenderMode: Equatable, Sendable {
        case liveTimeline
        case frozenStatic
    }

    internal static func clockRenderMode(
        isVisible: Bool,
        clockActive: Bool
    ) -> ClockRenderMode? {
        guard isVisible else { return nil }
        return clockActive ? .liveTimeline : .frozenStatic
    }

    /// Lifecycle phase of a widget position update emitted by `StudioWidgets`.
    public enum MovePhase: Equatable, Sendable {
        case dragging
        case finished
        case interrupted
    }

    /// Position update emitted by `StudioWidgets` with both the live dragged
    /// coordinates (`value`) and the legal wheel-avoiding placement (`settled`),
    /// tagged with the drag session's invalidation token.
    public struct MoveEvent: Equatable, Sendable {
        public let kind: Kind
        public let value: StudioTheme.Widget
        public let settled: StudioTheme.Widget
        public let phase: MovePhase
        public let sessionToken: UInt64

        public init(
            kind: Kind,
            value: StudioTheme.Widget,
            settled: StudioTheme.Widget,
            phase: MovePhase,
            sessionToken: UInt64 = 0
        ) {
            self.kind = kind
            self.value = value
            self.settled = settled
            self.phase = phase
            self.sessionToken = sessionToken
        }
    }

    /// High Contrast chrome tokens for `StudioWidgets`'s Clock dwell widget.
    internal struct ClockChromeStyle: Equatable, Sendable {
        let backingOpacity: Double
        let borderOpacity: Double
        let borderWidth: CGFloat
        let usesMediumWeight: Bool
        let shadowOpacity: Double
    }

    /// Resolves backing plate, rim stroke, digit font weight, and shadow opacity
    /// for the Studio Clock dwell widget. Preserves unbacked `.light` digits
    /// when `highContrast == false && reduceTransparency == false`, adds an
    /// opaque dark rounded backing when `reduceTransparency == true`, and adds
    /// a smoked opaque plate, crisp rim border, and `.medium` weight when
    /// `highContrast == true`.
    internal static func clockChromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false
    ) -> ClockChromeStyle {
        if reduceTransparency {
            return ClockChromeStyle(
                backingOpacity: 0.92,
                borderOpacity: highContrast ? 0.72 : 0.36,
                borderWidth: highContrast ? 1.5 : 1.0,
                usesMediumWeight: highContrast,
                shadowOpacity: highContrast ? 0.65 : 0.50
            )
        }
        if !highContrast {
            return ClockChromeStyle(
                backingOpacity: 0.0,
                borderOpacity: 0.0,
                borderWidth: 0.0,
                usesMediumWeight: false,
                shadowOpacity: 0.42
            )
        }
        return ClockChromeStyle(
            backingOpacity: 0.78,
            borderOpacity: 0.72,
            borderWidth: 1.5,
            usesMediumWeight: true,
            shadowOpacity: 0.65
        )
    }

    /// High Contrast and Reduce Transparency chrome tokens for `StudioWidgets.agentPill`.
    internal struct AgentPillChromeStyle: Equatable, Sendable {
        let usesTranslucentMaterial: Bool
        let opaqueBackingOpacity: Double
        let glassBackingOpacity: Double
        let fallbackBackingOpacity: Double
        let borderOpacity: Double
        let borderWidth: CGFloat
        let statusTextOpacity: Double

        /// Effective smoked fill opacity layered as a sibling plate over
        /// tint-free Liquid Glass: preserves the 0.36 standard scrim when
        /// `glassBackingOpacity == 0` and uses the High Contrast / opaque
        /// backing opacity when active.
        var glassFillOpacity: Double {
            glassBackingOpacity > 0 ? glassBackingOpacity : 0.36
        }
    }

    /// High Contrast and Reduce Transparency chrome tokens for Studio's full-screen preview button.
    public struct FullscreenButtonChromeStyle: Equatable, Sendable {
        public let usesTranslucentMaterial: Bool
        public let opaqueFillWhite: Double
        public let glassFillOpacity: Double
        public let fallbackFillOpacity: Double
        public let borderOpacity: Double
        public let borderWidth: CGFloat
        public let shadowOpacity: Double
        public let isInteractiveGlass: Bool

        public init(
            usesTranslucentMaterial: Bool,
            opaqueFillWhite: Double,
            glassFillOpacity: Double,
            fallbackFillOpacity: Double,
            borderOpacity: Double,
            borderWidth: CGFloat,
            shadowOpacity: Double,
            isInteractiveGlass: Bool
        ) {
            self.usesTranslucentMaterial = usesTranslucentMaterial
            self.opaqueFillWhite = opaqueFillWhite
            self.glassFillOpacity = glassFillOpacity
            self.fallbackFillOpacity = fallbackFillOpacity
            self.borderOpacity = borderOpacity
            self.borderWidth = borderWidth
            self.shadowOpacity = shadowOpacity
            self.isInteractiveGlass = isInteractiveGlass
        }
    }

    /// Resolves smoked fill, opaque Reduce Transparency fill, rim border, shadow,
    /// and interactive glass flags for Studio's full-screen toggle button across
    /// all four `(highContrast × reduceTransparency)` accessibility modes.
    public static func fullscreenButtonChromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false
    ) -> FullscreenButtonChromeStyle {
        if reduceTransparency {
            return FullscreenButtonChromeStyle(
                usesTranslucentMaterial: false,
                opaqueFillWhite: highContrast ? 0.06 : 0.12,
                glassFillOpacity: 1.0,
                fallbackFillOpacity: 1.0,
                borderOpacity: highContrast ? 0.85 : 0.45,
                borderWidth: highContrast ? 1.5 : 1.0,
                shadowOpacity: 0.0,
                isInteractiveGlass: false
            )
        }
        if !highContrast {
            return FullscreenButtonChromeStyle(
                usesTranslucentMaterial: true,
                opaqueFillWhite: 0.0,
                glassFillOpacity: 0.26,
                fallbackFillOpacity: 0.56,
                borderOpacity: 0.32,
                borderWidth: 0.9,
                shadowOpacity: 0.35,
                isInteractiveGlass: true
            )
        }
        return FullscreenButtonChromeStyle(
            usesTranslucentMaterial: true,
            opaqueFillWhite: 0.0,
            glassFillOpacity: 0.78,
            fallbackFillOpacity: 0.84,
            borderOpacity: 0.72,
            borderWidth: 1.5,
            shadowOpacity: 0.35,
            isInteractiveGlass: true
        )
    }

    /// Resolves backing, rim stroke, and secondary status ink opacity for the
    /// Studio agent status pill. Preserves the default translucent treatment
    /// when `highContrast == false && reduceTransparency == false`, switches to
    /// an opaque dark capsule when `reduceTransparency == true`, and strengthens
    /// legibility on both Liquid Glass (macOS 26+) and the macOS 13–25 fallback
    /// when `highContrast == true`.
    internal static func agentPillChromeStyle(
        highContrast: Bool,
        reduceTransparency: Bool = false
    ) -> AgentPillChromeStyle {
        if reduceTransparency {
            return AgentPillChromeStyle(
                usesTranslucentMaterial: false,
                opaqueBackingOpacity: 0.96,
                glassBackingOpacity: 0.96,
                fallbackBackingOpacity: 0.96,
                borderOpacity: highContrast ? 0.68 : 0.36,
                borderWidth: highContrast ? 1.5 : 1.0,
                statusTextOpacity: highContrast ? 0.96 : 0.92
            )
        }
        if !highContrast {
            return AgentPillChromeStyle(
                usesTranslucentMaterial: true,
                opaqueBackingOpacity: 0.0,
                glassBackingOpacity: 0.0,
                fallbackBackingOpacity: 0.48,
                borderOpacity: 0.22,
                borderWidth: 0.8,
                statusTextOpacity: 0.88
            )
        }
        return AgentPillChromeStyle(
            usesTranslucentMaterial: true,
            opaqueBackingOpacity: 0.0,
            glassBackingOpacity: 0.78,
            fallbackBackingOpacity: 0.84,
            borderOpacity: 0.68,
            borderWidth: 1.5,
            statusTextOpacity: 0.96
        )
    }

    /// Selects `.behindWindow` for the live backdrop panel (which floats over
    /// desktop content) and `.withinWindow` for the in-window Studio stage
    /// preview so vibrancy composites cleanly against the preview canvas.
    internal static func agentPillFallbackBlendingMode(live: Bool) -> NSVisualEffectView.BlendingMode {
        live ? .behindWindow : .withinWindow
    }

    let theme: StudioTheme
    @ObservedObject var activity: StudioActivity
    let profileID: UUID?
    let blocked: [CGRect]
    let unit: CGFloat
    let focusReset: Int
    let dragInvalidationToken: UInt64
    let live: Bool
    public var clockActive: Bool
    let onMove: ((MoveEvent) -> Void)?
    @State private var origin: StudioTheme.Widget?
    @State private var dragging: Kind?
    @State private var draggingProfileID: UUID?
    @State private var dragSessionToken: UInt64?
    @State private var isDragInvalidated = false
    @State private var activeMoveCallback: ((MoveEvent) -> Void)?
    @State private var frozenClockDate: Date = Date()
    @GestureState private var activeDrag: Kind? = nil
    @FocusState private var focus: Kind?

    public init(theme: StudioTheme, activity: StudioActivity, profileID: UUID? = nil,
                avoidingObstacles: [CGRect], unit: CGFloat = 1, focusReset: Int = 0,
                dragInvalidationToken: UInt64 = 0, live: Bool = false,
                clockActive: Bool = true,
                onMove: ((MoveEvent) -> Void)? = nil) {
        self.theme = theme
        self.activity = activity
        self.profileID = profileID
        self.blocked = avoidingObstacles
        self.unit = unit
        self.focusReset = focusReset
        self.dragInvalidationToken = dragInvalidationToken
        self.live = live
        self.clockActive = clockActive
        self.onMove = onMove
    }

    public init(theme: StudioTheme, activity: StudioActivity, profileID: UUID? = nil,
                avoiding: CGRect, unit: CGFloat = 1, focusReset: Int = 0,
                dragInvalidationToken: UInt64 = 0, live: Bool = false,
                clockActive: Bool = true,
                onMove: ((MoveEvent) -> Void)? = nil) {
        self.init(
            theme: theme,
            activity: activity,
            profileID: profileID,
            avoidingObstacles: [avoiding],
            unit: unit,
            focusReset: focusReset,
            dragInvalidationToken: dragInvalidationToken,
            live: live,
            clockActive: clockActive,
            onMove: onMove
        )
    }

    private var currentEntry: StudioActivity.Entry? { activity.entry(for: profileID) }

    public var body: some View {
        GeometryReader { proxy in
            let area = CGRect(origin: .zero, size: proxy.size)
            let clockBlocked = blocked
            let clockSize = CGSize(width: 166 * unit * theme.clock.scale, height: 72 * unit * theme.clock.scale)
            let clockFrame = theme.clock.visible ? resolvedFrame(theme.clock, kind: .clock, size: clockSize,
                                                                 in: area, avoiding: clockBlocked) : nil
            let agentSize = CGSize(width: 214 * unit * theme.agents.scale, height: 54 * unit * theme.agents.scale)
            let agentBlocked = blocked + [clockFrame].compactMap { $0 }

            ZStack(alignment: .topLeading) {
                Color.clear.allowsHitTesting(false)
                if let clockFrame,
                   let clockMode = Self.clockRenderMode(isVisible: theme.clock.visible, clockActive: clockActive) {
                    switch clockMode {
                    case .liveTimeline:
                        TimelineView(.everyMinute) { context in
                            widget(.clock, theme.clock, frame: clockFrame, area: area, avoiding: clockBlocked, clockDate: context.date) {
                                StudioClockWidget(date: context.date)
                            }
                        }
                    case .frozenStatic:
                        widget(.clock, theme.clock, frame: clockFrame, area: area, avoiding: clockBlocked, clockDate: frozenClockDate) {
                            StudioClockWidget(date: frozenClockDate)
                        }
                    }
                }
                if theme.agents.visible,
                   !theme.waitingOnly || currentEntry?.status == .needsInput || onMove != nil,
                   let rect = resolvedFrame(theme.agents, kind: .agents, size: agentSize,
                                            in: area, avoiding: agentBlocked) {
                    widget(.agents, theme.agents, frame: rect, area: area, avoiding: agentBlocked) {
                        agentPill
                    }
                }
            }
            .compatOnChange(of: activeDrag) { current in
                guard current == nil else { return }
                if isDragInvalidated {
                    clearDragSession(markInvalidated: false)
                    return
                }
                settleInterruptedDrag(
                    in: area,
                    clockSize: clockSize,
                    clockBlocked: clockBlocked,
                    agentSize: agentSize,
                    agentBlocked: agentBlocked
                )
            }
            .compatOnChange(of: onMove == nil) { disabled in
                guard disabled else { return }
                focus = nil
                if isDragInvalidated {
                    let shouldInvalidate = StudioWidgetDragPolicy.shouldInvalidateActiveGesture(
                        isDragging: dragging != nil,
                        hasActiveGesture: activeDrag != nil,
                        wasInvalidated: isDragInvalidated
                    )
                    clearDragSession(markInvalidated: shouldInvalidate)
                    return
                }
                settleInterruptedDrag(
                    in: area,
                    clockSize: clockSize,
                    clockBlocked: clockBlocked,
                    agentSize: agentSize,
                    agentBlocked: agentBlocked,
                    markInvalidated: activeDrag != nil
                )
            }
            .onDisappear {
                focus = nil
                if isDragInvalidated {
                    clearDragSession(markInvalidated: false)
                    return
                }
                settleInterruptedDrag(
                    in: area,
                    clockSize: clockSize,
                    clockBlocked: clockBlocked,
                    agentSize: agentSize,
                    agentBlocked: agentBlocked
                )
            }
        }
        .foregroundStyle(.white)
        .coordinateSpace(name: "studio-widgets")
        .compatOnChange(of: dragInvalidationToken) { _ in
            let shouldInvalidate = StudioWidgetDragPolicy.shouldInvalidateActiveGesture(
                isDragging: dragging != nil,
                hasActiveGesture: activeDrag != nil,
                wasInvalidated: isDragInvalidated
            )
            clearDragSession(markInvalidated: shouldInvalidate)
        }
        .compatOnChange(of: profileID) { _ in
            focus = nil
            let shouldInvalidate = StudioWidgetDragPolicy.shouldInvalidateActiveGesture(
                isDragging: dragging != nil,
                hasActiveGesture: activeDrag != nil,
                wasInvalidated: isDragInvalidated
            )
            clearDragSession(markInvalidated: shouldInvalidate)
        }
        .compatOnChange(of: focusReset) { _ in focus = nil }
        .compatOnChange(of: clockActive) { active in
            if !active {
                frozenClockDate = Date()
            }
        }
    }

    private func clearDragSession(markInvalidated: Bool) {
        isDragInvalidated = markInvalidated
        origin = nil
        dragging = nil
        draggingProfileID = nil
        dragSessionToken = nil
        activeMoveCallback = nil
    }

    private func settleInterruptedDrag(
        in area: CGRect,
        clockSize: CGSize,
        clockBlocked: [CGRect],
        agentSize: CGSize,
        agentBlocked: [CGRect],
        markInvalidated: Bool = false
    ) {
        guard let cancelled = dragging,
              let sessionToken = dragSessionToken,
              !StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                  isInvalidated: isDragInvalidated,
                  sessionToken: sessionToken,
                  currentToken: dragInvalidationToken
              )
        else {
            clearDragSession(markInvalidated: markInvalidated)
            return
        }
        guard let commit = activeMoveCallback ?? onMove, draggingProfileID == profileID else {
            clearDragSession(markInvalidated: markInvalidated)
            return
        }
        let cancelledItem = cancelled == .clock ? theme.clock : theme.agents
        let cancelledSize = cancelled == .clock ? clockSize : agentSize
        let cancelledBlocked = cancelled == .clock ? clockBlocked : agentBlocked
        let settled = StudioGeometry.settledWidget(
            cancelledItem,
            size: cancelledSize,
            in: area,
            avoiding: cancelledBlocked
        )
        clearDragSession(markInvalidated: markInvalidated)
        commit(MoveEvent(
            kind: cancelled,
            value: settled,
            settled: settled,
            phase: .interrupted,
            sessionToken: sessionToken
        ))
    }

    private var agentPill: some View {
        StudioAgentPill(
            toolName: currentEntry?.tool.isEmpty == false ? (currentEntry?.tool ?? "Halo") : "Halo",
            statusColor: statusColor,
            statusText: statusText,
            live: live
        )
    }

    private func resolvedFrame(
        _ item: StudioTheme.Widget,
        kind: Kind,
        size: CGSize,
        in area: CGRect,
        avoiding: [CGRect]
    ) -> CGRect? {
        // While dragging, follow the pointer smoothly inside bounds instead of jumping
        // abruptly to a fallback corner if the pointer brushes the wheel.
        StudioGeometry.widget(item, size: size, in: area, avoiding: dragging == kind ? [] : avoiding)
    }

    private var statusColor: Color {
        switch currentEntry?.status {
        case .needsInput: .orange
        case .running: .green
        case .failed: .red
        case .done: .mint
        case nil: .gray
        }
    }

    private var statusText: Text {
        switch currentEntry?.status {
        case .needsInput: Text("Review draft")
        case .running: Text("Generating…")
        case .failed: Text("Failed")
        case .done: Text("Applied")
        case nil: Text("No active tasks")
        }
    }

    private func accessibilityValue(for kind: Kind, clockDate: Date) -> Text {
        switch kind {
        case .clock:
            return Text(clockDate, style: .time)
        case .agents:
            let toolName = currentEntry?.tool.isEmpty == false ? (currentEntry?.tool ?? "Halo") : "Halo"
            return Text(verbatim: "\(toolName), ") + statusText
        }
    }

    private func widget<Content: View>(_ kind: Kind, _ item: StudioTheme.Widget, frame: CGRect,
                                       area: CGRect, avoiding: [CGRect], clockDate: Date = Date(),
                                       @ViewBuilder content: () -> Content) -> some View {
        let scale = max(0.1, unit * item.scale)
        let isInteractive = onMove != nil
        return content()
            .frame(width: frame.width / scale, height: frame.height / scale)
            .scaleEffect(scale)
            .frame(width: frame.width, height: frame.height)
            .overlay {
                if isInteractive && focus == kind {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                        .padding(-3)
                }
            }
            .contentShape(Rectangle())
            .focusable(isInteractive)
            .focused($focus, equals: kind)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(kind == .clock ? Text("Clock") : Text("Agent status"))
            .accessibilityValue(accessibilityValue(for: kind, clockDate: clockDate))
            .onMoveCommand { direction in
                guard StudioWidgetDragPolicy.canHandleKeyboardMove(
                    isInteractive: isInteractive,
                    isDragging: dragging != nil,
                    hasActiveGesture: activeDrag != nil
                ) else { return }
                let step: CGSize
                switch direction {
                case .up: step = CGSize(width: 0, height: -10)
                case .down: step = CGSize(width: 0, height: 10)
                case .left: step = CGSize(width: -10, height: 0)
                case .right: step = CGSize(width: 10, height: 0)
                default: return
                }
                let start = StudioGeometry.normalizedWidget(item, forFrame: frame, in: area)
                let nudged = StudioGeometry.nudgedWidget(
                    start,
                    by: step,
                    size: frame.size,
                    in: area,
                    avoiding: avoiding
                )
                guard nudged != start else { return }
                onMove?(MoveEvent(
                    kind: kind,
                    value: nudged,
                    settled: nudged,
                    phase: .finished,
                    sessionToken: dragInvalidationToken
                ))
            }
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("studio-widgets"))
                    .updating($activeDrag) { _, state, _ in
                        if isInteractive {
                            state = kind
                        }
                    }
                    .onChanged { drag in
                        guard isInteractive else { return }
                        if StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                            isInvalidated: isDragInvalidated,
                            sessionToken: dragSessionToken,
                            currentToken: dragInvalidationToken
                        ) {
                            clearDragSession(markInvalidated: true)
                            return
                        }
                        let anchor: StudioTheme.Widget
                        let sessionToken: UInt64
                        if let existing = origin,
                           let existingToken = dragSessionToken,
                           dragging == kind,
                           draggingProfileID == profileID {
                            anchor = existing
                            sessionToken = existingToken
                        } else {
                            anchor = StudioGeometry.normalizedWidget(item, forFrame: frame, in: area)
                            sessionToken = dragInvalidationToken
                            origin = anchor
                            dragging = kind
                            draggingProfileID = profileID
                            dragSessionToken = sessionToken
                            activeMoveCallback = onMove
                            focus = kind
                        }
                        let next = StudioGeometry.moved(anchor, by: drag.translation, size: frame.size, area: area.size)
                        let settled = StudioGeometry.settledWidget(next, size: frame.size, in: area, avoiding: avoiding)
                        (activeMoveCallback ?? onMove)?(MoveEvent(
                            kind: kind,
                            value: next,
                            settled: settled,
                            phase: .dragging,
                            sessionToken: sessionToken
                        ))
                    }
                    .onEnded { drag in
                        guard isInteractive,
                              !StudioWidgetDragPolicy.shouldIgnoreDragFrame(
                                  isInvalidated: isDragInvalidated,
                                  sessionToken: dragSessionToken,
                                  currentToken: dragInvalidationToken
                              ),
                              dragging == kind,
                              draggingProfileID == profileID,
                              let anchor = origin,
                              let sessionToken = dragSessionToken
                        else {
                            clearDragSession(markInvalidated: false)
                            return
                        }
                        let commit = activeMoveCallback ?? onMove
                        let dragged = StudioGeometry.moved(anchor, by: drag.translation, size: frame.size, area: area.size)
                        let settled = StudioGeometry.settledWidget(dragged, size: frame.size, in: area, avoiding: avoiding)
                        clearDragSession(markInvalidated: false)
                        commit?(MoveEvent(
                            kind: kind,
                            value: settled,
                            settled: settled,
                            phase: .finished,
                            sessionToken: sessionToken
                        ))
                    }
            )
            .onTapGesture {
                guard isInteractive else { return }
                focus = kind
            }
            .position(x: frame.midX, y: frame.midY)
    }
}

/// Isolated observer view for the Studio clock dwell widget so unrelated
/// `AppPreferences` writes do not re-evaluate `StudioWidgets`'s `GeometryReader`
/// or clock `TimelineView`.
internal struct StudioClockWidget: View {
    let date: Date
    var highContrastOverride: Bool? = nil
    var reduceTransparencyOverride: Bool? = nil
    @ObservedObject private var prefs = AppPreferences.shared
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var effectiveHighContrast: Bool {
        highContrastOverride ?? (prefs.highContrastWheel || colorSchemeContrast == .increased)
    }

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    var body: some View {
        let style = StudioWidgets.clockChromeStyle(
            highContrast: effectiveHighContrast,
            reduceTransparency: effectiveReduceTransparency
        )
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Text(date, style: .time)
            .monospacedDigit()
            .font(.system(size: 46, weight: style.usesMediumWeight ? .medium : .light))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .shadow(color: .black.opacity(style.shadowOpacity), radius: 7, y: 2)
            .padding(.horizontal, style.backingOpacity > 0 ? 14 : 0)
            .padding(.vertical, style.backingOpacity > 0 ? 6 : 0)
            .background {
                if style.backingOpacity > 0 {
                    shape
                        .fill(.black.opacity(style.backingOpacity))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if style.borderWidth > 0 && style.borderOpacity > 0 {
                    shape
                        .strokeBorder(.white.opacity(style.borderOpacity), lineWidth: style.borderWidth)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// Isolated observer view for the Studio agent status pill so unrelated
/// `AppPreferences` writes do not re-evaluate `StudioWidgets`'s `GeometryReader`
/// or clock `TimelineView`.
internal struct StudioAgentPill: View {
    let toolName: String
    let statusColor: Color
    let statusText: Text
    let live: Bool
    var highContrastOverride: Bool? = nil
    var reduceTransparencyOverride: Bool? = nil
    @ObservedObject private var prefs = AppPreferences.shared
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var effectiveHighContrast: Bool {
        highContrastOverride ?? (prefs.highContrastWheel || colorSchemeContrast == .increased)
    }

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    var body: some View {
        let style = StudioWidgets.agentPillChromeStyle(
            highContrast: effectiveHighContrast,
            reduceTransparency: effectiveReduceTransparency
        )
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let pillContent = HStack(spacing: 8) {
            Circle().fill(statusColor).frame(width: 8, height: 8)
            Text(toolName)
                .fontWeight(.medium)
                .foregroundStyle(.white)
            Spacer(minLength: 6)
            statusText.foregroundStyle(.white.opacity(style.statusTextOpacity))
        }
        .font(.system(size: 13.5))
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .padding(.horizontal, 14)
        .frame(height: 50)

        Group {
            if !style.usesTranslucentMaterial {
                pillContent
                    .background {
                        shape
                            .fill(Color(.sRGB, red: 0.11, green: 0.12, blue: 0.15, opacity: style.opaqueBackingOpacity))
                            .allowsHitTesting(false)
                    }
            } else if #available(macOS 26.0, *) {
                // Apply `.glassEffect(.regular, in: shape)` directly on the pill
                // `HStack` (tint-free so AppKit off-screen `cacheDisplay` stays
                // clean) and layer the smoked scrim or High Contrast backing plate
                // between content and glass.
                pillContent
                    .background {
                        shape
                            .fill(.black.opacity(style.glassFillOpacity))
                            .allowsHitTesting(false)
                    }
                    .glassEffect(.regular, in: shape)
            } else {
                pillContent
                    .background {
                        ZStack {
                            VisualEffectBackground(
                                material: .hudWindow,
                                blendingMode: StudioWidgets.agentPillFallbackBlendingMode(live: live),
                                state: .active
                            )
                            .clipShape(shape)
                            .allowsHitTesting(false)
                            shape
                                .fill(.black.opacity(style.fallbackBackingOpacity))
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .overlay(
            shape
                .strokeBorder(.white.opacity(style.borderOpacity), lineWidth: style.borderWidth)
                .allowsHitTesting(false)
        )
    }
}

/// Pure gesture-coalescing and interrupted-drag settlement policy shared
/// between `StudioWidgets`, `StudioStage`, and `StudioModel`.
public enum StudioWidgetDragPolicy {
    public enum InterruptedSettleAction: Equatable, Sendable {
        case ignore
        case settleLive
        case settleSuspendedInPlace
        case settleClosedInPlace
    }

    /// True when `gestureKey` identifies an active Studio widget drag gesture.
    nonisolated public static func isWidgetMoveGestureKey(_ gestureKey: String?) -> Bool {
        guard let gestureKey else { return false }
        return gestureKey == StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: true)
            || gestureKey == StudioWindowLifecyclePolicy.widgetMoveGestureKey(isClock: false)
    }

    /// Whether an interruption (Immersive preview, miniaturize, or system
    /// lock/sleep) should immediately end the active continuous gesture.
    /// Non-widget gestures (sliders, color pickers, petal handles) end
    /// immediately; active widget drags remain open until `StudioWidgets`
    /// settles outside the wheel safe area so drag + settle stay one Undo step.
    nonisolated public static func shouldEndGestureOnInterruption(
        activeGestureKey: String?
    ) -> Bool {
        activeGestureKey != nil && !isWidgetMoveGestureKey(activeGestureKey)
    }

    /// Whether entering Immersive preview should immediately end the active
    /// continuous gesture. Non-widget gestures (sliders, petal handles) end
    /// immediately; active widget drags remain open until `StudioWidgets`
    /// settles outside the wheel safe area so drag + settle stay one Undo step.
    nonisolated public static func shouldEndGestureOnImmersiveChange(
        isImmersive: Bool,
        activeGestureKey: String?
    ) -> Bool {
        isImmersive && shouldEndGestureOnInterruption(activeGestureKey: activeGestureKey)
    }

    /// Whether `StudioStage` should vend an interactive move callback.
    /// Returning `false` on Immersive entry, window close, miniaturization,
    /// or system suspend ensures `StudioWidgets` settles any in-flight clock
    /// or agent drag.
    nonisolated public static func isInteractiveMoveEnabled(
        isImmersive: Bool,
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        !isImmersive && isWindowOpen && !isMiniaturized && !isSystemSuspended
    }

    /// Guards widget moves against cross-profile writes and busy editor states.
    nonisolated public static func shouldAcceptMove(
        targetProfileID: UUID,
        currentProfileID: UUID,
        isProfileLoaded: Bool,
        isLoading: Bool,
        isSaving: Bool
    ) -> Bool {
        !isLoading && !isSaving && isProfileLoaded && targetProfileID == currentProfileID
    }

    /// Determines how `StudioModel` commits an interrupted widget drag
    /// settlement depending on profile validity, window open state, and
    /// paused/suspended state.
    nonisolated public static func interruptedSettleAction(
        targetProfileID: UUID,
        currentProfileID: UUID,
        isProfileLoaded: Bool,
        isLoading: Bool,
        isSaving: Bool,
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> InterruptedSettleAction {
        guard shouldAcceptMove(
            targetProfileID: targetProfileID,
            currentProfileID: currentProfileID,
            isProfileLoaded: isProfileLoaded,
            isLoading: isLoading,
            isSaving: isSaving
        ) else {
            return .ignore
        }
        guard isWindowOpen else {
            return .settleClosedInPlace
        }
        if isMiniaturized || isSystemSuspended {
            return .settleSuspendedInPlace
        }
        return .settleLive
    }

    public enum PreActionDragResolution: Equatable, Sendable {
        /// No active widget drag is in progress; proceed without altering drag state.
        case none
        /// Settle the dragged widget in place to its last legal wheel-avoiding
        /// placement (without adding a second Undo step) and invalidate the
        /// active drag session so trailing gesture frames are ignored.
        case settleInPlaceAndInvalidate
        /// End the active widget drag gesture and invalidate the active drag
        /// session without altering coordinates.
        case invalidateOnly
    }

    /// Returns `true` when an in-flight widget drag gesture has already been
    /// invalidated (for example by mid-drag Apply, Export, Undo/Redo, or Revert)
    /// so `StudioWidgets` drops all trailing `onChanged`, `onEnded`, and
    /// interrupted-settle frames from that physical gesture until it finishes.
    nonisolated public static func shouldIgnoreDragFrame(
        isInvalidated: Bool,
        sessionToken: UInt64?,
        currentToken: UInt64
    ) -> Bool {
        if isInvalidated { return true }
        if let sessionToken, sessionToken != currentToken { return true }
        return false
    }

    /// Returns `true` when a widget drag callback's session token matches
    /// `StudioModel`'s current invalidation token. Stale callbacks emitted
    /// before SwiftUI re-renders a bumped `dragInvalidationToken` are rejected
    /// before mutating `draft.theme` or Undo history.
    nonisolated public static func shouldAcceptDragSession(
        sessionToken: UInt64,
        currentToken: UInt64
    ) -> Bool {
        sessionToken == currentToken
    }

    /// Whether bumping `dragInvalidationToken` or switching profiles should
    /// suppress further frames from the current physical drag gesture until it
    /// finishes. Preserves an existing invalidation latch (`wasInvalidated`) so
    /// subsequent token bumps or profile changes cannot clear suppression
    /// mid-gesture.
    nonisolated public static func shouldInvalidateActiveGesture(
        isDragging: Bool,
        hasActiveGesture: Bool,
        wasInvalidated: Bool = false
    ) -> Bool {
        isDragging || hasActiveGesture || wasInvalidated
    }

    /// Whether keyboard arrow nudging (`.onMoveCommand`) may move a widget.
    /// Suppressed while any pointer drag session is active so keyboard nudges
    /// cannot emit `.finished` mid-drag and diverge `StudioWidgets`/`StudioModel`.
    nonisolated public static func canHandleKeyboardMove(
        isInteractive: Bool,
        isDragging: Bool,
        hasActiveGesture: Bool
    ) -> Bool {
        isInteractive && !isDragging && !hasActiveGesture
    }

    /// Determines how `StudioModel` resolves an in-progress widget drag before
    /// executing a snapshotting or state-replacing action (Apply, Export,
    /// Undo/Redo, Revert, Preset/Forge, Import, Generate, or profile switch).
    nonisolated public static func preActionDragResolution(
        hasActiveWidgetDrag: Bool,
        hasPendingSettledPlacement: Bool,
        activeGestureKey: String?
    ) -> PreActionDragResolution {
        guard hasActiveWidgetDrag || isWidgetMoveGestureKey(activeGestureKey) else {
            return .none
        }
        return hasPendingSettledPlacement ? .settleInPlaceAndInvalidate : .invalidateOnly
    }

    /// Whether `StudioModel.history(redo:)` should execute `draft.undo()` /
    /// `draft.redo()` after pre-action drag settlement. When an active widget
    /// drag snapped back to its pre-drag origin and collapsed its own undo
    /// snapshot during settlement, a single `⌘Z` has already undone that drag
    /// and must not pop an older history entry as well.
    nonisolated public static func shouldExecuteHistoryStep(
        redo: Bool,
        didSettleCollapseDragUndo: Bool
    ) -> Bool {
        redo || !didSettleCollapseDragUndo
    }

    /// Whether a widget move update may replace the active theme without
    /// recording a new Undo snapshot.
    nonisolated public static func shouldCoalesceWithoutNewUndoStep(
        phase: StudioWidgets.MovePhase,
        gestureKey: String,
        activeGestureKey: String?
    ) -> Bool {
        switch phase {
        case .interrupted:
            return true
        case .dragging, .finished:
            return activeGestureKey == gestureKey
        }
    }
}
