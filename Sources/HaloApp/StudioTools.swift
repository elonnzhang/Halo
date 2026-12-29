import AppKit
import SwiftUI
import HaloCore
import HaloUI

extension StudioProvider {
    var title: String {
        switch self {
        case .codex: "Codex CLI"
        case .claude: "Claude Code"
        case .agy: "agy"
        }
    }
}

extension StudioTheme.Layer {
    var title: String {
        switch self {
        case .wheel: NSLocalizedString("Wheel", comment: "Studio layer")
        case .background: NSLocalizedString("Background", comment: "Studio layer")
        case .widgets: NSLocalizedString("Widgets", comment: "Studio layer")
        }
    }
}

@MainActor
final class StudioTools: ObservableObject {
    struct Configuration {
        let provider: StudioProvider
        let path, model, imageTool, modelFile: String
    }

    private let defaults: UserDefaults
    @Published var provider: StudioProvider {
        didSet { defaults.set(provider.rawValue, forKey: "halo.studio.provider") }
    }
    @Published var model: String {
        didSet { defaults.set(model, forKey: "halo.studio.model") }
    }
    @Published var imageTool: String {
        didSet { defaults.set(imageTool, forKey: "halo.studio.sdCLI") }
    }
    @Published var modelFile: String {
        didSet { defaults.set(modelFile, forKey: "halo.studio.sdModel") }
    }
    @Published private(set) var detected: [StudioProvider: StudioCLIInfo] = [:]
    @Published private(set) var customPaths: [StudioProvider: String] = [:]
    nonisolated(unsafe) private var probes: [StudioProvider: Task<Void, Never>] = [:]
    private var probeGenerations: [StudioProvider: UInt64] = [:]
    private var cancelledProbes: Set<StudioProvider> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        provider = StudioProvider(rawValue: defaults.string(forKey: "halo.studio.provider") ?? "") ?? .codex
        model = defaults.string(forKey: "halo.studio.model") ?? ""
        imageTool = defaults.string(forKey: "halo.studio.sdCLI") ?? ""
        modelFile = defaults.string(forKey: "halo.studio.sdModel") ?? ""
        var initialCustomPaths: [StudioProvider: String] = [:]
        for tool in StudioProvider.allCases {
            if let trimmed = defaults.string(forKey: Self.pathDefaultsKey(for: tool)).flatMap(StudioCLI.trimmedNonEmpty) {
                initialCustomPaths[tool] = trimmed
            }
        }
        customPaths = initialCustomPaths
    }

    deinit {
        for task in probes.values {
            task.cancel()
        }
    }

    var configuration: Configuration {
        Configuration(
            provider: provider,
            path: StudioCLI.trimmedNonEmpty(detected[provider]?.path ?? "") ?? "",
            model: StudioCLI.trimmedNonEmpty(model) ?? "",
            imageTool: StudioCLI.trimmedNonEmpty(imageTool) ?? "",
            modelFile: StudioCLI.trimmedNonEmpty(modelFile) ?? ""
        )
    }

    var canGenerate: Bool {
        detected[provider]?.canGenerate == true && StudioCLI.trimmedNonEmpty(model) != nil
    }

    var hasImageTool: Bool {
        StudioCLI.hasUsableImageTool(imageTool: imageTool, modelFile: modelFile)
    }

    func unavailableReason(for target: StudioModel.Target) -> String? {
        switch target {
        case .theme:
            guard let info = detected[provider] else {
                return NSLocalizedString("Checking local tool…", comment: "Studio CLI probe in progress")
            }
            if !info.canGenerate {
                return NSLocalizedString(info.detail, comment: "Studio CLI availability")
            }
            if StudioCLI.trimmedNonEmpty(model) == nil {
                return NSLocalizedString(
                    "Enter an installed Ollama model in Local tools to generate, or try the style presets and manual controls on the right.",
                    comment: "Studio missing local model hint"
                )
            }
            return nil
        case .picture, .texture:
            let hasTool = StudioCLI.resolvedLocalExecutableURL(imageTool) != nil
            let hasModel = StudioCLI.resolvedLocalModelFileURL(modelFile) != nil
            if !hasTool && !hasModel {
                return NSLocalizedString(
                    "Choose local sd-cli and a model file in Local tools, or import an image on the right.",
                    comment: "Studio missing image tool and model"
                )
            }
            if !hasTool {
                return NSLocalizedString("Choose a local sd-cli executable in Local tools.", comment: "")
            }
            if !hasModel {
                return NSLocalizedString("Choose a local image model file in Local tools.", comment: "")
            }
            return nil
        }
    }

    private static func pathDefaultsKey(for tool: StudioProvider) -> String {
        "halo.studio.path." + tool.rawValue
    }

    func customPath(for tool: StudioProvider) -> String {
        customPaths[tool] ?? ""
    }

    func detect(
        _ tool: StudioProvider,
        custom: String? = nil,
        allowLiveProbe: Bool = true,
        retainIfDeferred: Bool = true
    ) {
        let key = Self.pathDefaultsKey(for: tool)
        if let custom {
            let trimmed = StudioCLI.trimmedNonEmpty(custom) ?? ""
            defaults.set(trimmed, forKey: key)
            if trimmed.isEmpty {
                customPaths.removeValue(forKey: tool)
            } else {
                customPaths[tool] = trimmed
            }
        }
        probeGenerations[tool, default: 0] &+= 1
        let generation = probeGenerations[tool] ?? 0
        probes[tool]?.cancel()
        probes[tool] = nil
        detected[tool] = nil

        guard allowLiveProbe else {
            if retainIfDeferred {
                cancelledProbes.insert(tool)
            } else {
                cancelledProbes.remove(tool)
            }
            return
        }

        let path = customPaths[tool]
        cancelledProbes.remove(tool)
        probes[tool] = Task { [weak self] in
            let info = await StudioCLI.detect(tool, path: path)
            guard let self,
                  StudioToolProbePolicy.shouldApplyProbeResult(
                      isTaskCancelled: Task.isCancelled,
                      probeGeneration: generation,
                      currentGeneration: self.probeGenerations[tool] ?? 0
                  ) else { return }
            self.detected[tool] = info
            self.probes[tool] = nil
        }
    }

    func detectIfNeeded(
        _ tool: StudioProvider,
        allowLiveProbe: Bool = true,
        retainIfDeferred: Bool = true
    ) {
        guard detected[tool] == nil, probes[tool] == nil else { return }
        guard allowLiveProbe else {
            if retainIfDeferred {
                cancelledProbes.insert(tool)
            }
            return
        }
        detect(tool)
    }

    func cancelAllProbes(retainForResume: Bool = true) {
        for (tool, task) in probes {
            probeGenerations[tool, default: 0] &+= 1
            if retainForResume {
                cancelledProbes.insert(tool)
            }
            task.cancel()
        }
        probes.removeAll()
        if !retainForResume {
            cancelledProbes.removeAll()
        }
    }

    func resumeCancelledProbes() {
        let pending = cancelledProbes
        cancelledProbes.removeAll()
        for tool in pending {
            guard detected[tool] == nil, probes[tool] == nil else { continue }
            detect(tool)
        }
    }
}

struct StudioToolSettings: View {
    @ObservedObject var tools: StudioTools
    @ObservedObject var model: StudioModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var modelFieldFocused: Bool

    private var canDismissToolSheet: Bool {
        StudioWindowLifecyclePolicy.canDismissToolSheet(
            isGenerating: model.generating,
            isPresentingModalPanel: model.isPresentingModalPanel
        )
    }

    private var canEditToolSheetControls: Bool {
        StudioWindowLifecyclePolicy.canEditToolSheetControls(
            isGenerating: model.generating,
            isPresentingModalPanel: model.isPresentingModalPanel
        )
    }

    private var canHandleToolSheetEscape: Bool {
        StudioWindowLifecyclePolicy.canHandleToolSheetEscape(
            isGenerating: model.generating,
            isPresentingModalPanel: model.isPresentingModalPanel
        )
    }

    private var allowLiveToolProbe: Bool {
        StudioToolProbePolicy.shouldRunToolProbe(
            isWindowOpen: model.isWindowOpen,
            isMiniaturized: model.isMiniaturized,
            isSystemSuspended: model.isSystemSuspended
        )
    }

    private var retainDeferredToolProbe: Bool {
        StudioToolProbePolicy.shouldRetainCancelledProbesForResume(
            isWindowClosing: !model.isWindowOpen
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HaloSheetHeader("Local generation tools") {
                EmptyView()
            } trailing: {
                Button("Done") {
                    guard canDismissToolSheet else { return }
                    dismiss()
                }
                .compatGlassProminentButtonStyle()
                .keyboardShortcut((canDismissToolSheet && !modelFieldFocused) ? .defaultAction : nil)
                .disabled(!canDismissToolSheet)
            }
            Divider()
            Form {
                Section {
                    Picker("Provider", selection: $tools.provider) {
                        ForEach(StudioProvider.allCases, id: \.self) { tool in
                            Text(verbatim: tool.title).tag(tool)
                        }
                    }.pickerStyle(.segmented).labelsHidden()
                    if let info = tools.detected[tools.provider] {
                        VStack(alignment: .leading, spacing: 6) {
                            if let version = info.version { Text(version).font(.headline).lineLimit(1) }
                            if let path = info.path { fileLabel(path) }
                            Text(NSLocalizedString(info.detail, comment: "Studio CLI availability"))
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    } else { ProgressView().controlSize(.small) }
                    HStack(spacing: 8) {
                        Button("Detect again") {
                            guard canEditToolSheetControls else { return }
                            tools.detect(
                                tools.provider,
                                allowLiveProbe: allowLiveToolProbe,
                                retainIfDeferred: retainDeferredToolProbe
                            )
                        }
                        .compatGlassButtonStyle()
                        .disabled(!canEditToolSheetControls)
                        Button("Choose executable…") {
                            guard canEditToolSheetControls else { return }
                            let targetProvider = tools.provider
                            choose {
                                tools.detect(
                                    targetProvider,
                                    custom: $0,
                                    allowLiveProbe: allowLiveToolProbe,
                                    retainIfDeferred: retainDeferredToolProbe
                                )
                            }
                        }
                        .compatGlassButtonStyle()
                        .disabled(!canEditToolSheetControls)
                        if StudioCLI.trimmedNonEmpty(tools.customPath(for: tools.provider)) != nil {
                            Button("Clear") {
                                guard canEditToolSheetControls else { return }
                                tools.detect(
                                    tools.provider,
                                    custom: "",
                                    allowLiveProbe: allowLiveToolProbe,
                                    retainIfDeferred: retainDeferredToolProbe
                                )
                            }
                            .compatGlassButtonStyle()
                            .disabled(!canEditToolSheetControls)
                            .accessibilityLabel(Text("Clear custom executable"))
                        }
                    }
                    .compatGlassEffectContainer(spacing: 8)
                    if tools.provider == .codex {
                        TextField("Ollama model", text: $tools.model, prompt: Text("Installed model name"))
                            .focused($modelFieldFocused)
                            .onSubmit { modelFieldFocused = false }
                        Button("Test generation") { model.generate(test: true) }
                            .compatGlassButtonStyle()
                            .disabled(!tools.canGenerate || !model.canStartGeneration(isTest: true))
                    }
                } header: {
                    Text("Theme agent")
                } footer: {
                    Text("No model is required to use Halo Studio. You can always try built-in presets, edit layers manually, or import local images.")
                }
                Section {
                    LabeledContent("sd-cli") {
                        HStack(spacing: 6) {
                            if let trimmedImageTool = StudioCLI.trimmedNonEmpty(tools.imageTool) {
                                fileLabel(trimmedImageTool)
                                Button("Clear") {
                                    guard canEditToolSheetControls else { return }
                                    tools.imageTool = ""
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .controlSize(.small)
                                .fixedSize()
                                .disabled(!canEditToolSheetControls)
                                .accessibilityLabel(Text("Clear sd-cli"))
                            }
                            Button("Choose…") {
                                guard canEditToolSheetControls else { return }
                                choose { tools.imageTool = $0 }
                            }
                                .compatGlassButtonStyle()
                                .fixedSize()
                                .disabled(!canEditToolSheetControls)
                        }
                    }
                    LabeledContent("Model file") {
                        HStack(spacing: 6) {
                            if let trimmedModelFile = StudioCLI.trimmedNonEmpty(tools.modelFile) {
                                fileLabel(trimmedModelFile)
                                Button("Clear") {
                                    guard canEditToolSheetControls else { return }
                                    tools.modelFile = ""
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .controlSize(.small)
                                .fixedSize()
                                .disabled(!canEditToolSheetControls)
                                .accessibilityLabel(Text("Clear model file"))
                            }
                            Button("Choose…") {
                                guard canEditToolSheetControls else { return }
                                choose { tools.modelFile = $0 }
                            }
                                .compatGlassButtonStyle()
                                .fixedSize()
                                .disabled(!canEditToolSheetControls)
                        }
                    }
                } header: {
                    Text("Local image generation")
                } footer: {
                    Text("Choose stable-diffusion.cpp and a local model for images. Older tools may receive image prompts as process arguments.")
                }
            }
            .formStyle(.grouped)
            .disabled(!canEditToolSheetControls)
            if !model.message.isEmpty {
                HStack {
                    Text(model.message).font(.callout).textSelection(.enabled)
                    Spacer()
                    if model.generating {
                        Button("Cancel") {
                            guard canHandleToolSheetEscape else { return }
                            model.cancel()
                        }
                            .compatGlassButtonStyle()
                            .disabled(!canHandleToolSheetEscape)
                    }
                }.padding(18)
            }
        }
        .frame(width: 540, height: 590)
        .interactiveDismissDisabled(!canDismissToolSheet)
        .background {
            Button(action: handleEscape) {
                Color.clear.frame(width: 1, height: 1)
            }
            .buttonStyle(.plain)
            .keyboardShortcut((canHandleToolSheetEscape && !modelFieldFocused) ? .cancelAction : nil)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onAppear {
            let allowLiveProbe = allowLiveToolProbe
            let retainIfDeferred = retainDeferredToolProbe
            for tool in StudioProvider.allCases {
                tools.detectIfNeeded(
                    tool,
                    allowLiveProbe: allowLiveProbe,
                    retainIfDeferred: retainIfDeferred
                )
            }
        }
        .compatOnChange(of: model.generating) { generating in
            if generating {
                modelFieldFocused = false
            }
        }
        .compatOnChange(of: model.isPresentingModalPanel) { presenting in
            if presenting {
                modelFieldFocused = false
            }
        }
        .compatOnChange(of: tools.provider) { provider in
            if provider != .codex {
                modelFieldFocused = false
            }
        }
        .onExitCommand(perform: handleEscape)
    }

    private func handleEscape() {
        guard canHandleToolSheetEscape else { return }
        if model.generating {
            model.cancel()
        } else if modelFieldFocused {
            modelFieldFocused = false
        } else if canDismissToolSheet {
            dismiss()
        }
    }

    private func fileLabel(_ path: String) -> some View {
        Text(verbatim: path).lineLimit(1).truncationMode(.middle).font(.caption).textSelection(.enabled)
    }

    private func choose(_ action: (String) -> Void) {
        guard StudioWindowLifecyclePolicy.canRunToolFilePicker(
            isGenerating: model.generating,
            isPresentingModalPanel: model.isPresentingModalPanel,
            hasActiveModalWindow: NSApp?.modalWindow != nil,
            isWindowOpen: model.isWindowOpen,
            isMiniaturized: model.isMiniaturized,
            isSystemSuspended: model.isSystemSuspended
        ) else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let response: NSApplication.ModalResponse = {
            model.isPresentingModalPanel = true
            defer { model.isPresentingModalPanel = false }
            return panel.runModal()
        }()
        guard response == .OK,
              let file = panel.url,
              StudioWindowLifecyclePolicy.shouldApplyToolFilePickerResult(
                  isWindowOpen: model.isWindowOpen,
                  isToolSheetPresented: model.toolSheet,
                  isGenerating: model.generating
              )
        else { return }
        action(file.path)
    }
}
