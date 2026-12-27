import SwiftUI

// MARK: - Liquid Glass compatibility shims
//
// macOS 26+ gets the native Liquid Glass controls and surfaces; macOS 13–25
// keeps the bordered / material look each call site had before.

public extension View {
    /// Primary action: `.glassProminent` on macOS 26+, `.borderedProminent` before.
    @ViewBuilder
    func compatGlassProminentButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }

    /// Secondary action: `.glass` on macOS 26+, `.bordered` before.
    @ViewBuilder
    func compatGlassButtonStyle() -> some View {
        if #available(macOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
    }

    /// Glass surface behind the view on macOS 26+; `fallback` filled in
    /// `shape` before. Pass `tint` only when the color carries meaning.
    @ViewBuilder
    func compatGlassBackground<S: Shape>(
        _ fallback: some ShapeStyle = .regularMaterial,
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            // Keep `.glassEffect` tint-free so AppKit off-screen `cacheDisplay`
            // stays clean inside `GlassEffectContainer`; layer any non-nil
            // `tint` as a non-hit-testing fill plate between content and glass.
            background {
                if let tint {
                    shape
                        .fill(tint)
                        .allowsHitTesting(false)
                }
            }
            .glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            compatGlassFallbackBackground(fallback, in: shape, tint: tint)
        }
    }

    /// macOS 13–25 material fallback for `compatGlassBackground`, preserving
    /// any non-nil `tint` plate without hit-testing interference.
    @ViewBuilder
    internal func compatGlassFallbackBackground<S: Shape>(
        _ fallback: some ShapeStyle = .regularMaterial,
        in shape: S,
        tint: Color? = nil
    ) -> some View {
        background {
            ZStack {
                shape.fill(fallback).allowsHitTesting(false)
                if let tint {
                    shape.fill(tint).allowsHitTesting(false)
                }
            }
        }
    }

    /// Groups nearby glass so it samples and morphs together on macOS 26+;
    /// no-op before. Apply it to a single view or to controls already in an
    /// explicit stack: the container lays out loose children itself instead
    /// of leaving them to the enclosing stack.
    @ViewBuilder
    func compatGlassEffectContainer(spacing: CGFloat? = nil) -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
    }

    /// Pins `header` over the top edge of a scrollable view. On macOS 26+
    /// it is the system scroll-edge bar: content scrolls beneath the header
    /// and softens under it with the system scroll edge effect. Before 26
    /// the header stacks above the content, which never passes beneath it.
    /// The softening also needs the binary to record an SDK of 26 or later,
    /// which `scripts/build-app.sh` makes sure of.
    @ViewBuilder
    func compatScrollEdgeBar<Header: View>(
        @ViewBuilder _ header: () -> Header
    ) -> some View {
        if #available(macOS 26.0, *) {
            safeAreaBar(edge: .top, spacing: 0) {
                header()
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            VStack(spacing: 0) {
                header()
                self
            }
        }
    }
}
