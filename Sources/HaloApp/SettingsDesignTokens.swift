import AppKit
import SwiftUI
import HaloCore
import HaloUI

// MARK: - Typography scale (Golden Gate native hierarchy)

/// Semantic typography tokens shared across Settings, sheets, and secondary
/// windows. Avoids scattered magic `.system(size: ...)` declarations.
enum HaloFont {
    /// Page header title (e.g. "Apps & Profiles").
    static let pageTitle: Font = .system(size: 22, weight: .bold)
    /// One-line description directly beneath a page header title.
    static let pageSubtitle: Font = .system(size: 13, weight: .regular)
    /// Modal sheet header title.
    static let sheetTitle: Font = .system(size: 15, weight: .semibold)
    /// Card or grouped section title.
    static let sectionTitle: Font = .system(size: 13, weight: .semibold)
    /// Standard setting row label and body copy.
    static let body: Font = .system(size: 13, weight: .regular)
    /// Emphasized inline controls, profile chips, and list row titles.
    static let bodyMedium: Font = .system(size: 13, weight: .medium)
    /// Secondary descriptions, hints, and metadata.
    static let caption: Font = .system(size: 12, weight: .regular)
    /// Emphasized compact labels, pills, and sub-controls.
    static let captionMedium: Font = .system(size: 12, weight: .medium)
    /// Small uppercase section headers, badges, and footnotes.
    static let micro: Font = .system(size: 11, weight: .medium)
    /// Semibold micro header or badge text.
    static let microSemibold: Font = .system(size: 11, weight: .semibold)
    /// Monospaced metadata (bundle IDs, dimensions, shortcut previews).
    static let monoCaption: Font = .system(size: 11, weight: .medium, design: .monospaced)
}

// MARK: - Corner radius tokens

/// Continuous corner-radius scale shared across Settings, sheets, and Studio.
/// Nested elements step down concentrically (`inner = max(micro, outer - padding)`),
/// never dropping below `micro` (4pt).
enum SettingsRadius {
    /// Primary outer cards and inspector containers.
    static let outerCard: CGFloat = 16
    /// Secondary grouped cards, preview stages, and floating toast banners.
    static let secondaryCard: CGFloat = 12
    /// Inner rows, chips, editors, and thumbnail tiles.
    static let control: CGFloat = 8
    /// Compact icon tiles and status pills.
    static let badge: CGFloat = 6
    /// Floor for tightly nested inner corners.
    static let micro: CGFloat = 4

    static func concentric(outer: CGFloat, padding: CGFloat) -> CGFloat {
        max(micro, outer - padding)
    }
}

// MARK: - Page layout & surface tokens (macOS 27 Golden Gate native)

/// Shared page geometry and adaptive surface tokens so custom grouped cards
/// align cleanly with native `Form(.grouped)` sections in both Light and Dark mode.
enum SettingsLayout {
    /// Leading/trailing inset of grouped `Form` sections in the detail pane.
    static let pageInset: CGFloat = 27
    /// Widest the detail content grows on every page.
    static let pageMaxWidth: CGFloat = 760
    /// Standard horizontal padding inside grouped cards and rows.
    static let cardHorizontalPadding: CGFloat = 16
    /// Standard vertical padding inside grouped setting rows.
    static let rowVerticalPadding: CGFloat = 11
    /// Minimum row height for grouped setting rows.
    static let rowMinHeight: CGFloat = 44

    /// Crisp adaptive surface fill for grouped cards: bright, high-readability
    /// elevated card on Light mode; subtle elevated slate on Dark mode.
    static let groupFill = adaptive(
        light: NSColor.white.withAlphaComponent(0.76),
        dark: NSColor.white.withAlphaComponent(0.055),
        highContrastLight: NSColor.white.withAlphaComponent(0.94),
        highContrastDark: NSColor.white.withAlphaComponent(0.11)
    )

    /// Subtle elevated fill for neutral pills, chips, and inner sub-cards.
    static let controlFill = adaptive(
        light: NSColor.white.withAlphaComponent(0.68),
        dark: NSColor.white.withAlphaComponent(0.08),
        highContrastLight: NSColor.white.withAlphaComponent(0.90),
        highContrastDark: NSColor.white.withAlphaComponent(0.14)
    )

    /// Hover fill for neutral pills and interactive rows.
    static let controlHoverFill = adaptive(
        light: NSColor.white.withAlphaComponent(0.90),
        dark: NSColor.white.withAlphaComponent(0.13),
        highContrastLight: NSColor.white.withAlphaComponent(0.98),
        highContrastDark: NSColor.white.withAlphaComponent(0.20)
    )

    /// Crisp 1px structural hairline around grouped cards and pills.
    static let groupStroke = adaptive(
        light: NSColor.black.withAlphaComponent(0.085),
        dark: NSColor.white.withAlphaComponent(0.12),
        highContrastLight: NSColor.black.withAlphaComponent(0.42),
        highContrastDark: NSColor.white.withAlphaComponent(0.48)
    )

    /// Hairline divider between rows inside a grouped card.
    static let rowDivider = adaptive(
        light: NSColor.black.withAlphaComponent(0.065),
        dark: NSColor.white.withAlphaComponent(0.08),
        highContrastLight: NSColor.black.withAlphaComponent(0.28),
        highContrastDark: NSColor.white.withAlphaComponent(0.32)
    )

    /// Subtle grounding shadow for light cards and elevated stages.
    static let cardShadow = adaptive(
        light: NSColor.black.withAlphaComponent(0.045),
        dark: NSColor.black.withAlphaComponent(0.24)
    )

    /// WCAG-AA / WCAG-AAA adaptive warning foreground ink across Light, Dark,
    /// and Increased Contrast appearances (inline advisories, conflict pills,
    /// missing-app badges, and log warnings). Uses deep legible amber-brown
    /// (>5.5:1 standard, >8.2:1 HC) on light macOS Settings surfaces and warm
    /// luminous amber (>8.2:1 standard, >9.9:1 HC) on dark surfaces.
    static let warningInk: Color = adaptive(
        light: NSColor(srgbRed: 0.60, green: 0.30, blue: 0.00, alpha: 1.0),
        dark: NSColor(srgbRed: 1.00, green: 0.72, blue: 0.25, alpha: 1.0),
        highContrastLight: NSColor(srgbRed: 0.45, green: 0.22, blue: 0.00, alpha: 1.0),
        highContrastDark: NSColor(srgbRed: 1.00, green: 0.82, blue: 0.38, alpha: 1.0)
    )

    /// WCAG-AA / WCAG-AAA adaptive success foreground ink across Light, Dark,
    /// and Increased Contrast appearances (toasts, import/doctor health states,
    /// and open-app badges), matching `PracticePalette.hit` and
    /// `ActionEditorSheet.TestFeedback.succeeded`.
    static let successInk: Color = adaptive(
        light: NSColor(srgbRed: 0.05, green: 0.45, blue: 0.20, alpha: 1.0),
        dark: NSColor(srgbRed: 0.22, green: 0.82, blue: 0.46, alpha: 1.0),
        highContrastLight: NSColor(srgbRed: 0.03, green: 0.36, blue: 0.15, alpha: 1.0),
        highContrastDark: NSColor(srgbRed: 0.34, green: 0.90, blue: 0.55, alpha: 1.0)
    )

    private static func adaptive(
        light: NSColor,
        dark: NSColor,
        highContrastLight: NSColor? = nil,
        highContrastDark: NSColor? = nil
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .accessibilityHighContrastVibrantDark,
                .accessibilityHighContrastDarkAqua,
                .accessibilityHighContrastVibrantLight,
                .accessibilityHighContrastAqua,
                .darkAqua,
                .vibrantDark,
                .aqua,
                .vibrantLight,
            ])
            switch match {
            case .accessibilityHighContrastVibrantDark,
                 .accessibilityHighContrastDarkAqua:
                return highContrastDark ?? dark
            case .accessibilityHighContrastVibrantLight,
                 .accessibilityHighContrastAqua:
                return highContrastLight ?? light
            case .darkAqua, .vibrantDark:
                return dark
            default:
                return light
            }
        })
    }
}

// MARK: - Shared card & stage surfaces

/// Standard crisp grouped card surface for Settings cards and modal sub-cards.
private struct SettingsCardSurface: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = colorScheme == .dark
        let isIncreasedContrast = colorSchemeContrast == .increased
        let style = SettingsCardSurfaceStyle.resolve(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency,
            hasTint: tint != nil
        )
        if style.usesOpaqueBase {
            let opaqueBase = Color(.sRGB, white: style.opaqueFillWhite, opacity: style.opaqueFillOpacity)
            if let tint {
                content
                    .background {
                        ZStack {
                            shape.fill(opaqueBase).allowsHitTesting(false)
                            shape
                                .fill(
                                    LinearGradient(
                                        gradient: Gradient(colors: [
                                            tint.opacity(style.tintOverlayOpacity),
                                            Color.clear,
                                        ]),
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay(
                        shape.strokeBorder(
                            tint.opacity(style.tintBorderOpacity),
                            lineWidth: style.borderWidth
                        )
                        .allowsHitTesting(false)
                    )
                    .shadow(color: SettingsLayout.cardShadow, radius: 5, y: 1)
            } else {
                let borderColor = isDark
                    ? Color.white.opacity(style.borderOpacity)
                    : Color.black.opacity(style.borderOpacity)
                content
                    .background(shape.fill(opaqueBase).allowsHitTesting(false))
                    .overlay(
                        shape.strokeBorder(
                            borderColor,
                            lineWidth: style.borderWidth
                        )
                        .allowsHitTesting(false)
                    )
                    .shadow(color: SettingsLayout.cardShadow, radius: 4, y: 1)
            }
        } else if let tint {
            content
                .background(
                    shape
                        .fill(
                            LinearGradient(
                                gradient: Gradient(colors: [
                                    tint.opacity(style.tintOverlayOpacity),
                                    Color.clear,
                                ]),
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .background(shape.fill(SettingsLayout.groupFill))
                )
                .overlay(
                    shape.strokeBorder(
                        tint.opacity(style.tintBorderOpacity),
                        lineWidth: style.borderWidth
                    )
                    .allowsHitTesting(false)
                )
                .shadow(color: SettingsLayout.cardShadow, radius: 5, y: 1)
        } else {
            content
                .background(shape.fill(SettingsLayout.groupFill))
                .overlay(
                    shape.strokeBorder(
                        SettingsLayout.groupStroke,
                        lineWidth: style.borderWidth
                    )
                    .allowsHitTesting(false)
                )
                .shadow(color: SettingsLayout.cardShadow, radius: 4, y: 1)
        }
    }
}

extension View {
    func settingsCardSurface(
        cornerRadius: CGFloat = SettingsRadius.secondaryCard,
        tint: Color? = nil
    ) -> some View {
        modifier(SettingsCardSurface(cornerRadius: cornerRadius, tint: tint))
    }
}

/// Dark smoked architectural stage behind the miniature wheel preview in
/// Settings → Apps & Profiles. Gives the translucent radial wheel consistent
/// contrast and specular presence regardless of Light/Dark appearance or
/// desktop wallpaper behind the Settings window.
struct HaloWheelStageSurface: View {
    var tint: Color? = nil
    var cornerRadius: CGFloat = SettingsRadius.secondaryCard
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let style = PracticeChromeStyle.wheelStageSurface(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        ZStack {
            if style.usesFlatOpaquePlate {
                shape.fill(
                    Color(
                        .sRGB,
                        red: style.plateRed,
                        green: style.plateGreen,
                        blue: style.plateBlue,
                        opacity: 1.0
                    )
                )
            } else {
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.20, green: 0.22, blue: 0.26),
                            Color(red: 0.13, green: 0.145, blue: 0.175),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }

            // Soft radial top sheen mirroring overhead studio light.
            if style.showsRadialSheen {
                shape.fill(
                    RadialGradient(
                        colors: [
                            Color.white.opacity(style.radialSheenOpacity),
                            Color.clear,
                        ],
                        center: UnitPoint(x: 0.5, y: 0.12),
                        startRadius: 12,
                        endRadius: 280
                    )
                )
            }

            // Whisper of the active profile's ambient tint, restrained so
            // icons and wheel contrast stay sharp.
            if style.showsAmbientTintGlow, let tint {
                shape.fill(
                    RadialGradient(
                        colors: [
                            tint.opacity(style.ambientTintGlowOpacity),
                            Color.clear,
                        ],
                        center: .center,
                        startRadius: 20,
                        endRadius: 240
                    )
                )
            }

            // Crisp inner hairline rim (solid elevated border under Reduce
            // Transparency; top-lit gradient hairline otherwise).
            if style.usesSolidBorder {
                shape.strokeBorder(
                    (style.borderUsesLightInk ? Color.white : Color.black)
                        .opacity(style.borderOpacity),
                    lineWidth: style.borderWidth
                )
            } else {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(style.borderOpacity),
                            Color.white.opacity(style.borderMidOpacity),
                            (style.borderBottomUsesLightInk ? Color.white : Color.black)
                                .opacity(style.borderBottomOpacity),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: style.borderWidth
                )
            }
        }
        .shadow(
            color: style.shadowOpacity > 0 ? Color.black.opacity(style.shadowOpacity) : .clear,
            radius: style.shadowRadius,
            y: style.shadowY
        )
    }
}

// MARK: - Grouped card & row primitives

/// Unified grouped container matching native `Form(.grouped)` card rhythm.
struct SettingsGroupedCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: SettingsRadius.secondaryCard, style: .continuous))
        .settingsCardSurface()
    }
}

/// Hairline separator aligned to grouped setting row insets.
struct SettingsRowDivider: View {
    var inset: CGFloat = SettingsLayout.cardHorizontalPadding

    var body: some View {
        Rectangle()
            .fill(SettingsLayout.rowDivider)
            .frame(height: 0.75)
            .padding(.leading, inset)
    }
}

/// Standard key-value row inside `SettingsGroupedCard`: title + optional
/// subtitle on the left, control on the right.
struct SettingsCardRow<Control: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey?
    let control: Control

    init(
        _ title: LocalizedStringKey,
        subtitle: LocalizedStringKey? = nil,
        @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.subtitle = subtitle
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(HaloFont.body)
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(HaloFont.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
        }
        .padding(.horizontal, SettingsLayout.cardHorizontalPadding)
        .padding(.vertical, SettingsLayout.rowVerticalPadding)
        .frame(minHeight: SettingsLayout.rowMinHeight)
    }
}

// MARK: - Unified sheet chrome

/// Shared modal sheet top bar so every sheet in Halo uses one header rhythm.
struct HaloSheetHeader<Leading: View, Trailing: View>: View {
    let title: LocalizedStringKey
    let subtitle: String?
    let leading: Leading
    let trailing: Trailing

    init(
        _ title: LocalizedStringKey,
        subtitle: String? = nil,
        @ViewBuilder leading: () -> Leading = { EmptyView() },
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(HaloFont.sheetTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(HaloFont.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }
}

/// Shared modal sheet bottom action bar.
struct HaloSheetFooter<Leading: View, Trailing: View>: View {
    let leading: Leading
    let trailing: Trailing

    init(
        @ViewBuilder leading: () -> Leading = { EmptyView() },
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            leading
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
}

// MARK: - Section icon & empty state

/// Monochrome Golden Gate section glyph used in the Settings sidebar.
struct SettingsSectionBadge: View {
    let section: SettingsSection
    var isSelected: Bool = false
    var size: CGFloat = 15

    var body: some View {
        Image(systemName: section.systemImage)
            .font(.system(size: size, weight: isSelected ? .semibold : .regular))
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .frame(width: 20, height: 20, alignment: .center)
            .accessibilityHidden(true)
    }
}

/// Centered placeholder for an empty list or detail: icon, title, optional
/// message and optional actions.
struct SettingsEmptyState<Actions: View>: View {
    let systemImage: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey?
    let actions: Actions

    init(
        systemImage: String,
        title: LocalizedStringKey,
        message: LocalizedStringKey? = nil,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(HaloFont.sectionTitle)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(HaloFont.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }
            actions
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Shared diagnostic log export

@MainActor
final class SettingsDiagnosticsState: ObservableObject {
    static let shared = SettingsDiagnosticsState()

    @Published private(set) var isExporting: Bool = false

    private init() {}

    fileprivate func setExporting(_ value: Bool) {
        guard isExporting != value else { return }
        isExporting = value
    }
}

@MainActor
enum SettingsDiagnostics {
    private static var exportGate = SettingsExportGate()

    @MainActor
    fileprivate final class ExportSession {
        let token: UUID
        private var onCleanup: (@MainActor () -> Void)?
        private var didInvokeCleanup = false

        init(token: UUID, onCleanup: (@MainActor () -> Void)?) {
            self.token = token
            self.onCleanup = onCleanup
        }

        func releaseGateAndCleanup() {
            SettingsDiagnostics.exportGate.release(token: token)
            SettingsDiagnosticsState.shared.setExporting(SettingsDiagnostics.exportGate.isBusy)
            guard !didInvokeCleanup else { return }
            didInvokeCleanup = true
            let cleanup = onCleanup
            onCleanup = nil
            cleanup?()
        }
    }

    /// Cancellable handle returned by `SettingsDiagnostics.runExport` and
    /// `SettingsDiagnostics.export`.
    /// Calling `cancel()` cancels the underlying `Task` and synchronously
    /// releases the export gate and runs the cleanup hook (idempotently) so a
    /// subsequent export can begin immediately without waiting for any detached
    /// worker to unwind.
    @MainActor
    final class ExportHandle {
        let task: Task<Void, Never>
        private let session: ExportSession

        fileprivate init(task: Task<Void, Never>, session: ExportSession) {
            self.task = task
            self.session = session
        }

        func cancel() {
            task.cancel()
            session.releaseGateAndCleanup()
        }
    }

    /// Runs `DiagnosticLog.export()` off the main actor under a token-scoped
    /// re-entrancy gate so Settings and Diagnostics sheet exports never race
    /// on the same timestamped destination file, while cancelled sessions
    /// release the gate promptly without a late-unwinding worker clearing a
    /// newer session's token. Returns `nil` if an export is already active.
    @discardableResult
    static func runExport(
        onCleanup: (@MainActor () -> Void)? = nil,
        completion: @escaping @MainActor (Result<URL, Error>) -> Void
    ) -> ExportHandle? {
        startExport(onCleanup: onCleanup, completion: completion)
    }

    private static func startExport(
        onCleanup: (@MainActor () -> Void)?,
        completion: @escaping @MainActor (Result<URL, Error>) -> Void
    ) -> ExportHandle? {
        guard let token = exportGate.tryBegin() else { return nil }
        SettingsDiagnosticsState.shared.setExporting(exportGate.isBusy)
        let session = ExportSession(token: token, onCleanup: onCleanup)

        let task = Task { @MainActor in
            defer {
                session.releaseGateAndCleanup()
            }
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) {
                Result<URL, Error> {
                    try Task.checkCancellation()
                    return try DiagnosticLog.export()
                }
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
                SettingsExportGate.performOnMainActor {
                    session.releaseGateAndCleanup()
                }
            }
            guard !Task.isCancelled, exportGate.isActive(token: token) else { return }
            completion(result)
        }
        return ExportHandle(task: task, session: session)
    }

    /// Pulls Halo's rolling log files into `~/Downloads/Halo-diagnostic-<ts>.log`
    /// off the main actor, reveals the file in Finder, and posts non-blocking
    /// inline toast feedback.
    @discardableResult
    static func export(
        toastCenter: SettingsToastCenter = .shared,
        onCleanup: (@MainActor () -> Void)? = nil
    ) -> ExportHandle? {
        guard SettingsWindowVisibilityPolicy.canInitiateDiagnosticLogExport(
            isWindowOpen: toastCenter.isHostVisible,
            isMiniaturized: toastCenter.isHostMiniaturized,
            isSystemSuspended: toastCenter.isHostSystemSuspended,
            hasActiveModalWindow: NSApp?.modalWindow != nil
        ) else { return nil }
        let startEpoch = toastCenter.hostSessionEpoch
        let registrationID = UUID()
        guard let handle = startExport(
            onCleanup: {
                toastCenter.unregisterWindowScopedTask(id: registrationID)
                onCleanup?()
            },
            completion: { result in
                guard SettingsWindowVisibilityPolicy.shouldDeliverExportFeedback(
                    isTaskCancelled: Task.isCancelled,
                    isMatchingTaskID: true,
                    isWindowOpen: toastCenter.isHostVisible,
                    startEpoch: startEpoch,
                    currentEpoch: toastCenter.hostSessionEpoch
                ) else { return }
                switch result {
                case .success(let url):
                    if SettingsWindowVisibilityPolicy.shouldRevealExportInFinder(
                        isWindowOpen: toastCenter.isHostVisible,
                        isMiniaturized: toastCenter.isHostMiniaturized,
                        isSystemSuspended: toastCenter.isHostSystemSuspended
                    ) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    toastCenter.show(
                        NSLocalizedString(
                            "Diagnostic log exported",
                            comment: "Toast message shown after exporting diagnostic log"
                        ),
                        systemImage: "checkmark.circle.fill",
                        tone: .success,
                        duration: 3.5
                    )
                case .failure(let error):
                    let message = String(
                        format: NSLocalizedString(
                            "Could not export diagnostic log: %@",
                            comment: "Toast message shown when diagnostic log export fails"
                        ),
                        error.localizedDescription
                    )
                    toastCenter.show(
                        message,
                        systemImage: "exclamationmark.triangle.fill",
                        tone: .warning,
                        duration: 5.0
                    )
                }
            }
        ) else { return nil }
        toastCenter.registerWindowScopedTask(id: registrationID) {
            handle.cancel()
        }
        return handle
    }
}

// MARK: - Inline Settings toast

struct SettingsToastItem: Identifiable, Equatable {
    enum Tone: Equatable {
        case neutral
        case success
        case warning
    }

    let id: UUID
    let message: String
    let systemImage: String
    let tone: Tone
    let actionTitle: String?
    let action: (@MainActor () -> Void)?

    init(
        id: UUID = UUID(),
        message: String,
        systemImage: String,
        tone: Tone,
        actionTitle: String? = nil,
        action: (@MainActor () -> Void)? = nil
    ) {
        self.id = id
        self.message = message
        self.systemImage = systemImage
        self.tone = tone
        self.actionTitle = actionTitle
        self.action = action
    }

    static func == (lhs: SettingsToastItem, rhs: SettingsToastItem) -> Bool {
        lhs.id == rhs.id
            && lhs.message == rhs.message
            && lhs.systemImage == rhs.systemImage
            && lhs.tone == rhs.tone
            && lhs.actionTitle == rhs.actionTitle
    }
}

@MainActor
final class SettingsToastCenter: ObservableObject {
    static let shared = SettingsToastCenter()

    @Published private(set) var current: SettingsToastItem?
    @Published private(set) var isHostVisible: Bool = false
    @Published private(set) var isHostMiniaturized: Bool = false
    @Published private(set) var isHostSystemSuspended: Bool = false
    private(set) var hostSessionEpoch: UInt64 = 0
    private var dismissTask: Task<Void, Never>?
    private var windowScopedTasks: [UUID: @MainActor () -> Void] = [:]

    private init() {}

    func setHostVisible(_ visible: Bool) {
        if isHostVisible != visible {
            isHostVisible = visible
        }
        if isHostMiniaturized {
            isHostMiniaturized = false
        }
        if isHostSystemSuspended {
            isHostSystemSuspended = false
        }
        if !visible {
            hostSessionEpoch &+= 1
            dismiss()
            cancelWindowScopedTasks()
        }
    }

    func setHostMiniaturized(_ miniaturized: Bool) {
        let next = isHostVisible ? miniaturized : false
        guard isHostMiniaturized != next else { return }
        isHostMiniaturized = next
    }

    func setHostSystemSuspended(_ suspended: Bool) {
        let next = isHostVisible ? suspended : false
        guard isHostSystemSuspended != next else { return }
        isHostSystemSuspended = next
    }

    /// Registers a cancellation closure for an async task that may outlive its
    /// presenting sheet while the Settings window remains open, ensuring the
    /// task is cancelled immediately if the Settings window closes.
    @discardableResult
    func registerWindowScopedTask(
        id: UUID = UUID(),
        cancel: @escaping @MainActor () -> Void
    ) -> UUID {
        guard isHostVisible else {
            cancel()
            return id
        }
        windowScopedTasks[id] = cancel
        return id
    }

    func unregisterWindowScopedTask(id: UUID) {
        windowScopedTasks.removeValue(forKey: id)
    }

    private func cancelWindowScopedTasks() {
        guard !windowScopedTasks.isEmpty else { return }
        let tasks = windowScopedTasks
        windowScopedTasks.removeAll()
        for cancel in tasks.values {
            cancel()
        }
    }

    func show(
        _ message: String,
        systemImage: String = "checkmark.circle.fill",
        tone: SettingsToastItem.Tone = .neutral,
        duration: TimeInterval = 4.0,
        actionTitle: String? = nil,
        action: (@MainActor () -> Void)? = nil
    ) {
        guard SettingsWindowVisibilityPolicy.shouldPresentToast(isWindowOpen: isHostVisible) else {
            return
        }
        dismissTask?.cancel()
        let item = SettingsToastItem(
            message: message,
            systemImage: systemImage,
            tone: tone,
            actionTitle: actionTitle,
            action: action
        )
        current = item

        let clampedDuration = duration.isFinite ? min(max(0.5, duration), 60.0) : 4.0
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(clampedDuration))
            guard !Task.isCancelled else { return }
            if self?.current?.id == item.id {
                self?.current = nil
            }
        }
    }

    func performAction() {
        guard let action = current?.action else { return }
        dismiss()
        action()
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        current = nil
    }
}

struct SettingsToastOverlay: View {
    @ObservedObject var center: SettingsToastCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        Group {
            if let toast = center.current {
                toastCard(toast)
                    .id(toast.id)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: .bottom).combined(with: .opacity),
                                removal: .opacity
                            )
                    )
            }
        }
        .animation(
            reduceMotion
                ? .easeOut(duration: 0.12)
                : .spring(response: 0.28, dampingFraction: 0.86),
            value: center.current?.id
        )
    }

    @ViewBuilder
    private func toastCard(_ toast: SettingsToastItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: SettingsRadius.secondaryCard, style: .continuous)
        let isIncreasedContrast = colorSchemeContrast == .increased
        let isDark = colorScheme == .dark
        let backingColor: Color = isDark ? .black : .white
        let borderColor: Color = isIncreasedContrast
            ? (isDark ? .white.opacity(0.60) : .black.opacity(0.48))
            : SettingsLayout.groupStroke
        let shadowOpacity: Double = isIncreasedContrast ? 0.24 : 0.14

        let content = CappedWidthLayout(maxWidth: 440) {
            HStack(spacing: 10) {
                Image(systemName: toast.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(iconColor(for: toast.tone))
                    .accessibilityHidden(true)

                Text(toast.message)
                    .font(HaloFont.body)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let actionTitle = toast.actionTitle, toast.action != nil {
                    Button(actionTitle) {
                        center.performAction()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    center.dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isIncreasedContrast ? .primary : .secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
                .accessibilityLabel(Text("Dismiss"))
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 9)
        }

        let surfaceStyle = OnboardingGeometry.appGlassSurfaceStyle(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        )
        if !surfaceStyle.usesTranslucentGlass {
            let opaqueBase: Color = isDark
                ? (isIncreasedContrast ? Color(white: 0.10) : Color(white: 0.16))
                : Color.white
            let rtBorderColor: Color = isIncreasedContrast
                ? (isDark ? .white.opacity(0.65) : .black.opacity(0.55))
                : (isDark ? .white.opacity(0.24) : .black.opacity(0.18))
            content
                .background(
                    shape
                        .fill(opaqueBase.opacity(surfaceStyle.opaqueBackingOpacity))
                        .allowsHitTesting(false)
                )
                .overlay(
                    shape.strokeBorder(rtBorderColor, lineWidth: surfaceStyle.borderWidth)
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(shadowOpacity), radius: 12, y: 4)
        } else if #available(macOS 26.0, *) {
            content
                .background {
                    if isIncreasedContrast {
                        shape
                            .fill(backingColor.opacity(isDark ? 0.76 : 0.88))
                            .allowsHitTesting(false)
                    }
                }
                .glassEffect(.regular, in: shape)
                .overlay(
                    shape.strokeBorder(borderColor, lineWidth: isIncreasedContrast ? 1.5 : 0.75)
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(shadowOpacity), radius: 12, y: 4)
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(.regularMaterial)
                        if isIncreasedContrast {
                            shape
                                .fill(backingColor.opacity(isDark ? 0.78 : 0.90))
                                .allowsHitTesting(false)
                        }
                    }
                }
                .overlay(
                    shape.strokeBorder(borderColor, lineWidth: isIncreasedContrast ? 1.5 : 1)
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(shadowOpacity), radius: 12, y: 4)
        }
    }

    private func iconColor(for tone: SettingsToastItem.Tone) -> Color {
        switch tone {
        case .neutral: .accentColor
        case .success: SettingsLayout.successInk
        case .warning: SettingsLayout.warningInk
        }
    }
}
