import AppKit
import SwiftUI
import HaloCore
import HaloUI

struct AboutTab: View {
    private static let githubURL = URL(string: "https://github.com/elonnzhang/Halo")
    private static let licenseURL = URL(string: "https://github.com/elonnzhang/Halo/blob/main/LICENSE")

    @ObservedObject var prefs: AppPreferences
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    @ObservedObject private var diagnosticsState = SettingsDiagnosticsState.shared
    @State private var showingDiagnostics = false
    @State private var exportLogHandle: SettingsDiagnostics.ExportHandle?
    @State private var exportLogTaskID = UUID()

    private var canExportDiagnosticLog: Bool {
        SettingsExportGate.canInitiateExportButton(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            isExporting: diagnosticsState.isExporting
        )
    }

    var body: some View {
        SettingsForm(section: .about) {
            Section {
                VStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 88, height: 88)
                        .accessibilityHidden(true)
                    Text("Halo").font(HaloFont.pageTitle)
                    Text(verbatim: "v" + Halo.version)
                        .font(HaloFont.captionMedium)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text("Radial app launcher for macOS — point a direction, switch apps.")
                        .font(HaloFont.body)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        if let githubURL = Self.githubURL {
                            Link("GitHub", destination: githubURL)
                        }
                        if let licenseURL = Self.licenseURL {
                            Link("License (MIT)", destination: licenseURL)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section {
                LabeledContent(
                    "Swift",
                    value: NSLocalizedString("6.0 · macOS 13+ universal", comment: "About tab runtime summary")
                )
                LabeledContent("Bundle ID", value: Bundle.main.bundleIdentifier ?? "—")
                LabeledContent("Subsystem", value: HaloLog.subsystem)
            }
            .textSelection(.enabled)

            Section("Shortcuts") {
                LabeledContent("Keyboard shortcuts") {
                    Button("View shortcuts…") {
                        guard !showingDiagnostics,
                              ProfileTransferUI.canPresentSettingsModal else { return }
                        SettingsFocusCoordinator.shared.requestShowShortcuts()
                    }
                    .compatGlassButtonStyle()
                    .disabled(showingDiagnostics)
                }
            }

            Section("Diagnostics") {
                LabeledContent("Logs & Insights") {
                    Button("Inspect Logs & Insights…") {
                        guard !showingDiagnostics,
                              ProfileTransferUI.canPresentSettingsModal else { return }
                        showingDiagnostics = true
                    }
                    .compatGlassButtonStyle()
                }
                LabeledContent("Diagnostic log") {
                    Button("Export diagnostic log…") {
                        guard canExportDiagnosticLog else { return }
                        let currentID = UUID()
                        if let handle = SettingsDiagnostics.export(onCleanup: {
                            if exportLogTaskID == currentID {
                                exportLogHandle = nil
                            }
                        }) {
                            exportLogTaskID = currentID
                            exportLogHandle = handle
                        }
                    }
                    .compatGlassButtonStyle()
                    .disabled(!canExportDiagnosticLog)
                }
            }
        }
        .compatOnChange(of: isWindowOpen) { open in
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                teardownTransientState(cancelWindowScopedTasks: true)
            }
        }
        .onDisappear {
            teardownTransientState(
                cancelWindowScopedTasks: SettingsWindowVisibilityPolicy.shouldCancelWindowScopedTaskOnTabDisappear(
                    isWindowOpen: isWindowOpen,
                    isHostToastVisible: SettingsToastCenter.shared.isHostVisible
                )
            )
        }
        .sheet(isPresented: $showingDiagnostics) {
            DiagnosticViewerSheet(
                prefs: prefs,
                usageStore: (NSApp.delegate as? AppDelegate)?.sharedUsageStore,
                isWindowOpen: isWindowOpen,
                isWindowMiniaturized: isWindowMiniaturized,
                isSystemSuspended: isSystemSuspended
            )
        }
    }

    private func teardownTransientState(cancelWindowScopedTasks: Bool) {
        showingDiagnostics = false
        if cancelWindowScopedTasks {
            exportLogHandle?.cancel()
            exportLogHandle = nil
            exportLogTaskID = UUID()
        }
    }
}
