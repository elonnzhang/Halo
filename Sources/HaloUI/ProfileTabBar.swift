import AppKit
import SwiftUI
import HaloCore

/// Top-strip profile switcher shown above the Halo wheel. Pill-shaped
/// segmented control inside a glass capsule — matches the handoff
/// design's "顶部 Profile 标签" variant. Hides itself when there's
/// only one profile (no point showing a degenerate single-pill
/// switcher).
///
/// Layout: rendered at the top of the panel inside the breathing-room
/// margin (`HaloUI.Geometry.totalDiameter - haloDiameter` / 2). The
/// strip is centred horizontally and sits just above the wheel's
/// outer glow.
struct ProfileTabBar: View {
    let pills: [ProfilePill]
    let activeID: UUID?
    let onSwitch: (UUID) -> Void
    /// Right-click / two-finger tap / ⌃-click on a named (non-ALL) pill,
    /// called with `(profileID, screenPoint)` in Cocoa screen coordinates.
    var onSecondaryClick: ((UUID, CGPoint) -> Void)? = nil
    /// Optional total strip width cap (e.g. `canvasDiameter - 16`) so many
    /// profiles with long names truncate evenly instead of overflowing the
    /// wheel panel.
    var maxWidth: CGFloat? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pillNamespace

    var body: some View {
        // Single profile: no switcher to show. The Tab shortcut is
        // also a no-op in this state.
        if pills.count <= 1 {
            EmptyView()
        } else {
            let activePill = pills.first { $0.id == activeID }
            let hasAll = pills.contains { $0.id == GridProfile.id }
            let namedProfileCount = pills.count - (hasAll ? 1 : 0)
            let maxLabelWidth = Self.maxPillLabelWidth(
                profileCount: namedProfileCount,
                hasAll: hasAll,
                maxBarWidth: maxWidth
            )

            HStack(spacing: 4) {
                ForEach(pills) { pill in
                    pillView(pill, maxLabelWidth: maxLabelWidth)
                }
            }
            .background {
                // Single shared sliding indicator behind all pill labels so
                // the active capsule glides smoothly across pills without
                // ever sliding over neighboring text or dipping in opacity.
                // Under Reduce Motion, per-pill opacity fade handles the
                // highlight instead (no horizontal translation).
                if !reduceMotion, let activePill {
                    Capsule(style: .continuous)
                        .fill(activePill.tint?.swiftUIColor ?? defaultTint)
                        .matchedGeometryEffect(
                            id: "activeProfilePill",
                            in: pillNamespace,
                            isSource: false
                        )
                }
            }
            .padding(4)
            .background(stripBackground)
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: 0.6)
            )
            .animation(
                Animation.Halo.pillSlide(reduceMotion: reduceMotion),
                value: activeID
            )
        }
    }

    @ViewBuilder
    private func pillView(_ pill: ProfilePill, maxLabelWidth: CGFloat) -> some View {
        let isActive = pill.id == activeID
        let isAll = pill.id == GridProfile.id
        let tintColor = pill.tint?.swiftUIColor ?? defaultTint
        let foreground: Color = isActive
            ? (Self.activeForegroundIsLight(for: pill.tint, isDark: colorScheme == .dark)
                ? Color.white
                : Color(white: 0.06))
            : (colorScheme == .dark
                ? Color.white.opacity(0.72)
                : Color.black.opacity(0.62))

        Button {
            onSwitch(pill.id)
        } label: {
            Group {
                if isAll {
                    // Built-in ALL profile renders as a honeycomb SF
                    // Symbol, matching the lens honeycomb it opens and
                    // distinct from named profile pills.
                    Image(systemName: "circle.hexagongrid.fill")
                        .font(.system(size: 12, weight: .medium))
                } else {
                    // Reserve width with a hidden `.semibold` ghost so
                    // toggling active weight (`.medium` ↔ `.semibold`)
                    // never shifts neighboring pills sideways, while
                    // clamping each label to `maxLabelWidth` so long names
                    // truncate cleanly instead of overflowing the panel.
                    Text(pill.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: maxLabelWidth)
                        .hidden()
                        .accessibilityHidden(true)
                        .overlay {
                            Text(pill.name)
                                .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: maxLabelWidth)
                        }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .foregroundStyle(foreground)
            .background {
                if reduceMotion {
                    Capsule(style: .continuous)
                        .fill(isActive ? tintColor : Color.clear)
                } else if isActive {
                    Color.clear
                        .matchedGeometryEffect(
                            id: "activeProfilePill",
                            in: pillNamespace,
                            isSource: true
                        )
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay {
            // Named pills only: ALL has no per-profile actions. The
            // catcher claims secondary clicks alone, so left clicks still
            // reach the Button and switch profiles.
            if !isAll, let onSecondaryClick {
                ProfilePillSecondaryClickCatcher { screenPoint in
                    onSecondaryClick(pill.id, screenPoint)
                }
                .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(Text("Switch to \(pill.name) profile"))
        .accessibilityAddTraits(isActive ? [.isSelected, .isButton] : [.isButton])
    }

    private var stripBackground: some View {
        Group {
            if #available(macOS 26.0, *) {
                Capsule(style: .continuous)
                    .fill(.clear)
                    .glassEffect(.regular, in: Capsule(style: .continuous))
            } else {
                Capsule(style: .continuous)
                    .fill(colorScheme == .dark
                        ? Color.black.opacity(0.38)
                        : Color.white.opacity(0.46))
                    .background(
                        VisualEffectBackground(
                            material: .hudWindow,
                            blendingMode: .behindWindow,
                            state: .active
                        )
                        .clipShape(Capsule(style: .continuous))
                    )
            }
        }
    }

    private var strokeColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.10)
            : Color.white.opacity(0.32)
    }

    /// Fallback pill tint when the profile has no user-chosen colour.
    /// Neutral light grey reads on the glass capsule without claiming
    /// an identity colour for the profile.
    private var defaultTint: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.85)
            : Color.black.opacity(0.78)
    }

    /// Fair per-pill text width cap so multi-profile strips with long names
    /// stay inside `maxBarWidth`. Falls back to `140pt` when unconstrained.
    internal static func maxPillLabelWidth(
        profileCount: Int,
        hasAll: Bool,
        maxBarWidth: CGFloat?
    ) -> CGFloat {
        let defaultCap: CGFloat = 140
        guard let maxBarWidth, maxBarWidth.isFinite, maxBarWidth > 0, profileCount > 0 else {
            return defaultCap
        }
        let outerPadding: CGFloat = 8               // .padding(4) horizontally
        let allPillWidth: CGFloat = hasAll ? 42 : 0 // SF symbol + 24pt padding
        let profileCountF = CGFloat(profileCount)
        let totalPills = profileCountF + (hasAll ? 1 : 0)
        let interPillSpacing = max(0, totalPills - 1) * 4
        let namedPillChrome = profileCountF * 24 // .padding(.horizontal, 12)
        let availableForLabels = maxBarWidth - outerPadding - allPillWidth - interPillSpacing - namedPillChrome
        let perLabel = floor(availableForLabels / profileCountF)
        guard perLabel.isFinite else { return defaultCap }
        return max(20, min(defaultCap, perLabel))
    }

    /// Selects white (`true`) or dark (`false`, `Color(white: 0.06)`) active-pill
    /// ink based on WCAG 2.1 sRGB contrast ratio against the pill background.
    /// When `tint` is `nil`, preserves the default neutral-pill foreground
    /// (`!isDark`: dark ink on `white 0.85` in Dark Mode, white ink on
    /// `black 0.78` in Light Mode).
    internal static func activeForegroundIsLight(for tint: IdentityColor?, isDark: Bool) -> Bool {
        guard let tint else { return !isDark }
        let rgb = tint.toSRGB()
        let luminance = 0.2126 * sRGBToLinear(rgb.r)
            + 0.7152 * sRGBToLinear(rgb.g)
            + 0.0722 * sRGBToLinear(rgb.b)
        let darkInkLuminance = sRGBToLinear(0.06)
        let contrastWithWhite = wcagContrastRatio(1.0, luminance)
        let contrastWithDark = wcagContrastRatio(luminance, darkInkLuminance)
        return contrastWithWhite >= contrastWithDark
    }

    private static func sRGBToLinear(_ channel: Double) -> Double {
        let clamped = max(0.0, min(1.0, channel))
        return clamped <= 0.04045
            ? clamped / 12.92
            : pow((clamped + 0.055) / 1.055, 2.4)
    }

    private static func wcagContrastRatio(_ l1: Double, _ l2: Double) -> Double {
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

/// Transparent AppKit overlay on a named profile pill that claims only
/// secondary clicks (right click, two-finger tap, ⌃-click). Every other
/// event falls through to the SwiftUI `Button` underneath, matching
/// `SecondaryClickCatcher` in `HoneycombLensView.swift`.
struct ProfilePillSecondaryClickCatcher: NSViewRepresentable {
    /// Screen point (Cocoa, y-up) of the secondary click.
    let onSecondaryClick: (CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onSecondaryClick = onSecondaryClick
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.onSecondaryClick = onSecondaryClick
    }

    final class CatcherView: NSView {
        var onSecondaryClick: ((CGPoint) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, Self.isSecondaryClick(event) else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) {
            deliver(event)
        }

        override func mouseDown(with event: NSEvent) {
            // Only ⌃-click reaches here (see `hitTest`).
            deliver(event)
        }

        private func deliver(_ event: NSEvent) {
            let screenPoint = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            onSecondaryClick?(screenPoint)
        }

        static func isSecondaryClick(_ event: NSEvent) -> Bool {
            switch event.type {
            case .rightMouseDown, .rightMouseUp, .rightMouseDragged:
                return true
            case .leftMouseDown:
                return event.modifierFlags.contains(.control)
            default:
                return false
            }
        }
    }
}
