import AppKit
import SwiftUI
import HaloCore

/// One-shot tip shown the first time the user summons Halo. Renders as
/// a **small floating chip positioned next to Halo**, not as a
/// full-screen overlay — Halo is already at the cursor, so the tip
/// should be there too rather than fixed at screen centre. The chip ignores
/// pointer events so the user can drive Halo without the tip getting
/// in the way; it auto-dismisses after `displaySeconds` or when Halo
/// itself closes (caller invokes `dismiss()` on commit / cancel).
@MainActor
public final class OnboardingOverlay {
    public static let defaultsKey = "halo.onboarding.shown"
    public static let displaySeconds: TimeInterval = 8

    private var window: NSPanel?
    private var presentationGeneration: UInt64 = 0
    private var isDismissing: Bool = false
    private var autoDismissWorkItem: DispatchWorkItem?

    public init() {}

    public static var hasBeenShown: Bool {
        UserDefaults.standard.bool(forKey: defaultsKey)
    }

    static func entranceDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0.05 : 0.18
    }

    /// Exit is intentionally shorter than entrance (0.11s ease-in vs 0.18s
    /// ease-out; 0.04s under Reduce Motion) so dismissal feels crisp.
    static func dismissDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0.04 : 0.11
    }

    /// Show the tip beside the Halo panel. Auto-dismisses after
    /// `displaySeconds`. Records a UserDefaults flag so it only ever
    /// appears once.
    public func showIfNeeded(over panel: NSWindow, trigger: DoubleTapTrigger = AppPreferences.shared.doubleTapTrigger) {
        guard !Self.hasBeenShown else { return }
        present(over: panel, trigger: trigger)
        UserDefaults.standard.set(true, forKey: Self.defaultsKey)
    }

    public func dismiss() {
        guard let panel = window, !isDismissing else { return }
        isDismissing = true
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil

        let generation = presentationGeneration
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration = Self.dismissDuration(reduceMotion: reduceMotion)

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                panel.orderOut(nil)
                guard let self, self.presentationGeneration == generation else { return }
                if self.window === panel {
                    self.window = nil
                    self.isDismissing = false
                }
            }
        })
    }

    func present(over halo: NSWindow, trigger: DoubleTapTrigger) {
        // Tear down any prior or mid-dismiss panel before bumping the
        // generation so an in-flight fade completion cannot race with the
        // new presentation.
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil
        window?.orderOut(nil)
        window = nil
        isDismissing = false
        presentationGeneration &+= 1
        let generation = presentationGeneration

        let chipSize = NSSize(width: 368, height: 86)
        let panelMargin: CGFloat = 50
        let panelSize = NSSize(
            width: chipSize.width + 2 * panelMargin,
            height: chipSize.height + 2 * panelMargin
        )
        let frame = chipFrame(forHalo: halo.frame,
                              on: halo.screen ?? NSScreen.main,
                              chipSize: chipSize,
                              panelSize: panelSize)

        let w = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        w.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        // Pass clicks through to Halo underneath — the tip is purely
        // informational, not interactive.
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.contentView = NSHostingView(rootView: OnboardingChip(gestureFlow: trigger.gestureFlowHint))
        w.alphaValue = 0
        w.orderFrontRegardless()
        window = w

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Self.entranceDuration(reduceMotion: reduceMotion)
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            w.animator().alphaValue = 1
        }

        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.presentationGeneration == generation else { return }
                self.dismiss()
            }
        }
        autoDismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.displaySeconds, execute: workItem)
    }

    /// Position the chip just below Halo by default; flip above when
    /// Halo is near the bottom of the screen. Math is done in *chip*
    /// coordinates and converted to panel coordinates at the end so the
    /// chip's visible centre sits at the same place regardless of how
    /// much padding the panel carries for its shadow.
    private func chipFrame(
        forHalo haloFrame: NSRect,
        on screen: NSScreen?,
        chipSize: NSSize,
        panelSize: NSSize
    ) -> NSRect {
        let screenFrame = screen?.visibleFrame ?? .zero
        let gap: CGFloat = 18

        // Where the chip's centre should land.
        var chipCenterX = haloFrame.midX
        var chipCenterY = haloFrame.minY - chipSize.height / 2 - gap

        // Flip above if the chip wouldn't fit below.
        if chipCenterY - chipSize.height / 2 < screenFrame.minY + 8 {
            chipCenterY = haloFrame.maxY + chipSize.height / 2 + gap
        }
        // Clamp the chip itself to the visible screen.
        let chipMinCenterX = screenFrame.minX + chipSize.width / 2 + 8
        let chipMaxCenterX = screenFrame.maxX - chipSize.width / 2 - 8
        chipCenterX = max(chipMinCenterX, min(chipMaxCenterX, chipCenterX))

        // Convert centre to panel origin (chip is centred inside the panel).
        let panelOrigin = NSPoint(
            x: chipCenterX - panelSize.width / 2,
            y: chipCenterY - panelSize.height / 2
        )
        return NSRect(origin: panelOrigin, size: panelSize)
    }
}

// MARK: - SwiftUI chip

struct OnboardingChip: View {
    let gestureFlow: String
    private let isHighContrastOverride: Bool?

    @State private var appear = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let cornerRadius: CGFloat = 12

    init(gestureFlow: String, isHighContrast: Bool? = nil) {
        self.gestureFlow = gestureFlow
        self.isHighContrastOverride = isHighContrast
    }

    private var effectiveHighContrast: Bool {
        isHighContrastOverride
            ?? (AppPreferences.shared.highContrastWheel || colorSchemeContrast == .increased)
    }

    static func entryDuration(reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0.05 : 0.22
    }

    static func initialOffsetY(reduceMotion: Bool) -> CGFloat {
        reduceMotion ? 0 : -4
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let rimColor: Color = effectiveHighContrast
            ? (isDark ? .white.opacity(0.60) : .black.opacity(0.48))
            : Color.primary.opacity(0.10)
        let rimWidth: CGFloat = effectiveHighContrast ? 1.25 : 0.6

        // ZStack with the RoundedRectangle as the *bottom* fill is more
        // reliable than `.background(_:).clipShape(_:)` on Liquid Glass —
        // the latter can leak its material a fraction past the clipping
        // path at certain DPIs, showing the visible square panel edge.
        ZStack {
            chipBackground(isDark: isDark)
            chipContent
            chipShape
                .strokeBorder(rimColor, lineWidth: rimWidth)
        }
        .frame(width: 368, height: 86)
        // Two-layer shadow: a tight contact shadow + a much softer halo
        // that fades to transparent over 30+ points. The host panel has
        // 50pt of margin around the chip so the halo has room to die out
        // before it hits the panel's rectangular edge.
        .shadow(color: .black.opacity(effectiveHighContrast ? 0.26 : 0.16), radius: 4, x: 0, y: 2)
        .shadow(color: .black.opacity(effectiveHighContrast ? 0.20 : 0.12), radius: 22, x: 0, y: 10)
        // Outer container — centred in the larger panel.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(appear ? 1 : 0)
        .offset(y: appear ? 0 : Self.initialOffsetY(reduceMotion: reduceMotion))
        .onAppear {
            withAnimation(.easeOut(duration: Self.entryDuration(reduceMotion: reduceMotion))) {
                appear = true
            }
        }
    }

    private var chipShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    /// Dual-branch glass surface per Halo's Liquid Glass rules:
    /// - macOS 26+: native `.glassEffect(.regular, in: chipShape)` with no
    ///   `.ultraThinMaterial` stacked underneath; High Contrast adds a crisp
    ///   backing plate so text stays legible against vivid wallpapers.
    /// - macOS 13–25: AppKit `VisualEffectBackground(.hudWindow, .behindWindow, .active)`
    ///   clipped to `chipShape` plus a theme tint fill so the non-activating
    ///   panel never flattens its blur.
    @ViewBuilder
    private func chipBackground(isDark: Bool) -> some View {
        if #available(macOS 26.0, *) {
            ZStack {
                chipShape
                    .fill(.clear)
                    .glassEffect(.regular, in: chipShape)
                if effectiveHighContrast {
                    chipShape
                        .fill(isDark ? Color.black.opacity(0.72) : Color.white.opacity(0.86))
                }
            }
        } else {
            ZStack {
                VisualEffectBackground(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    state: .active
                )
                .clipShape(chipShape)
                chipShape
                    .fill(legacyTintFill(isDark: isDark))
            }
        }
    }

    private func legacyTintFill(isDark: Bool) -> Color {
        if effectiveHighContrast {
            return isDark ? Color.black.opacity(0.78) : Color.white.opacity(0.90)
        }
        return isDark ? Color.black.opacity(0.38) : Color.white.opacity(0.46)
    }

    private var chipContent: some View {
        let secondaryStyle: Color = effectiveHighContrast
            ? Color.primary.opacity(0.85)
            : Color.secondary

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(gestureFlow)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            HStack(spacing: 6) {
                Text("Center / ESC")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(effectiveHighContrast ? 0.16 : 0.10))
                    )
                    .overlay {
                        if effectiveHighContrast {
                            Capsule(style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.35), lineWidth: 0.7)
                        }
                    }
                    .foregroundStyle(secondaryStyle)
                Text("cancel · digit keys jump · hold 2nd press")
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryStyle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 368, height: 86, alignment: .leading)
    }
}
