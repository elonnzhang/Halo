import AppKit
import SwiftUI
import HaloCore

struct AboutTab: View {
    @ObservedObject var prefs: AppPreferences
    @State private var showingDiagnostics = false

    var body: some View {
        VStack(spacing: 0) {
            SettingsPageHeader(.about)
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .frame(width: 100, height: 100)
                            .accessibilityHidden(true)
                        Text("Halo").font(.largeTitle.bold())
                        Text(verbatim: "v" + Halo.version)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text("Radial app launcher for macOS — point a direction, switch apps.")
                            .multilineTextAlignment(.center)
                        HStack(spacing: 12) {
                            Link("GitHub", destination: URL(string: "https://github.com/elonnzhang/Halo")!)
                            Link("License (MIT)", destination: URL(string: "https://github.com/elonnzhang/Halo/blob/main/LICENSE")!)
                        }
                    }

                    GroupBox {
                        VStack(spacing: 10) {
                            metadata("Swift", "6.0 · macOS 13+ universal")
                            Divider()
                            metadata("Bundle ID", Bundle.main.bundleIdentifier ?? "—")
                            Divider()
                            metadata("Subsystem", HaloLog.subsystem)
                        }
                        .padding(10)
                        .textSelection(.enabled)
                    }

                    HStack(spacing: 10) {
                        Button("Inspect Logs & Insights…") { showingDiagnostics = true }
                        Button("Export diagnostic log…") { SettingsDiagnostics.export() }
                    }
                }
                .frame(maxWidth: 480)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $showingDiagnostics) {
            DiagnosticViewerSheet(prefs: prefs)
        }
    }

    private func metadata(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }
}
