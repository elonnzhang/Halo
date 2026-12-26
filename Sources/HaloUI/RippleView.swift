import SwiftUI
import HaloCore

/// Full-screen identity-color ripple — Halo's signature commit feedback.
/// Per VISUAL §6: 280 → 600pt radius, 0 → 0.12 → 0 opacity, ~180ms ease-out.
public struct RippleView: View {
    let color: IdentityColor
    @State private var expanded = false
    @State private var opacity: Double = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(color: IdentityColor) {
        self.color = color
    }

    nonisolated internal static func initialScale(reduceMotion: Bool) -> CGFloat {
        reduceMotion ? 1.0 : (280.0 / 600.0)
    }

    nonisolated internal static func timings(reduceMotion: Bool) -> (rise: TimeInterval, fade: TimeInterval) {
        reduceMotion ? (0.05, 0.04) : (0.18, 0.06)
    }

    private var currentScale: CGFloat {
        expanded ? 1.0 : Self.initialScale(reduceMotion: reduceMotion)
    }

    public var body: some View {
        RadialGradient(
            gradient: Gradient(colors: [
                color.swiftUIColor(opacity: 0.12),
                color.swiftUIColor(opacity: 0.0),
            ]),
            center: .center,
            startRadius: 0,
            endRadius: 300
        )
        .scaleEffect(currentScale)
        .opacity(opacity)
        .allowsHitTesting(false)
        .task {
            let timing = Self.timings(reduceMotion: reduceMotion)
            withAnimation(.easeOut(duration: timing.rise)) {
                expanded = true
                opacity = 1.0
            }
            try? await Task.sleep(for: .seconds(timing.rise))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: timing.fade)) {
                opacity = 0.0
            }
        }
    }
}
