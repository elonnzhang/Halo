import AppKit
import SwiftUI
import HaloCore

// MARK: - Corner radius tokens

/// Continuous corner-radius scale shared across Settings and Halo Studio.
/// Nested elements step down concentrically (`inner = max(micro, outer - padding)`),
/// never dropping below `micro` (4pt).
enum SettingsRadius {
    /// Primary outer cards and inspector containers (e.g. Apps hero card, Studio inspector).
    static let outerCard: CGFloat = 16
    /// Secondary grouped cards and floating toast banners.
    static let secondaryCard: CGFloat = 12
    /// Inner rows, chips, editors, and thumbnail tiles.
    static let control: CGFloat = 8
    /// Compact icon tiles (e.g. Settings sidebar badges).
    static let badge: CGFloat = 6
    /// Floor for tightly nested inner corners.
    static let micro: CGFloat = 4

    static func concentric(outer: CGFloat, padding: CGFloat) -> CGFloat {
        max(micro, outer - padding)
    }
}

// MARK: - Shared card surface

/// Standard translucent card surface for Settings cards, with optional
/// ambient profile tinting (used by the Apps hero card).
private struct SettingsCardSurface: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if let tint {
            content
                .background(
                    shape
                        .fill(
                            LinearGradient(
                                gradient: Gradient(colors: [
                                    tint.opacity(0.12),
                                    Color(NSColor.windowBackgroundColor).opacity(0.0),
                                ]),
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .background(
                            shape.fill(Color(NSColor.windowBackgroundColor).opacity(0.5))
                        )
                )
                .overlay(
                    shape.strokeBorder(tint.opacity(0.22), lineWidth: 1)
                )
        } else {
            content
                .background(
                    shape.fill(Color(NSColor.windowBackgroundColor).opacity(0.5))
                )
                .overlay(
                    shape.strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                )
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

// MARK: - Shared diagnostic log export

@MainActor
enum SettingsDiagnostics {
    /// Pulls the last hour of unified-log entries under the Halo subsystem
    /// into `~/Downloads/Halo-diagnostic-<ts>.log`, reveals it in Finder,
    /// and posts non-blocking inline toast feedback.
    static func export(toastCenter: SettingsToastCenter = .shared) {
        do {
            let url = try DiagnosticLog.export()
            NSWorkspace.shared.activateFileViewerSelecting([url])
            toastCenter.show(
                NSLocalizedString(
                    "Diagnostic log exported",
                    comment: "Toast message shown after exporting diagnostic log"
                ),
                systemImage: "checkmark.circle.fill",
                tone: .success,
                duration: 3.5
            )
        } catch {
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
    private var dismissTask: Task<Void, Never>?

    private init() {}

    func show(
        _ message: String,
        systemImage: String = "checkmark.circle.fill",
        tone: SettingsToastItem.Tone = .neutral,
        duration: TimeInterval = 4.0,
        actionTitle: String? = nil,
        action: (@MainActor () -> Void)? = nil
    ) {
        dismissTask?.cancel()
        let item = SettingsToastItem(
            message: message,
            systemImage: systemImage,
            tone: tone,
            actionTitle: actionTitle,
            action: action
        )
        current = item

        let clampedDuration = max(0.5, duration)
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(clampedDuration * 1_000_000_000))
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
        let content = HStack(spacing: 10) {
            Image(systemName: toast.systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(iconColor(for: toast.tone))
                .accessibilityHidden(true)

            Text(toast.message)
                .font(.callout)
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
                    .foregroundStyle(.secondary)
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
        .frame(maxWidth: 440, alignment: .leading)

        if #available(macOS 26.0, *) {
            content
                .background {
                    Color.clear.glassEffect(.regular, in: shape)
                }
                .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.16), radius: 14, y: 5)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        }
    }

    private func iconColor(for tone: SettingsToastItem.Tone) -> Color {
        switch tone {
        case .neutral: .accentColor
        case .success: .green
        case .warning: .orange
        }
    }
}
