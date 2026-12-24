import AppKit
import SwiftUI
import HaloCore
import HaloUI

@MainActor
final class StudioWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: StudioModel

    init(prefs: AppPreferences, storage: StudioStorage, activity: StudioActivity,
         snapshot: @escaping (BindingProfile) -> WheelSlotSnapshot,
         applied: @escaping (UUID, StudioArtwork) -> Void) {
        model = StudioModel(prefs: prefs, storage: storage, activity: activity, snapshot: snapshot, applied: applied)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1140, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = NSLocalizedString("Halo Studio", comment: "Theme editor title")
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = .fullScreenPrimary
        window.delegate = self
        let host = NSHostingController(rootView: StudioEditor(model: model, prefs: prefs) { [weak self] in
            self?.window.toggleFullScreen(nil)
        })
        host.sizingOptions = []
        window.contentViewController = host
        window.contentMinSize = NSSize(width: 900, height: 600)
        window.setContentSize(NSSize(width: 1140, height: 760))
        window.center()
    }

    func show() {
        if !window.isVisible { model.open(activeProfileID: model.prefs.activeProfileID) }
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
    }

    func windowWillEnterFullScreen(_ notification: Notification) { model.immersive = true }
    func windowWillExitFullScreen(_ notification: Notification) { model.immersive = false }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { model.immersive = false }
    func windowShouldClose(_ sender: NSWindow) -> Bool { !model.saving }

    func windowWillClose(_ notification: Notification) {
        model.prepareForClose()
        if !NSApp.windows.contains(where: {
            $0 !== window && $0.styleMask.contains(.titled) && ($0.isVisible || $0.isMiniaturized)
        }) { NSApp.setActivationPolicy(.accessory) }
    }
}

private struct StudioEditor: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var prefs: AppPreferences
    let togglePreview: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            if !model.immersive { toolbar }
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 12) {
                    StudioStage(model: model)
                        .frame(minHeight: 300)
                        .layoutPriority(1)
                        .clipShape(RoundedRectangle(cornerRadius: model.immersive ? 0 : 18, style: .continuous))
                        .overlay(alignment: .bottomTrailing) {
                            fullscreenButton.padding(14)
                        }
                    if !model.immersive {
                        StudioComposer(model: model, tools: model.tools)
                        if !model.message.isEmpty {
                            Text(model.message)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }
                if !model.immersive { StudioInspector(model: model).frame(width: 312) }
            }
            .disabled(model.loading || model.saving)
            .overlay { if model.loading { ProgressView() } }
        }
        .padding(model.immersive ? 0 : 20)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $model.toolSheet) { StudioToolSettings(tools: model.tools, model: model) }
        .onExitCommand {
            if model.immersive { togglePreview() }
            else if model.generating { model.cancel() }
        }
        .compatOnChange(of: prefs.profiles) { profiles in
            model.syncProfiles(profiles)
        }
    }

    @ViewBuilder
    private var fullscreenButton: some View {
        let icon = model.immersive
            ? "arrow.down.right.and.arrow.up.left"
            : "arrow.up.left.and.arrow.down.right"
        let button = Button(action: togglePreview) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Full-screen preview")
        .accessibilityLabel(Text("Full-screen preview"))

        if #available(macOS 26.0, *) {
            button
                .glassEffect(.regular.tint(.black.opacity(0.26)).interactive(), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.32), lineWidth: 0.9))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        } else {
            button
                .background(.black.opacity(0.56), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.32), lineWidth: 0.9))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34).accessibilityHidden(true)
            Text("Halo Studio").font(.title2.bold())
            Picker("Profile", selection: Binding(get: { model.profileID }, set: model.selectProfile)) {
                ForEach(prefs.profiles) { profile in Text(profile.name).tag(profile.id) }
            }
            .frame(maxWidth: 230).labelsHidden().disabled(model.saving)
            // Keep reserved capsule space in the toolbar so toggling modified
            // state never shifts adjacent controls.
            Text("Edited")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.07)))
                .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.6))
                .fixedSize()
                .opacity(model.draft.modified ? 1 : 0)
                .scaleEffect(model.draft.modified || reduceMotion ? 1 : 0.94)
                .animation(.easeOut(duration: reduceMotion ? 0.05 : 0.16), value: model.draft.modified)
                .accessibilityHidden(!model.draft.modified)
            Spacer(minLength: 0)
            Group {
                Menu {
                    Button("Import theme…") { model.importFile(.theme) }
                    Button("Export style only…") { model.exportTheme(includeImages: false) }
                    Button("Export with images…") { model.exportTheme(includeImages: true) }
                } label: { Label("Theme files", systemImage: "square.and.arrow.up").labelStyle(.iconOnly) }
                    .fixedSize().help("Theme files")
                Button { model.history(redo: false) } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
                }.disabled(!model.draft.canUndo).help("Undo").keyboardShortcut("z")
                Button { model.history(redo: true) } label: {
                    Label("Redo", systemImage: "arrow.uturn.forward").labelStyle(.iconOnly)
                }.disabled(!model.draft.canRedo).help("Redo").keyboardShortcut("z", modifiers: [.command, .shift])
                Button("Revert") { model.set(model.draft.applied) }.disabled(!model.draft.modified)
                Button("Apply to profile") { model.apply() }
                    .buttonStyle(.borderedProminent).keyboardShortcut("s")
                    .disabled(!model.draft.modified || model.generating || model.importing)
            }.disabled(model.saving || model.loading)
        }
    }
}

private struct StudioComposer: View {
    @ObservedObject var model: StudioModel
    @ObservedObject var tools: StudioTools

    private var canRunSelectedTarget: Bool {
        model.target == .theme ? tools.canGenerate : tools.hasImageTool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Design with an agent", systemImage: "sparkles").font(.headline)
                Spacer()
                Picker("Generate", selection: $model.target) {
                    Text("Theme").tag(StudioModel.Target.theme)
                    Text("Background").tag(StudioModel.Target.picture)
                    Text("Texture").tag(StudioModel.Target.texture)
                }.pickerStyle(.segmented).labelsHidden().fixedSize().disabled(model.generating)
            }
            TextField("Describe the changes you want…", text: $model.prompt, axis: .vertical)
                .lineLimit(2...3)
                .textFieldStyle(.plain)
                .disabled(model.generating)
            if !canRunSelectedTarget, let reason = tools.unavailableReason(for: model.target) {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button { model.toolSheet = true } label: {
                    Label(model.target == .theme ? tools.provider.title : "sd-cli", systemImage: "terminal")
                    Image(systemName: "chevron.down").font(.caption)
                }
                .help("Local generation tools")
                Spacer()
                if model.generating {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { model.cancel() }
                } else if canRunSelectedTarget {
                    Button("Generate preview") { model.generate() }
                        .disabled(model.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.importing)
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Set up local tools…") { model.toolSheet = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: SettingsRadius.outerCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SettingsRadius.outerCard, style: .continuous).strokeBorder(.primary.opacity(0.09)))
        .onAppear { if tools.detected[tools.provider] == nil { tools.detect(tools.provider) } }
    }
}
