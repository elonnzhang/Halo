import SwiftUI

// MARK: - Liquid Glass compatibility shims
//
// macOS 26+ gets the native Liquid Glass controls and surfaces; macOS 13–25
// keeps the bordered / material look each call site had before. Under macOS
// Reduce Transparency, glass surfaces switch to opaque adaptive fills.

/// Adaptive surface tokens for `compatGlassBackground` across standard
/// translucent glass/material, Increase Contrast, and Reduce Transparency.
public struct CompatGlassSurfaceStyle: Equatable, Sendable {
    public let usesOpaqueSurface: Bool
    public let opaqueFillWhite: Double
    public let opaqueFillOpacity: Double
    public let highContrastBackingOpacity: Double
    public let borderOpacity: Double
    public let borderWidth: CGFloat

    public init(
        usesOpaqueSurface: Bool,
        opaqueFillWhite: Double,
        opaqueFillOpacity: Double,
        highContrastBackingOpacity: Double,
        borderOpacity: Double,
        borderWidth: CGFloat
    ) {
        self.usesOpaqueSurface = usesOpaqueSurface
        self.opaqueFillWhite = opaqueFillWhite
        self.opaqueFillOpacity = opaqueFillOpacity
        self.highContrastBackingOpacity = highContrastBackingOpacity
        self.borderOpacity = borderOpacity
        self.borderWidth = borderWidth
    }
}

public enum CompatGlassPolicy {
    public static func usesOpaqueSurface(reduceTransparency: Bool) -> Bool {
        reduceTransparency
    }

    public static func usesGlassEffectContainer(reduceTransparency: Bool) -> Bool {
        !reduceTransparency
    }

    public static func surfaceStyle(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> CompatGlassSurfaceStyle {
        if !reduceTransparency {
            if !highContrast {
                return CompatGlassSurfaceStyle(
                    usesOpaqueSurface: false,
                    opaqueFillWhite: isDark ? 0.16 : 0.95,
                    opaqueFillOpacity: 0.0,
                    highContrastBackingOpacity: 0.0,
                    borderOpacity: 0.0,
                    borderWidth: 0.0
                )
            }
            return CompatGlassSurfaceStyle(
                usesOpaqueSurface: false,
                opaqueFillWhite: isDark ? 0.16 : 0.95,
                opaqueFillOpacity: 0.0,
                highContrastBackingOpacity: isDark ? 0.28 : 0.22,
                borderOpacity: isDark ? 0.56 : 0.46,
                borderWidth: 1.5
            )
        }
        if !highContrast {
            return CompatGlassSurfaceStyle(
                usesOpaqueSurface: true,
                opaqueFillWhite: isDark ? 0.16 : 0.95,
                opaqueFillOpacity: 0.98,
                highContrastBackingOpacity: 0.0,
                borderOpacity: isDark ? 0.22 : 0.16,
                borderWidth: 1.5
            )
        }
        return CompatGlassSurfaceStyle(
            usesOpaqueSurface: true,
            opaqueFillWhite: isDark ? 0.11 : 0.99,
            opaqueFillOpacity: 1.0,
            highContrastBackingOpacity: 0.0,
            borderOpacity: isDark ? 0.62 : 0.52,
            borderWidth: 1.5
        )
    }
}

/// Surface and trailing-divider tokens for the macOS 13–25 / preview
/// `SettingsSidebar` column across standard vibrancy, Reduce Transparency,
/// and Increase Contrast modes.
public struct SettingsSidebarSurfaceStyle: Equatable, Sendable {
    public let usesTranslucentMaterial: Bool
    public let opaqueBackgroundWhite: Double
    public let opaqueBackgroundOpacity: Double
    public let trailingDividerOpacity: Double
    public let trailingDividerWidth: CGFloat

    public init(
        usesTranslucentMaterial: Bool,
        opaqueBackgroundWhite: Double,
        opaqueBackgroundOpacity: Double,
        trailingDividerOpacity: Double,
        trailingDividerWidth: CGFloat
    ) {
        self.usesTranslucentMaterial = usesTranslucentMaterial
        self.opaqueBackgroundWhite = opaqueBackgroundWhite
        self.opaqueBackgroundOpacity = opaqueBackgroundOpacity
        self.trailingDividerOpacity = trailingDividerOpacity
        self.trailingDividerWidth = trailingDividerWidth
    }

    public static func resolve(
        isDark: Bool,
        highContrast: Bool,
        reduceTransparency: Bool
    ) -> SettingsSidebarSurfaceStyle {
        if !reduceTransparency {
            return SettingsSidebarSurfaceStyle(
                usesTranslucentMaterial: true,
                opaqueBackgroundWhite: isDark ? 0.14 : 0.94,
                opaqueBackgroundOpacity: 0.0,
                trailingDividerOpacity: 0.0,
                trailingDividerWidth: 0
            )
        }
        if isDark {
            return SettingsSidebarSurfaceStyle(
                usesTranslucentMaterial: false,
                opaqueBackgroundWhite: highContrast ? 0.11 : 0.14,
                opaqueBackgroundOpacity: 1.0,
                trailingDividerOpacity: highContrast ? 0.42 : 0.18,
                trailingDividerWidth: highContrast ? 1.5 : 1.0
            )
        }
        return SettingsSidebarSurfaceStyle(
            usesTranslucentMaterial: false,
            opaqueBackgroundWhite: highContrast ? 0.97 : 0.94,
            opaqueBackgroundOpacity: 1.0,
            trailingDividerOpacity: highContrast ? 0.36 : 0.14,
            trailingDividerWidth: highContrast ? 1.5 : 1.0
        )
    }
}

private struct CompatGlassEffectContainerModifier: ViewModifier {
    let spacing: CGFloat?
    let reduceTransparencyOverride: Bool?

    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    func body(content: Content) -> some View {
        if !CompatGlassPolicy.usesGlassEffectContainer(reduceTransparency: effectiveReduceTransparency) {
            content
        } else if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// Draws an inner-aligned border of exact visible width `style.borderWidth` on
/// any generic `Shape`. Because `Shape.stroke` centers the stroke on the path
/// and `.clipShape(shape)` removes the outer half, doubling the stroke width
/// renders a crisp `style.borderWidth` inner border with zero bleed outside
/// `shape`.
private struct CompatGlassInnerBorder<S: Shape>: View {
    let shape: S
    let style: CompatGlassSurfaceStyle
    let isDark: Bool

    var body: some View {
        if style.borderWidth > 0 && style.borderOpacity > 0 {
            let borderColor = isDark
                ? Color.white.opacity(style.borderOpacity)
                : Color.black.opacity(style.borderOpacity)
            shape
                .stroke(borderColor, lineWidth: style.borderWidth * 2)
                .clipShape(shape)
                .allowsHitTesting(false)
        }
    }
}

private struct CompatGlassFallbackBackgroundModifier<Fallback: ShapeStyle, S: Shape>: ViewModifier {
    let fallback: Fallback
    let shape: S
    let tint: Color?
    let highContrastOverride: Bool?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var systemColorSchemeContrast

    private var effectiveHighContrast: Bool {
        highContrastOverride ?? (systemColorSchemeContrast == .increased)
    }

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let style = CompatGlassPolicy.surfaceStyle(
            isDark: isDark,
            highContrast: effectiveHighContrast,
            reduceTransparency: false
        )
        content
            .background {
                ZStack {
                    shape.fill(fallback).allowsHitTesting(false)
                    if style.highContrastBackingOpacity > 0 {
                        let backingColor = isDark
                            ? Color.black.opacity(style.highContrastBackingOpacity)
                            : Color.white.opacity(style.highContrastBackingOpacity)
                        shape.fill(backingColor).allowsHitTesting(false)
                    }
                    if let tint {
                        shape.fill(tint).allowsHitTesting(false)
                    }
                }
            }
            .overlay {
                CompatGlassInnerBorder(shape: shape, style: style, isDark: isDark)
            }
    }
}

private struct CompatGlassBackgroundModifier<Fallback: ShapeStyle, S: Shape>: ViewModifier {
    let fallback: Fallback
    let shape: S
    let tint: Color?
    let interactive: Bool
    let reduceTransparencyOverride: Bool?
    let highContrastOverride: Bool?

    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var systemColorSchemeContrast

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    private var effectiveHighContrast: Bool {
        highContrastOverride ?? (systemColorSchemeContrast == .increased)
    }

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let style = CompatGlassPolicy.surfaceStyle(
            isDark: isDark,
            highContrast: effectiveHighContrast,
            reduceTransparency: effectiveReduceTransparency
        )
        if style.usesOpaqueSurface {
            let opaqueFill = Color(.sRGB, white: style.opaqueFillWhite, opacity: style.opaqueFillOpacity)
            content
                .background {
                    ZStack {
                        shape.fill(opaqueFill).allowsHitTesting(false)
                        if let tint {
                            shape.fill(tint).allowsHitTesting(false)
                        }
                    }
                }
                .overlay {
                    CompatGlassInnerBorder(shape: shape, style: style, isDark: isDark)
                }
        } else if #available(macOS 26.0, *) {
            // Keep `.glassEffect` tint-free so AppKit off-screen `cacheDisplay`
            // stays clean inside `GlassEffectContainer`; layer any Increase
            // Contrast backing and non-nil `tint` as non-hit-testing fill
            // plates between content and glass, and draw the inner border
            // outside `.glassEffect`.
            content
                .background {
                    ZStack {
                        if style.highContrastBackingOpacity > 0 {
                            let backingColor = isDark
                                ? Color.black.opacity(style.highContrastBackingOpacity)
                                : Color.white.opacity(style.highContrastBackingOpacity)
                            shape
                                .fill(backingColor)
                                .allowsHitTesting(false)
                        }
                        if let tint {
                            shape
                                .fill(tint)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .glassEffect(.regular.interactive(interactive), in: shape)
                .overlay {
                    CompatGlassInnerBorder(shape: shape, style: style, isDark: isDark)
                }
        } else {
            content
                .compatGlassFallbackBackground(
                    fallback,
                    in: shape,
                    tint: tint,
                    highContrastOverride: effectiveHighContrast
                )
        }
    }
}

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
    /// `shape` before; opaque adaptive fill under Reduce Transparency.
    /// Pass `tint` only when the color carries meaning.
    @ViewBuilder
    func compatGlassBackground<S: Shape>(
        _ fallback: some ShapeStyle = .regularMaterial,
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(
            CompatGlassBackgroundModifier(
                fallback: fallback,
                shape: shape,
                tint: tint,
                interactive: interactive,
                reduceTransparencyOverride: nil,
                highContrastOverride: nil
            )
        )
    }

    /// Internal test hook for exercising `compatGlassBackground` with
    /// deterministic Reduce Transparency and optional Increase Contrast overrides.
    internal func compatGlassBackground<S: Shape>(
        _ fallback: some ShapeStyle = .regularMaterial,
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false,
        reduceTransparencyOverride: Bool,
        highContrastOverride: Bool? = nil
    ) -> some View {
        modifier(
            CompatGlassBackgroundModifier(
                fallback: fallback,
                shape: shape,
                tint: tint,
                interactive: interactive,
                reduceTransparencyOverride: reduceTransparencyOverride,
                highContrastOverride: highContrastOverride
            )
        )
    }

    /// macOS 13–25 material fallback for `compatGlassBackground`, preserving
    /// any non-nil `tint` plate, Increase Contrast backing, and crisp
    /// inner-clipped border without hit-testing interference.
    internal func compatGlassFallbackBackground<S: Shape>(
        _ fallback: some ShapeStyle = .regularMaterial,
        in shape: S,
        tint: Color? = nil,
        highContrastOverride: Bool? = nil
    ) -> some View {
        modifier(
            CompatGlassFallbackBackgroundModifier(
                fallback: fallback,
                shape: shape,
                tint: tint,
                highContrastOverride: highContrastOverride
            )
        )
    }

    /// Groups nearby glass so it samples and morphs together on macOS 26+;
    /// no-op before macOS 26 or when Reduce Transparency is enabled. Apply it
    /// to a single view or to controls already in an explicit stack: the
    /// container lays out loose children itself instead of leaving them to
    /// the enclosing stack.
    func compatGlassEffectContainer(spacing: CGFloat? = nil) -> some View {
        modifier(
            CompatGlassEffectContainerModifier(
                spacing: spacing,
                reduceTransparencyOverride: nil
            )
        )
    }

    /// Internal test hook for exercising `compatGlassEffectContainer` with a
    /// deterministic Reduce Transparency override.
    internal func compatGlassEffectContainer(
        spacing: CGFloat? = nil,
        reduceTransparencyOverride: Bool
    ) -> some View {
        modifier(
            CompatGlassEffectContainerModifier(
                spacing: spacing,
                reduceTransparencyOverride: reduceTransparencyOverride
            )
        )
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
