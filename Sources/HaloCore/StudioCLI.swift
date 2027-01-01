import Darwin
import Foundation

/// Supported local CLI providers for Halo Studio text generation.
public enum StudioProvider: String, CaseIterable, Codable, Sendable {
    case codex, claude, agy
}

/// Result of a read-only, network-denied local CLI probe (`--version` / `--help` only).
public struct StudioCLIInfo: Equatable, Sendable {
    public let path: String?
    public let version: String?
    public let canGenerate: Bool
    /// Fixed short English localizable key describing the detected state.
    public let detail: String

    public init(path: String?, version: String?, canGenerate: Bool, detail: String) {
        self.path = path
        self.version = version
        self.canGenerate = canGenerate
        self.detail = detail
    }
}

/// Sanitized errors thrown by `StudioCLI.generate` and `StudioCLI.renderImage`.
/// Every case exposes a fixed short English localizable key (never raw prompts,
/// paths, stdout, or stderr).
public enum StudioCLIError: Error, LocalizedError, Equatable, Sendable {
    case notFound
    case invalidExecutablePath
    case isolationUnavailable
    case providerUnsupportedOffline
    case invalidModel
    case missingLocalModel
    case cloudModelRejected
    case invalidModelFile
    case invalidPrompt
    case invalidSchema
    case nonLoopbackHost
    case unsupportedCLIVersion
    case timedOut
    case cancelled
    case outputLimitExceeded
    case emptyOutput
    case invalidJSONOutput
    case invalidImageOutput
    case processFailed
    case launchFailed

    /// Fixed short English key suitable for `NSLocalizedString`.
    public var localizationKey: String {
        switch self {
        case .notFound:                   return "studio.cli.error.notFound"
        case .invalidExecutablePath:      return "studio.cli.error.invalidPath"
        case .isolationUnavailable:       return "studio.cli.error.isolationUnavailable"
        case .providerUnsupportedOffline: return "studio.cli.error.offlineUnsupported"
        case .invalidModel:               return "studio.cli.error.invalidModel"
        case .missingLocalModel:          return "studio.cli.error.missingLocalModel"
        case .cloudModelRejected:         return "studio.cli.error.cloudModelRejected"
        case .invalidModelFile:           return "studio.cli.error.invalidModelFile"
        case .invalidPrompt:              return "studio.cli.error.invalidPrompt"
        case .invalidSchema:              return "studio.cli.error.invalidSchema"
        case .nonLoopbackHost:            return "studio.cli.error.nonLoopbackHost"
        case .unsupportedCLIVersion:      return "studio.cli.error.unsupportedVersion"
        case .timedOut:                   return "studio.cli.error.timedOut"
        case .cancelled:                  return "studio.cli.error.cancelled"
        case .outputLimitExceeded:        return "studio.cli.error.outputLimit"
        case .emptyOutput:                return "studio.cli.error.emptyOutput"
        case .invalidJSONOutput:          return "studio.cli.error.invalidJSON"
        case .invalidImageOutput:         return "studio.cli.error.invalidImage"
        case .processFailed:              return "studio.cli.error.processFailed"
        case .launchFailed:               return "studio.cli.error.launchFailed"
        }
    }

    public var errorDescription: String? { localizationKey }
}

/// Strictly local, OS-sandboxed CLI adapter for Halo Studio.
///
/// Every subprocess executes under macOS built-in `/usr/bin/sandbox-exec` (Seatbelt)
/// in its own dedicated POSIX process group (`POSIX_SPAWN_SETPGROUP`):
/// - `detect` runs `--version` / `--help` with ALL network denied and writes restricted
///   to an ephemeral workspace.
/// - `generate` permits only `codex exec --oss --local-provider ollama` with Seatbelt
///   denying all network except loopback TCP to the exact `127.0.0.1:<port>` Ollama port,
///   rejecting cloud model tags & non-local Modelfile aliases, scrubbing cloud keys/proxies,
///   disabling agent/interactive/goal tools, passing prompt solely over stdin, and isolating
///   temp workspace & `CODEX_HOME`.
/// - `renderImage` runs a user-selected `stable-diffusion.cpp` `sd-cli` with a local
///   model file under total network denial, returning validated PNG `Data`.
/// - If OS sandbox isolation is unavailable, all operations fail explicitly rather than
///   falling back to unsandboxed execution.
public enum StudioCLI {

    // MARK: - Detail keys (fixed short English localizable keys)

    public enum DetailKey {
        public static let notFound                = "studio.cli.detail.notFound"
        public static let invalidPath             = "studio.cli.detail.invalidPath"
        public static let isolationUnavailable    = "studio.cli.detail.isolationUnavailable"
        public static let probeFailed             = "studio.cli.detail.probeFailed"
        public static let codexLocalReady         = "studio.cli.detail.codexLocalReady"
        public static let codexUpgradeRequired    = "studio.cli.detail.codexUpgradeRequired"
        public static let claudeOfflineUnverified = "studio.cli.detail.claudeOfflineUnverified"
        public static let agyOfflineUnverified    = "studio.cli.detail.agyOfflineUnverified"
    }

    // MARK: - Internal configuration & constants

    internal static let minTimeoutSeconds: TimeInterval = 0.05
    internal static let maxTimeoutSeconds: TimeInterval = 300.0

    private static let sigtermGraceSeconds: TimeInterval = 0.20
    private static let abortReapCapSeconds: TimeInterval = 0.50
    private static let postExitPipeGraceSeconds: TimeInterval = 0.15
    private static let postExitPipeKillCapSeconds: TimeInterval = 0.30

    private static let disabledCodexFeatures = [
        "shell_tool",
        "unified_exec",
        "apps",
        "plugins",
        "hooks",
        "view_image",
        "default_mode_request_user_input",
        "goals",
    ]

    private static let codexRequiredFlags: Set<String> = [
        "--oss", "--local-provider", "--output-schema", "--ephemeral", "--sandbox", "--web-search",
    ]

    private static let codexProbedFlags = [
        "--oss", "--local-provider", "--output-schema", "--ephemeral",
        "--skip-git-repo-check", "--sandbox", "--web-search",
        "--no-subagents", "--no-read-memories", "--ignore-user-config",
        "--ignore-rules", "--color", "--output-last-message",
    ]

    internal struct Configuration: Sendable {
        var environment: [String: String]
        var homeDirectory: String
        var temporaryBaseDirectory: URL
        var sandboxExecPath: String
        var detectTimeoutSeconds: TimeInterval
        var generateTimeoutSeconds: TimeInterval
        var imageTimeoutSeconds: TimeInterval
        var maxStdoutBytes: Int
        var maxStderrBytes: Int
        var maxPromptBytes: Int
        var maxSchemaBytes: Int
        var maxImageBytes: Int

        static var live: Configuration {
            Configuration(
                environment: ProcessInfo.processInfo.environment,
                homeDirectory: NSHomeDirectory(),
                temporaryBaseDirectory: FileManager.default.temporaryDirectory,
                sandboxExecPath: "/usr/bin/sandbox-exec",
                detectTimeoutSeconds: 5.0,
                generateTimeoutSeconds: 60.0,
                imageTimeoutSeconds: 120.0,
                maxStdoutBytes: 512 * 1024,
                maxStderrBytes: 128 * 1024,
                maxPromptBytes: 64 * 1024,
                maxSchemaBytes: 256 * 1024,
                maxImageBytes: 16 * 1024 * 1024
            )
        }
    }

    internal struct LoopbackEndpoint: Equatable, Sendable {
        let port: Int
        var urlString: String { "http://127.0.0.1:\(port)" }
    }

    private enum SandboxPolicy: Sendable {
        case denyAllNetwork
        case loopbackTCP(port: Int)
    }

    private struct Deadline: Sendable {
        private let endUptime: TimeInterval

        init(timeout: TimeInterval) {
            self.endUptime = ProcessInfo.processInfo.systemUptime + StudioCLI.clampedTimeout(timeout)
        }

        func remaining(cappedBy stepLimit: TimeInterval? = nil) throws -> TimeInterval {
            let left = endUptime - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { throw StudioCLIError.timedOut }
            if let stepLimit {
                return min(StudioCLI.clampedTimeout(stepLimit), left)
            }
            return min(StudioCLI.maxTimeoutSeconds, left)
        }
    }

    internal static func clampedTimeout(_ raw: TimeInterval) -> TimeInterval {
        if raw.isNaN || raw <= 0 { return minTimeoutSeconds }
        if !raw.isFinite { return maxTimeoutSeconds }
        return min(max(raw, minTimeoutSeconds), maxTimeoutSeconds)
    }

    // MARK: - Public API

    /// Returns `raw` trimmed of surrounding whitespace and newlines, or `nil` when empty.
    public static func trimmedNonEmpty(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func resolveLocalFilePath(
        _ rawPath: String,
        homeDirectory: String
    ) -> URL? {
        guard let trimmed = trimmedNonEmpty(rawPath),
              !trimmed.contains("\0")
        else {
            return nil
        }
        let expanded: String
        if trimmed.hasPrefix("~") {
            guard trimmed.hasPrefix("~/") else { return nil }
            let suffix = trimmed.dropFirst(2)
            guard !suffix.isEmpty,
                  !homeDirectory.contains("\0")
            else {
                return nil
            }
            let trimmedHome = homeDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmedHome.hasPrefix("/") else { return nil }
            var normalizedHome = trimmedHome
            while normalizedHome.count > 1 && normalizedHome.hasSuffix("/") {
                normalizedHome.removeLast()
            }
            expanded = normalizedHome == "/"
                ? String(trimmed.dropFirst())
                : expandTilde(trimmed, homeDirectory: normalizedHome)
        } else {
            expanded = trimmed
        }
        guard expanded.hasPrefix("/"),
              !expanded.hasSuffix("/"),
              !expanded.hasSuffix("/."),
              !expanded.hasSuffix("/..")
        else {
            return nil
        }
        let url = URL(fileURLWithPath: expanded, isDirectory: false).standardizedFileURL
        guard url.isFileURL,
              url.path.hasPrefix("/"),
              url.path != "/",
              !url.path.contains("\0")
        else {
            return nil
        }
        return url
    }

    /// Resolves a user-configured local executable path (supporting `~/`
    /// expansion matching `validateExecutablePath`) into a standardized file URL.
    ///
    /// Rejects empty/whitespace-only strings, NUL bytes, other-user tilde prefixes
    /// (`~other/...`), bare `"~"` / trailing-slash / `"/."` / `"/.."` directory
    /// paths, and relative paths.
    public static func resolvedLocalExecutableURL(
        _ rawPath: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> URL? {
        resolveLocalFilePath(rawPath, homeDirectory: homeDirectory)
    }

    /// Resolves a user-configured local image model file path (supporting `~/`
    /// expansion matching `validateExecutablePath`) into a standardized file URL.
    ///
    /// Rejects empty/whitespace-only strings, NUL bytes, other-user tilde prefixes
    /// (`~other/...`), bare `"~"` / trailing-slash directory paths, and relative paths.
    public static func resolvedLocalModelFileURL(
        _ rawPath: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> URL? {
        resolveLocalFilePath(rawPath, homeDirectory: homeDirectory)
    }

    /// True when both the local image tool path and the model file path resolve
    /// to valid absolute or `~/`-rooted local file URLs.
    public static func hasUsableImageTool(
        imageTool: String,
        modelFile: String,
        homeDirectory: String = NSHomeDirectory()
    ) -> Bool {
        resolvedLocalExecutableURL(imageTool, homeDirectory: homeDirectory) != nil
            && resolvedLocalModelFileURL(modelFile, homeDirectory: homeDirectory) != nil
    }

    /// Detect a local CLI binary and probe its `--version` / `--help` under total network denial.
    public static func detect(_ provider: StudioProvider, path: String?) async -> StudioCLIInfo {
        await detect(provider, path: path, config: .live)
    }

    /// Run a strictly local offline structured JSON generation via Codex + local Ollama (`127.0.0.1:<port>`).
    /// Returns raw validated JSON `Data`; schema/domain validation is owned by the caller.
    public static func generate(
        _ provider: StudioProvider,
        path: String,
        model: String,
        prompt: String,
        schema: Data
    ) async throws -> Data {
        try await generate(provider, path: path, model: model, prompt: prompt, schema: schema, config: .live)
    }

    /// Run an optional strictly local offline image render via user-selected `stable-diffusion.cpp`
    /// `sd-cli` and a local model file under total network denial. Returns validated PNG `Data`.
    public static func renderImage(
        path: String,
        modelFile: URL,
        prompt: String
    ) async throws -> Data {
        try await renderImage(path: path, modelFile: modelFile, prompt: prompt, config: .live)
    }

    /// Synchronously terminates every active isolated `StudioCLI` process group
    /// (`SIGTERM` + `SIGKILL`) and removes every active `halo-studio-cli-*`
    /// ephemeral workspace directory. Designed for `applicationWillTerminate`
    /// where async cancellation and grace timers cannot run before `exit(0)`.
    /// Safe and idempotent when called repeatedly or with no active executions.
    public static func terminateAllActiveProcessesForShutdown() {
        let workspaces = activeRegistry.drainAndTerminateAllProcessGroups()
        for entry in workspaces {
            removeWorkspaceDirectoryIfSafe(entry.root, expectedBase: entry.base)
        }
    }

    // MARK: - Detect

    internal static func detect(
        _ provider: StudioProvider,
        path: String?,
        config: Configuration
    ) async -> StudioCLIInfo {
        guard isValidExecutable(config.sandboxExecPath) else {
            return StudioCLIInfo(path: nil, version: nil, canGenerate: false, detail: DetailKey.isolationUnavailable)
        }

        let resolved: String
        let trimmedCustom = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let custom = trimmedCustom, !custom.isEmpty {
            guard let valid = validateExecutablePath(custom, homeDirectory: config.homeDirectory) else {
                return StudioCLIInfo(path: nil, version: nil, canGenerate: false, detail: DetailKey.invalidPath)
            }
            resolved = valid
        } else {
            guard let found = discoverBinary(named: provider.rawValue, config: config) else {
                return StudioCLIInfo(path: nil, version: nil, canGenerate: false, detail: DetailKey.notFound)
            }
            resolved = found
        }

        guard let workspace = try? makeIsolatedWorkspace(base: config.temporaryBaseDirectory) else {
            return StudioCLIInfo(path: resolved, version: nil, canGenerate: false, detail: DetailKey.probeFailed)
        }
        defer { cleanupWorkspace(workspace) }

        let env = makeScrubbedEnvironment(workspace: workspace, ollamaEndpoint: nil, config: config)
        let deadline = Deadline(timeout: config.detectTimeoutSeconds)

        // 1. Read-only, network-denied `--version` probe.
        let versionOut: ProcessOutcome
        do {
            versionOut = try await runSandboxedProcess(
                executablePath: resolved,
                arguments: ["--version"],
                workspace: workspace,
                policy: .denyAllNetwork,
                environment: env,
                stdinData: nil,
                timeout: try deadline.remaining(),
                maxStdoutBytes: 64 * 1024,
                maxStderrBytes: 64 * 1024,
                config: config
            )
        } catch StudioCLIError.isolationUnavailable {
            return StudioCLIInfo(path: resolved, version: nil, canGenerate: false, detail: DetailKey.isolationUnavailable)
        } catch {
            return StudioCLIInfo(path: resolved, version: nil, canGenerate: false, detail: DetailKey.probeFailed)
        }

        let version = parseVersionString(stdout: versionOut.stdout, stderr: versionOut.stderr)
        guard versionOut.exitCode == 0, version != nil else {
            return StudioCLIInfo(path: resolved, version: nil, canGenerate: false, detail: DetailKey.probeFailed)
        }

        // 2. Read-only, network-denied `--help` capability probe.
        switch provider {
        case .codex:
            do {
                guard let caps = try await probeCodexExecCapabilities(
                    executablePath: resolved,
                    workspace: workspace,
                    environment: env,
                    timeout: try deadline.remaining(),
                    config: config
                ) else {
                    return StudioCLIInfo(path: resolved, version: version, canGenerate: false, detail: DetailKey.probeFailed)
                }
                return StudioCLIInfo(
                    path: resolved,
                    version: version,
                    canGenerate: caps.supportsLocalOllama,
                    detail: caps.supportsLocalOllama ? DetailKey.codexLocalReady : DetailKey.codexUpgradeRequired
                )
            } catch StudioCLIError.isolationUnavailable {
                return StudioCLIInfo(path: resolved, version: nil, canGenerate: false, detail: DetailKey.isolationUnavailable)
            } catch {
                return StudioCLIInfo(path: resolved, version: version, canGenerate: false, detail: DetailKey.probeFailed)
            }

        case .claude, .agy:
            if let stepTimeout = try? deadline.remaining() {
                _ = try? await runSandboxedProcess(
                    executablePath: resolved,
                    arguments: ["--help"],
                    workspace: workspace,
                    policy: .denyAllNetwork,
                    environment: env,
                    stdinData: nil,
                    timeout: stepTimeout,
                    maxStdoutBytes: 64 * 1024,
                    maxStderrBytes: 64 * 1024,
                    config: config
                )
            }
            let detail = provider == .claude ? DetailKey.claudeOfflineUnverified : DetailKey.agyOfflineUnverified
            return StudioCLIInfo(path: resolved, version: version, canGenerate: false, detail: detail)
        }
    }

    // MARK: - Generate (Codex + Local Ollama 127.0.0.1:<port>)

    internal static func generate(
        _ provider: StudioProvider,
        path: String,
        model: String,
        prompt: String,
        schema: Data,
        config: Configuration
    ) async throws -> Data {
        try Task.checkCancellation()

        guard provider == .codex else { throw StudioCLIError.providerUnsupportedOffline }
        guard isValidExecutable(config.sandboxExecPath) else { throw StudioCLIError.isolationUnavailable }

        let executablePath = try validateExecutablePathForExecution(path, homeDirectory: config.homeDirectory)
        let trimmedModel = try validatedLocalModelName(model)
        let promptData = try validatedPromptData(prompt, maxBytes: config.maxPromptBytes)

        guard !schema.isEmpty,
              schema.count <= config.maxSchemaBytes,
              let parsedSchema = try? JSONSerialization.jsonObject(with: schema),
              parsedSchema is [String: Any]
        else {
            throw StudioCLIError.invalidSchema
        }

        let endpoint = try validatedLoopbackOllamaEndpoint(from: config.environment)
        let workspace = try makeIsolatedWorkspaceOrThrow(base: config.temporaryBaseDirectory)
        defer { cleanupWorkspace(workspace) }

        let env = makeScrubbedEnvironment(workspace: workspace, ollamaEndpoint: endpoint, config: config)
        let deadline = Deadline(timeout: config.generateTimeoutSeconds)

        guard let caps = try await probeCodexExecCapabilities(
            executablePath: executablePath,
            workspace: workspace,
            environment: env,
            timeout: try deadline.remaining(cappedBy: config.detectTimeoutSeconds),
            config: config
        ) else {
            throw StudioCLIError.launchFailed
        }
        guard caps.supportsLocalOllama else { throw StudioCLIError.unsupportedCLIVersion }

        // A loopback endpoint alone doesn't prove local inference: a missing model
        // or a local alias pointing to a remote/cloud tag must be rejected before
        // invoking Codex.
        guard let ollama = discoverBinary(named: "ollama", config: config) else {
            throw StudioCLIError.missingLocalModel
        }
        let info = try await runSandboxedProcess(
            executablePath: ollama,
            arguments: ["show", trimmedModel, "--modelfile"],
            workspace: workspace,
            policy: .loopbackTCP(port: endpoint.port),
            environment: env,
            stdinData: nil,
            timeout: try deadline.remaining(cappedBy: config.detectTimeoutSeconds),
            maxStdoutBytes: 512 * 1024,
            maxStderrBytes: 32 * 1024,
            config: config
        )
        let definition = String(decoding: info.stdout, as: UTF8.self)
        guard info.exitCode == 0, hasLocalWeights(definition) else {
            throw StudioCLIError.missingLocalModel
        }

        try Task.checkCancellation()
        try writePrivateFile(schema, to: workspace.schemaFile)
        _ = workspace.outputFile.path.withCString { cPath in
            DiagnosticLog.retryOnEINTR {
                let rc = Darwin.unlink(cPath)
                return (rc, rc < 0 ? errno : 0)
            }
        }

        let outcome = try await runSandboxedProcess(
            executablePath: executablePath,
            arguments: buildCodexExecArguments(model: trimmedModel, caps: caps, workspace: workspace),
            workspace: workspace,
            policy: .loopbackTCP(port: endpoint.port),
            environment: env,
            stdinData: promptData,
            timeout: try deadline.remaining(),
            maxStdoutBytes: config.maxStdoutBytes,
            maxStderrBytes: config.maxStderrBytes,
            config: config
        )

        guard outcome.exitCode == 0 else { throw StudioCLIError.processFailed }

        // In `--oss` mode without `--json`, `-o` receives the clean last assistant
        // message while stdout may carry progress/banner noise. Reject any forged
        // symlink, FIFO, or non-regular output file instead of following or falling back.
        let rawPayload: Data
        if caps.hasOutputLastMessage {
            let outputFileData: Data?
            switch try readBoundedRegularFile(
                at: workspace.outputFile,
                maxBytes: config.maxStdoutBytes,
                invalidFileError: .invalidJSONOutput
            ) {
            case .data(let fileData):
                outputFileData = fileData
            case .missing:
                outputFileData = nil
            }
            rawPayload = selectCodexOutputPayload(
                outputFileData: outputFileData,
                stdout: outcome.stdout
            )
        } else {
            rawPayload = outcome.stdout
        }

        return try extractValidatedJSONData(from: rawPayload, maxBytes: config.maxStdoutBytes)
    }

    private static func buildCodexExecArguments(
        model: String,
        caps: CodexExecCapabilities,
        workspace: IsolatedWorkspace
    ) -> [String] {
        // Prompt is NEVER placed in argv; trailing `-` reads strictly from stdin.
        var args: [String] = ["exec"]
        for feature in disabledCodexFeatures {
            args.append(contentsOf: ["--disable", feature])
        }
        args.append(contentsOf: [
            "--oss",
            "--local-provider", "ollama",
            "--ephemeral",
            "--model", model,
            "--output-schema", workspace.schemaFile.path,
            "-C", workspace.work.path,
        ])
        let optionalFlags: [(String, [String])] = [
            ("--skip-git-repo-check", ["--skip-git-repo-check"]),
            ("--sandbox", ["--sandbox", "read-only"]),
            ("--web-search", ["--web-search", "disabled"]),
            ("--no-subagents", ["--no-subagents"]),
            ("--no-read-memories", ["--no-read-memories"]),
            ("--ignore-user-config", ["--ignore-user-config"]),
            ("--ignore-rules", ["--ignore-rules"]),
            ("--color", ["--color", "never"]),
            ("--output-last-message", ["-o", workspace.outputFile.path]),
        ]
        for (flag, emission) in optionalFlags where caps.supports(flag) {
            args.append(contentsOf: emission)
        }
        args.append("-")
        return args
    }

    // MARK: - Render Image (stable-diffusion.cpp `sd-cli`, total network denial)

    internal static func renderImage(
        path: String,
        modelFile: URL,
        prompt: String,
        config: Configuration
    ) async throws -> Data {
        try Task.checkCancellation()

        guard isValidExecutable(config.sandboxExecPath) else { throw StudioCLIError.isolationUnavailable }

        let executablePath = try validateExecutablePathForExecution(path, homeDirectory: config.homeDirectory)
        let validatedModelPath = try validateLocalModelFile(modelFile)
        let promptData = try validatedPromptData(prompt, maxBytes: config.maxPromptBytes)

        let workspace = try makeIsolatedWorkspaceOrThrow(base: config.temporaryBaseDirectory)
        defer { cleanupWorkspace(workspace) }

        let env = makeScrubbedEnvironment(workspace: workspace, ollamaEndpoint: nil, config: config)
        let deadline = Deadline(timeout: config.imageTimeoutSeconds)

        guard let caps = try await probeSDCLICapabilities(
            executablePath: executablePath,
            workspace: workspace,
            environment: env,
            timeout: try deadline.remaining(cappedBy: config.detectTimeoutSeconds),
            config: config
        ) else {
            throw StudioCLIError.unsupportedCLIVersion
        }

        try Task.checkCancellation()
        _ = workspace.imageOutputFile.path.withCString { cPath in
            DiagnosticLog.retryOnEINTR {
                let rc = Darwin.unlink(cPath)
                return (rc, rc < 0 ? errno : 0)
            }
        }

        // Prefer private `--prompt-file` when supported by the binary; otherwise pass the user's
        // image prompt directly as a process argument (`-p` / `--prompt`), never through a shell.
        var args: [String] = [
            caps.modelFlag, validatedModelPath,
            caps.outputFlag, workspace.imageOutputFile.path,
        ]
        if let promptFileFlag = caps.promptFileFlag {
            try writePrivateFile(promptData, to: workspace.promptFile)
            args.append(contentsOf: [promptFileFlag, workspace.promptFile.path])
        } else if let promptFlag = caps.promptFlag {
            args.append(contentsOf: [promptFlag, sanitizedPromptArgument(prompt)])
        } else {
            throw StudioCLIError.unsupportedCLIVersion
        }

        let outcome = try await runSandboxedProcess(
            executablePath: executablePath,
            arguments: args,
            workspace: workspace,
            policy: .denyAllNetwork,
            environment: env,
            stdinData: nil,
            timeout: try deadline.remaining(),
            maxStdoutBytes: config.maxStdoutBytes,
            maxStderrBytes: config.maxStderrBytes,
            config: config
        )

        guard outcome.exitCode == 0 else { throw StudioCLIError.processFailed }

        switch try readBoundedRegularFile(
            at: workspace.imageOutputFile,
            maxBytes: config.maxImageBytes,
            invalidFileError: .invalidImageOutput
        ) {
        case .missing:
            throw StudioCLIError.emptyOutput
        case .data(let imageData):
            return try extractValidatedPNGData(from: imageData, maxBytes: config.maxImageBytes)
        }
    }

    // MARK: - Path discovery & input validation

    internal static func searchDirectories(config: Configuration) -> [String] {
        var dirs: [String] = []
        var seen: Set<String> = []
        let home = config.homeDirectory

        func appendDir(_ raw: String) {
            let expanded = expandTilde(raw, homeDirectory: home)
            guard expanded.hasPrefix("/"), !expanded.contains("\0"), seen.insert(expanded).inserted else {
                return
            }
            dirs.append(expanded)
        }

        if let envPath = config.environment["PATH"] {
            for component in envPath.split(separator: ":") { appendDir(String(component)) }
        }

        let wellKnown = [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/Library/pnpm",
            "\(home)/.local/share/pnpm",
            "\(home)/.volta/bin",
            "\(home)/.bun/bin",
            "\(home)/.cargo/bin",
            "\(home)/.asdf/shims",
            "\(home)/.local/share/mise/shims",
            "/opt/local/bin",
            "/usr/bin",
            "/bin",
        ]
        wellKnown.forEach(appendDir)

        let nvmRoot = "\(home)/.nvm/versions/node"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvmRoot) {
            for version in sortedNvmVersionsDescending(versions).prefix(16) {
                appendDir("\(nvmRoot)/\(version)/bin")
            }
        }
        return dirs
    }

    private struct ParsedNvmVersion {
        let components: [Int]
        let isPrerelease: Bool
        let prerelease: String
    }

    private static func parseNvmVersion(_ raw: String) -> ParsedNvmVersion? {
        var body = raw[...]
        if body.first == "v" || body.first == "V" {
            body = body.dropFirst()
        }
        guard !body.isEmpty else { return nil }

        let corePart: Substring
        let isPrerelease: Bool
        let prerelease: String
        if let dash = body.firstIndex(of: "-") {
            corePart = body[..<dash]
            prerelease = String(body[body.index(after: dash)...])
            isPrerelease = true
        } else {
            corePart = body
            prerelease = ""
            isPrerelease = false
        }

        let parts = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var components: [Int] = []
        components.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty,
                  part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(part)
            else {
                return nil
            }
            components.append(value)
        }
        return ParsedNvmVersion(
            components: components,
            isPrerelease: isPrerelease,
            prerelease: prerelease
        )
    }

    /// Sort `~/.nvm/versions/node` directory names in semver-aware descending
    /// order so newer Node versions (`v22.10.0 > v22.1.0 > v20.11.0 > v18.20.0
    /// > v9.0.0`) are searched first, stable releases outrank prereleases of the
    /// same version, semver entries outrank non-semver entries, and ties break
    /// deterministically by raw name.
    internal static func sortedNvmVersionsDescending(_ versions: [String]) -> [String] {
        let posixLocale = Locale(identifier: "en_US_POSIX")
        return versions
            .map { (raw: $0, parsed: parseNvmVersion($0)) }
            .sorted { lhs, rhs in
                switch (lhs.parsed, rhs.parsed) {
                case let (l?, r?):
                    let count = max(l.components.count, r.components.count)
                    for idx in 0..<count {
                        let lv = idx < l.components.count ? l.components[idx] : 0
                        let rv = idx < r.components.count ? r.components[idx] : 0
                        if lv != rv { return lv > rv }
                    }
                    if l.isPrerelease != r.isPrerelease {
                        return !l.isPrerelease
                    }
                    if l.isPrerelease {
                        let cmp = l.prerelease.compare(r.prerelease, options: .numeric, locale: posixLocale)
                        if cmp != .orderedSame { return cmp == .orderedDescending }
                    }
                    return lhs.raw > rhs.raw
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    let cmp = lhs.raw.compare(rhs.raw, options: .numeric, locale: posixLocale)
                    if cmp != .orderedSame { return cmp == .orderedDescending }
                    return lhs.raw > rhs.raw
                }
            }
            .map(\.raw)
    }

    internal static func discoverBinary(named name: String, config: Configuration) -> String? {
        guard !name.isEmpty, !name.contains("/") else { return nil }
        for dir in searchDirectories(config: config) {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if let valid = validateExecutablePath(candidate, homeDirectory: config.homeDirectory) {
                return valid
            }
        }
        return nil
    }

    internal static func validateExecutablePath(_ rawPath: String, homeDirectory: String) -> String? {
        try? validateExecutablePathForExecution(rawPath, homeDirectory: homeDirectory)
    }

    internal static func validateExecutablePathForExecution(_ rawPath: String, homeDirectory: String) throws -> String {
        guard let url = resolveLocalFilePath(rawPath, homeDirectory: homeDirectory) else {
            throw StudioCLIError.invalidExecutablePath
        }
        let standardized = url.path

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardized, isDirectory: &isDir) else {
            throw StudioCLIError.notFound
        }
        guard !isDir.boolValue, FileManager.default.isExecutableFile(atPath: standardized) else {
            throw StudioCLIError.invalidExecutablePath
        }
        return standardized
    }

    private static func isValidExecutable(_ path: String) -> Bool {
        validateExecutablePath(path, homeDirectory: "/") != nil
    }

    private static func validateLocalModelFile(_ url: URL) throws -> String {
        guard url.isFileURL else { throw StudioCLIError.invalidModelFile }
        let standardized = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard standardized.hasPrefix("/"), !standardized.contains("\0") else {
            throw StudioCLIError.invalidModelFile
        }
        let fm = FileManager.default
        guard fm.isReadableFile(atPath: standardized),
              let attrs = try? fm.attributesOfItem(atPath: standardized),
              attrs[.type] as? FileAttributeType == .typeRegular,
              let size = attrs[.size] as? NSNumber,
              size.int64Value > 0
        else {
            throw StudioCLIError.invalidModelFile
        }
        return standardized
    }

    private static func validatedPromptData(_ prompt: String, maxBytes: Int) throws -> Data {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !prompt.contains("\0"),
              let data = prompt.data(using: .utf8),
              data.count <= maxBytes
        else {
            throw StudioCLIError.invalidPrompt
        }
        return data
    }

    private static func expandTilde(_ path: String, homeDirectory: String) -> String {
        if path == "~" { return homeDirectory }
        if path.hasPrefix("~/") { return homeDirectory + String(path.dropFirst()) }
        return path
    }

    // MARK: - Loopback Ollama endpoint & local model validation

    /// Strictly validates `OLLAMA_HOST` and `CODEX_OSS_BASE_URL`.
    /// Only HTTP on `127.0.0.1` (or `localhost`, canonicalized to `127.0.0.1` so zero DNS
    /// lookup is required under Seatbelt network denial) with an explicit or default port
    /// `11434` is permitted.
    internal static func validatedLoopbackOllamaEndpoint(from environment: [String: String]) throws -> LoopbackEndpoint {
        var ossEndpoint: LoopbackEndpoint?
        if let ossBase = environment["CODEX_OSS_BASE_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ossBase.isEmpty {
            ossEndpoint = try parseLoopbackEndpoint(ossBase, allowV1Path: true)
        }

        if let raw = environment["OLLAMA_HOST"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return try parseLoopbackEndpoint(raw, allowV1Path: false)
        }
        return ossEndpoint ?? LoopbackEndpoint(port: 11434)
    }

    private static func parseLoopbackEndpoint(_ raw: String, allowV1Path: Bool) throws -> LoopbackEndpoint {
        let candidate = raw.contains("://") ? raw : "http://\(raw)"
        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              scheme == "http",
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              let host = components.host?.lowercased(),
              (host == "127.0.0.1" || host == "localhost")
        else {
            throw StudioCLIError.nonLoopbackHost
        }

        let validPath: Bool = allowV1Path
            ? (components.path.isEmpty || components.path == "/" || components.path == "/v1" || components.path == "/v1/")
            : (components.path.isEmpty || components.path == "/")
        guard validPath else { throw StudioCLIError.nonLoopbackHost }

        let port: Int
        if let explicitPort = components.port {
            port = explicitPort
        } else if components.rangeOfPort != nil {
            throw StudioCLIError.nonLoopbackHost
        } else {
            guard let schemeSeparator = candidate.range(of: "://") else {
                throw StudioCLIError.nonLoopbackHost
            }
            let afterScheme = candidate[schemeSeparator.upperBound...]
            let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
            let authority = afterScheme[..<authorityEnd]
            if authority.contains(":") {
                throw StudioCLIError.nonLoopbackHost
            }
            port = 11434
        }
        guard (1...65535).contains(port) else { throw StudioCLIError.nonLoopbackHost }
        return LoopbackEndpoint(port: port)
    }

    /// Validates a local Ollama model identifier and rejects cloud model tags or remote registries.
    internal static func validatedLocalModelName(_ rawModel: String) throws -> String {
        let model = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let disallowed = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        guard !model.isEmpty,
              model.count <= 128,
              !model.hasPrefix("-"),
              !model.hasPrefix("/"),
              !model.contains(".."),
              model.rangeOfCharacter(from: disallowed) == nil
        else {
            throw StudioCLIError.invalidModel
        }

        let lower = model.lowercased()
        let cloudExact: Set<String> = ["o1", "o3", "o4", "cloud"]
        let cloudPrefixes = [
            "http://", "https://",
            "openai/", "openai:",
            "anthropic/", "anthropic:",
            "google/", "google:",
            "gemini/", "gemini:",
            "claude/", "claude:",
            "azure/", "azure:",
            "bedrock/", "bedrock:",
            "vertex/", "vertex:",
            "openrouter/", "openrouter:",
            "xai/", "xai:",
            "cloud/", "cloud:",
            "hf.co/", "huggingface.co/",
            "registry.ollama.ai/", "ollama.com/",
            "claude-", "gemini-", "chatgpt-", "codex-", "grok-",
            "gpt-3.5", "gpt-4", "gpt-5",
            "o1-", "o1:", "o3-", "o3:", "o4-", "o4:",
        ]

        let hasRemoteRegistryPrefix: Bool = {
            guard let slash = lower.firstIndex(of: "/") else { return false }
            let firstSegment = lower[..<slash]
            return firstSegment.contains(".") || firstSegment.contains(":")
        }()

        let hasCloudTagToken: Bool = {
            guard let colon = lower.firstIndex(of: ":") else { return false }
            let tag = lower[lower.index(after: colon)...]
            return tag.split { $0 == "-" || $0 == "_" || $0 == "." || $0 == "/" }.contains("cloud")
        }()

        if cloudExact.contains(lower)
            || hasRemoteRegistryPrefix
            || hasCloudTagToken
            || lower.hasSuffix(":cloud") || lower.hasSuffix("-cloud")
            || lower.contains(":cloud-") || lower.contains("-cloud:") || lower.contains("/cloud")
            || cloudPrefixes.contains(where: { lower.hasPrefix($0) })
            || lower.contains("://")
        {
            throw StudioCLIError.cloudModelRejected
        }

        return model
    }

    static func hasLocalWeights(_ definition: String) -> Bool {
        // Inspect the first non-comment directive only. System prompts in later lines
        // may themselves contain examples of FROM directives.
        for line in definition.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard trimmed.count >= 5,
                  trimmed.prefix(4).caseInsensitiveCompare("FROM") == .orderedSame,
                  let fifth = trimmed.dropFirst(4).first,
                  fifth == " " || fifth == "\t"
            else {
                return false
            }

            var file = trimmed.dropFirst(4).trimmingCharacters(in: .whitespaces)
            if file.count >= 2, file.hasPrefix("\""), file.hasSuffix("\"") {
                file = String(file.dropFirst().dropLast())
            }
            guard file.hasPrefix("/"), !file.hasPrefix("//"), !file.contains("\0") else {
                return false
            }

            var st = stat()
            let (lstatRC, _) = file.withCString { cPath in
                DiagnosticLog.retryOnEINTR {
                    let rc = Darwin.lstat(cPath, &st)
                    return (rc, rc < 0 ? errno : 0)
                }
            }
            return lstatRC == 0
                && (st.st_mode & S_IFMT) == S_IFREG
                && st.st_size > 0
        }
        return false
    }

    // MARK: - Capability probes (all network-denied)

    private struct CodexExecCapabilities: Sendable {
        let supportedFlags: Set<String>

        func supports(_ flag: String) -> Bool { supportedFlags.contains(flag) }
        var hasOutputLastMessage: Bool { supports("--output-last-message") }
        var supportsLocalOllama: Bool { StudioCLI.codexRequiredFlags.isSubset(of: supportedFlags) }
    }

    private struct SDCLICapabilities: Sendable {
        let modelFlag: String
        let outputFlag: String
        let promptFileFlag: String?
        let promptFlag: String?
    }

    private static func probeCodexExecCapabilities(
        executablePath: String,
        workspace: IsolatedWorkspace,
        environment: [String: String],
        timeout: TimeInterval,
        config: Configuration
    ) async throws -> CodexExecCapabilities? {
        let out = try await runSandboxedProcess(
            executablePath: executablePath,
            arguments: ["exec", "--help"],
            workspace: workspace,
            policy: .denyAllNetwork,
            environment: environment,
            stdinData: nil,
            timeout: timeout,
            maxStdoutBytes: 128 * 1024,
            maxStderrBytes: 64 * 1024,
            config: config
        )
        guard out.exitCode == 0 else { return nil }

        let text = combinedUTF8(out.stdout, out.stderr)
        return CodexExecCapabilities(supportedFlags: Set(codexProbedFlags.filter { containsFlag(text, $0) }))
    }

    private static func probeSDCLICapabilities(
        executablePath: String,
        workspace: IsolatedWorkspace,
        environment: [String: String],
        timeout: TimeInterval,
        config: Configuration
    ) async throws -> SDCLICapabilities? {
        let out = try await runSandboxedProcess(
            executablePath: executablePath,
            arguments: ["--help"],
            workspace: workspace,
            policy: .denyAllNetwork,
            environment: environment,
            stdinData: nil,
            timeout: timeout,
            maxStdoutBytes: 128 * 1024,
            maxStderrBytes: 64 * 1024,
            config: config
        )
        guard out.exitCode == 0 else { return nil }

        let text = combinedUTF8(out.stdout, out.stderr)
        let modelFlag: String? = containsFlag(text, "--model") ? "--model" : (containsFlag(text, "-m") ? "-m" : nil)
        let outputFlag: String? = containsFlag(text, "--output") ? "--output" : (containsFlag(text, "-o") ? "-o" : nil)
        let promptFileFlag: String? = containsFlag(text, "--prompt-file") ? "--prompt-file" : nil
        let promptFlag: String? = containsFlag(text, "--prompt") ? "--prompt" : (containsFlag(text, "-p") ? "-p" : nil)

        guard let modelFlag, let outputFlag, (promptFileFlag != nil || promptFlag != nil) else {
            return nil
        }
        return SDCLICapabilities(
            modelFlag: modelFlag,
            outputFlag: outputFlag,
            promptFileFlag: promptFileFlag,
            promptFlag: promptFlag
        )
    }

    internal static func containsFlag(_ text: String, _ flag: String) -> Bool {
        let pattern = "(^|[\\s,\\[\\(\\|])" + NSRegularExpression.escapedPattern(for: flag) + "([\\s,=\\]\\)\\|\\[<]|$)"
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    /// Trims surrounding whitespace and prepends a leading space if the prompt
    /// starts with `-` so `getopt`/`argparse` parsers treat it as a prompt value
    /// rather than an option flag.
    internal static func sanitizedPromptArgument(_ prompt: String) -> String {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("-") ? " " + trimmed : trimmed
    }

    // MARK: - Active execution registry (synchronous shutdown cleanup)

    private struct WorkspaceEntry: Sendable {
        let root: URL
        let base: URL
    }

    private final class ActiveExecutionRegistry: @unchecked Sendable {
        enum RegisterProcessGroupResult: Equatable, Sendable {
            case registered(UUID)
            case rejectedShuttingDown
            case invalid
        }

        private let lock = NSLock()
        private var shuttingDown = false
        private var activeProcessGroups: [UUID: pid_t] = [:]
        private var activeWorkspaces: [UUID: WorkspaceEntry] = [:]

        var isShuttingDown: Bool {
            lock.lock()
            defer { lock.unlock() }
            return shuttingDown
        }

        func registerProcessGroup(_ pid: pid_t) -> RegisterProcessGroupResult {
            let selfPgrp = Darwin.getpgrp()
            let selfPid = Darwin.getpid()
            guard pid > 0, pid != selfPgrp, pid != selfPid else { return .invalid }
            lock.lock()
            defer { lock.unlock() }
            if shuttingDown {
                // Kill the newly spawned isolated process group while still
                // holding `lock` (before `waitpid` can ever reap `pid`).
                _ = Darwin.kill(-pid, SIGTERM)
                _ = Darwin.kill(pid, SIGTERM)
                _ = Darwin.kill(-pid, SIGKILL)
                _ = Darwin.kill(pid, SIGKILL)
                return .rejectedShuttingDown
            }
            let token = UUID()
            activeProcessGroups[token] = pid
            return .registered(token)
        }

        func unregisterProcessGroup(_ token: UUID?) {
            guard let token else { return }
            lock.lock()
            activeProcessGroups.removeValue(forKey: token)
            lock.unlock()
        }

        func registerWorkspace(root: URL, expectedBase: URL) -> UUID? {
            lock.lock()
            defer { lock.unlock() }
            if shuttingDown { return nil }
            let token = UUID()
            activeWorkspaces[token] = WorkspaceEntry(root: root, base: expectedBase)
            return token
        }

        func unregisterWorkspace(_ token: UUID?) {
            guard let token else { return }
            lock.lock()
            activeWorkspaces.removeValue(forKey: token)
            lock.unlock()
        }

        func drainAndTerminateAllProcessGroups() -> [WorkspaceEntry] {
            lock.lock()
            shuttingDown = true
            let pids = Array(activeProcessGroups.values)
            let workspaces = Array(activeWorkspaces.values)
            activeProcessGroups.removeAll()
            activeWorkspaces.removeAll()
            // Send SIGTERM + SIGKILL while holding `lock` so `reapChildNowOnQueue`
            // (which calls `unregisterProcessGroup` before `waitpid`) cannot reap
            // any tracked PID and allow OS PID recycling before our kill syscalls.
            let selfPgrp = Darwin.getpgrp()
            let selfPid = Darwin.getpid()
            for pid in pids where pid > 0 && pid != selfPgrp && pid != selfPid {
                _ = Darwin.kill(-pid, SIGTERM)
                _ = Darwin.kill(pid, SIGTERM)
                _ = Darwin.kill(-pid, SIGKILL)
                _ = Darwin.kill(pid, SIGKILL)
            }
            lock.unlock()
            return workspaces
        }

        func resetShutdownStateForTesting() {
            lock.lock()
            shuttingDown = false
            lock.unlock()
        }
    }

    private static let activeRegistry = ActiveExecutionRegistry()

    internal static var isShuttingDownForTesting: Bool {
        activeRegistry.isShuttingDown
    }

    internal static func resetShutdownStateForTesting() {
        activeRegistry.resetShutdownStateForTesting()
    }

    @discardableResult
    internal static func registerProcessGroupForTesting(_ pid: pid_t) -> Bool {
        switch activeRegistry.registerProcessGroup(pid) {
        case .registered(let token):
            activeRegistry.unregisterProcessGroup(token)
            return true
        case .rejectedShuttingDown, .invalid:
            return false
        }
    }

    // MARK: - Isolated workspace, Seatbelt profile & scrubbed env

    private struct IsolatedWorkspace: Sendable {
        let registryToken: UUID
        let base: URL
        let root: URL
        let canonicalWritablePath: String
        let work: URL
        let home: URL
        let codexHome: URL
        let schemaFile: URL
        let promptFile: URL
        let outputFile: URL
        let imageOutputFile: URL
        let sandboxProfileFile: URL
    }

    private static func makeIsolatedWorkspaceOrThrow(base: URL) throws -> IsolatedWorkspace {
        do {
            return try makeIsolatedWorkspace(base: base)
        } catch let error as StudioCLIError {
            throw error
        } catch {
            throw StudioCLIError.launchFailed
        }
    }

    private static func makeIsolatedWorkspace(base: URL) throws -> IsolatedWorkspace {
        if activeRegistry.isShuttingDown {
            throw StudioCLIError.cancelled
        }
        let fm = FileManager.default
        let root = base.appendingPathComponent("halo-studio-cli-\(UUID().uuidString)", isDirectory: true)
        let control = root.appendingPathComponent("control", isDirectory: true)
        let runtime = root.appendingPathComponent("runtime", isDirectory: true)
        let work = runtime.appendingPathComponent("work", isDirectory: true)
        let home = runtime.appendingPathComponent("home", isDirectory: true)
        let codexHome = runtime.appendingPathComponent("codex-home", isDirectory: true)
        let attrs: [FileAttributeKey: Any] = [.posixPermissions: 0o700]

        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: attrs)
        guard let registryToken = activeRegistry.registerWorkspace(root: root, expectedBase: base) else {
            removeWorkspaceDirectoryIfSafe(root, expectedBase: base)
            throw StudioCLIError.cancelled
        }
        do {
            for directory in [control, runtime, work, home, codexHome] {
                try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: attrs)
            }
        } catch {
            cleanupWorkspace(root, expectedBase: base, token: registryToken)
            throw error
        }
        // Foundation may abbreviate /private/var to /var after resolving a
        // file URL. Seatbelt matches the kernel path, including /private.
        guard let buffer = realpath(runtime.path, nil) else {
            cleanupWorkspace(root, expectedBase: base, token: registryToken)
            throw StudioCLIError.isolationUnavailable
        }
        defer { free(buffer) }

        return IsolatedWorkspace(
            registryToken: registryToken,
            base: base,
            root: root,
            canonicalWritablePath: String(cString: buffer),
            work: work,
            home: home,
            codexHome: codexHome,
            schemaFile: control.appendingPathComponent("schema.json"),
            promptFile: control.appendingPathComponent("prompt.txt"),
            outputFile: runtime.appendingPathComponent("output.json"),
            imageOutputFile: runtime.appendingPathComponent("output.png"),
            sandboxProfileFile: control.appendingPathComponent("sandbox.sb")
        )
    }

    private static func cleanupWorkspace(_ workspace: IsolatedWorkspace) {
        cleanupWorkspace(workspace.root, expectedBase: workspace.base, token: workspace.registryToken)
    }

    private static func cleanupWorkspace(_ root: URL, expectedBase: URL? = nil, token: UUID? = nil) {
        activeRegistry.unregisterWorkspace(token)
        removeWorkspaceDirectoryIfSafe(root, expectedBase: expectedBase)
    }

    private static func removeWorkspaceDirectoryIfSafe(_ root: URL, expectedBase: URL?) {
        guard root.isFileURL else { return }
        let standardizedRoot = root.standardizedFileURL
        let prefix = "halo-studio-cli-"
        let name = standardizedRoot.lastPathComponent
        guard name.hasPrefix(prefix),
              name.count > prefix.count,
              !standardizedRoot.path.contains("\0")
        else {
            return
        }
        if let expectedBase {
            let standardizedBase = expectedBase.standardizedFileURL
            guard standardizedRoot.deletingLastPathComponent().path == standardizedBase.path else {
                return
            }
        }
        var st = stat()
        let (lstatRC, _) = standardizedRoot.path.withCString { cPath in
            DiagnosticLog.retryOnEINTR {
                let rc = Darwin.lstat(cPath, &st)
                return (rc, rc < 0 ? errno : 0)
            }
        }
        guard lstatRC == 0,
              (st.st_mode & S_IFMT) == S_IFDIR
        else {
            return
        }
        try? FileManager.default.removeItem(at: standardizedRoot)
    }

    internal static func writePrivateFile(_ data: Data, to url: URL) throws {
        do {
            try StudioAssetCleaner.writePrivateAtomic(
                data,
                filename: url.lastPathComponent,
                in: url.deletingLastPathComponent()
            )
        } catch {
            throw StudioCLIError.launchFailed
        }
    }

    private enum BoundedFileResult {
        case missing
        case data(Data)
    }

    /// Reads an output file written by a sandboxed child without following symlinks,
    /// without blocking on FIFOs/devices, rejecting hardlinks and non-regular files,
    /// and strictly capping the total bytes read to `maxBytes`.
    private static func readBoundedRegularFile(
        at url: URL,
        maxBytes: Int,
        invalidFileError: StudioCLIError
    ) throws -> BoundedFileResult {
        let (fd, openErr) = url.path.withCString { cPath in
            DiagnosticLog.retryOnEINTR {
                let opened = Darwin.open(cPath, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                return (opened, opened < 0 ? errno : 0)
            }
        }
        if fd < 0 {
            if openErr == ENOENT { return .missing }
            throw invalidFileError
        }
        defer { _ = Darwin.close(fd) }

        var st = stat()
        let (statRC, _) = DiagnosticLog.retryOnEINTR {
            let rc = Darwin.fstat(fd, &st)
            return (rc, rc < 0 ? errno : 0)
        }
        guard statRC == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_nlink == 1
        else {
            throw invalidFileError
        }

        let safeLimit = min(max(0, maxBytes), Int.max - 1)
        if st.st_size > Int64(safeLimit) {
            throw StudioCLIError.outputLimitExceeded
        }

        var result = Data()
        result.reserveCapacity(min(Int(max(0, st.st_size)), safeLimit))
        var scratch = [UInt8](repeating: 0, count: 16 * 1024)

        while true {
            let remainingWithSentinel = (safeLimit + 1) - result.count
            guard remainingWithSentinel > 0 else { throw StudioCLIError.outputLimitExceeded }
            let want = min(scratch.count, remainingWithSentinel)
            let (count, readErr): (Int, Int32) = scratch.withUnsafeMutableBytes { buf in
                guard let base = buf.baseAddress else { return (-1, EINVAL) }
                let n = Darwin.read(fd, base, want)
                return (n, n < 0 ? errno : 0)
            }
            if count > 0 {
                result.append(contentsOf: scratch[0..<count])
                if result.count > safeLimit { throw StudioCLIError.outputLimitExceeded }
            } else if count == 0 {
                return .data(result)
            } else if readErr == EINTR {
                continue
            } else {
                throw invalidFileError
            }
        }
    }

    private static func seatbeltProfile(workspace: IsolatedWorkspace, policy: SandboxPolicy) throws -> String {
        let path = workspace.canonicalWritablePath
        guard !path.contains("\0"), !path.contains("\n"), !path.contains("\r") else {
            throw StudioCLIError.isolationUnavailable
        }
        let escapedPath = path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        var lines = [
            "(version 1)",
            "(allow default)",
            "(deny network*)",
        ]
        if case .loopbackTCP(let port) = policy {
            lines.append("(allow network-outbound (remote tcp \"localhost:\(port)\"))")
        }
        lines.append("(deny file-write*)")
        lines.append("(allow file-write* (subpath \"\(escapedPath)\"))")
        lines.append("(allow file-write* (literal \"/dev/null\"))")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func makeScrubbedEnvironment(
        workspace: IsolatedWorkspace,
        ollamaEndpoint: LoopbackEndpoint?,
        config: Configuration
    ) -> [String: String] {
        var env: [String: String] = [
            "PATH": searchDirectories(config: config).joined(separator: ":"),
            "HOME": workspace.home.path,
            "TMPDIR": workspace.home.path,
            "XDG_CACHE_HOME": workspace.home.path,
            "XDG_CONFIG_HOME": workspace.home.path,
            "XDG_DATA_HOME": workspace.home.path,
            "CODEX_HOME": workspace.codexHome.path,
            "NO_PROXY": "127.0.0.1,localhost,::1",
            "no_proxy": "127.0.0.1,localhost,::1",
            "HF_HUB_OFFLINE": "1",
            "TRANSFORMERS_OFFLINE": "1",
            "OLLAMA_NOHISTORY": "1",
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "TERM": "dumb",
            "NO_COLOR": "1",
        ]
        if let ollamaEndpoint {
            env["OLLAMA_HOST"] = ollamaEndpoint.urlString
            env["CODEX_OSS_BASE_URL"] = ollamaEndpoint.urlString + "/v1"
        }
        return env
    }

    // MARK: - Output validation

    private static func combinedUTF8(_ a: Data, _ b: Data) -> String {
        String(decoding: a, as: UTF8.self) + "\n" + String(decoding: b, as: UTF8.self)
    }

    private static func parseVersionString(stdout: Data, stderr: Data) -> String? {
        for line in combinedUTF8(stdout, stderr).split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return String(trimmed.prefix(64)) }
        }
        return nil
    }

    /// Selects between the `-o` last-message file and `stdout` for `codex exec`.
    /// Falls back to `stdout` when `-o` is missing, empty, or valid UTF-8
    /// containing only whitespace/newlines (e.g. a trailing `"\n"`).
    /// Non-UTF-8 or non-blank file payloads are preserved so forged or
    /// malformed `-o` output still fails closed in `extractValidatedJSONData`.
    internal static func selectCodexOutputPayload(
        outputFileData: Data?,
        stdout: Data
    ) -> Data {
        guard let fileData = outputFileData, !fileData.isEmpty else {
            return stdout
        }
        if let text = String(data: fileData, encoding: .utf8),
           text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return stdout
        }
        return fileData
    }

    internal static func extractValidatedJSONData(from raw: Data, maxBytes: Int) throws -> Data {
        guard raw.count <= maxBytes else { throw StudioCLIError.outputLimitExceeded }
        guard let text = String(data: raw, encoding: .utf8) else { throw StudioCLIError.invalidJSONOutput }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StudioCLIError.emptyOutput }
        guard let candidate = trimmed.data(using: .utf8) else { throw StudioCLIError.invalidJSONOutput }
        do {
            _ = try JSONSerialization.jsonObject(with: candidate, options: [])
        } catch {
            throw StudioCLIError.invalidJSONOutput
        }
        return candidate
    }

    /// Matches `StudioStorage.maxDecodedPixels` so pixel bombs fail closed at the
    /// CLI boundary without importing ImageIO or AppKit into `HaloCore`.
    internal static let maxDecodedPNGPixels: UInt64 = 64_000_000

    internal static func extractValidatedPNGData(from raw: Data, maxBytes: Int) throws -> Data {
        guard !raw.isEmpty else { throw StudioCLIError.emptyOutput }
        guard raw.count <= maxBytes else { throw StudioCLIError.outputLimitExceeded }
        let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let ihdrLength: [UInt8] = [0x00, 0x00, 0x00, 0x0D] // 13 bytes
        let ihdrTag: [UInt8] = [0x49, 0x48, 0x44, 0x52] // "IHDR"
        // Minimum PNG header: 8-byte signature + 4-byte length + 4-byte "IHDR"
        // + 13-byte IHDR data + 4-byte CRC = 33 bytes.
        let base = raw.startIndex
        guard raw.count >= 33,
              Array(raw[base ..< base + 8]) == pngSignature,
              Array(raw[base + 8 ..< base + 12]) == ihdrLength,
              Array(raw[base + 12 ..< base + 16]) == ihdrTag
        else {
            throw StudioCLIError.invalidImageOutput
        }
        let width: UInt32 =
            (UInt32(raw[base + 16]) << 24)
            | (UInt32(raw[base + 17]) << 16)
            | (UInt32(raw[base + 18]) << 8)
            | UInt32(raw[base + 19])
        let height: UInt32 =
            (UInt32(raw[base + 20]) << 24)
            | (UInt32(raw[base + 21]) << 16)
            | (UInt32(raw[base + 22]) << 8)
            | UInt32(raw[base + 23])
        guard width > 0, height > 0 else {
            throw StudioCLIError.invalidImageOutput
        }
        let (pixels, overflow) = UInt64(width).multipliedReportingOverflow(by: UInt64(height))
        guard !overflow, pixels <= maxDecodedPNGPixels else {
            throw StudioCLIError.invalidImageOutput
        }
        return raw
    }

    // MARK: - Bounded, process-group-isolated Seatbelt subprocess runner

    private struct ProcessOutcome: Sendable {
        let exitCode: Int32
        let stdout: Data
        let stderr: Data
    }

    private struct PipePair {
        let readFD: Int32
        let writeFD: Int32

        static func make() -> PipePair? {
            var fds: [Int32] = [-1, -1]
            guard Darwin.pipe(&fds) == 0 else { return nil }
            _ = Darwin.fcntl(fds[0], F_SETFD, FD_CLOEXEC)
            _ = Darwin.fcntl(fds[1], F_SETFD, FD_CLOEXEC)
            return PipePair(readFD: fds[0], writeFD: fds[1])
        }

        func closeBoth() {
            _ = Darwin.close(readFD)
            _ = Darwin.close(writeFD)
        }
    }

    private static func setNonBlocking(_ fd: Int32) {
        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 { _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK) }
    }

    private static func decodeWaitStatus(_ status: Int32) -> Int32 {
        let sig = status & 0x7f
        return sig == 0 ? ((status >> 8) & 0xff) : (128 + sig)
    }

    private static let orphanReapQueue = DispatchQueue(
        label: "com.halo.studio.cli.orphan-reap",
        qos: .utility
    )

    private final class OrphanReapState: @unchecked Sendable {
        private var reaped = false
        private let source: DispatchSourceProcess

        init(source: DispatchSourceProcess) {
            self.source = source
        }

        func tryReap(pid: pid_t, blocking: Bool) {
            guard !reaped else { return }
            let options: Int32 = blocking ? 0 : WNOHANG
            var status: Int32 = 0
            while true {
                let rc = Darwin.waitpid(pid, &status, options)
                if rc == pid {
                    markReaped()
                    return
                }
                if rc < 0 {
                    let waitErr = errno
                    if waitErr == EINTR { continue }
                    if waitErr == ECHILD {
                        markReaped()
                        return
                    }
                    return
                }
                return
            }
        }

        private func markReaped() {
            reaped = true
            source.setEventHandler {}
            source.cancel()
        }
    }

    /// Reaps a still-unexited child process asynchronously after an abort hard-cap
    /// so `ProcessSession` and its I/O buffers can be released immediately while
    /// guaranteeing zero zombie leaks once the kernel child terminates.
    internal static func reapOrphanChildInBackground(pid: pid_t) {
        guard pid > 0 else { return }
        let source = DispatchSource.makeProcessSource(
            identifier: pid,
            eventMask: .exit,
            queue: orphanReapQueue
        )
        let state = OrphanReapState(source: source)
        source.setEventHandler {
            state.tryReap(pid: pid, blocking: true)
        }
        source.resume()
        // Close the registration race if the child exited before `source.resume()`.
        orphanReapQueue.async {
            state.tryReap(pid: pid, blocking: false)
        }
    }

    private static func signalIsolatedProcessGroup(pid: pid_t, signal: Int32) {
        guard pid > 0 else { return }
        // The child was spawned with POSIX_SPAWN_SETPGROUP (pgroup = 0), so its
        // PGID equals its own PID. Verify it never matches our own PGID.
        if pid != Darwin.getpgrp() {
            _ = Darwin.kill(-pid, signal)
        }
        _ = Darwin.kill(pid, signal)
    }

    private static func withCStringArray<R>(_ strings: [String], _ body: ([UnsafeMutablePointer<CChar>?]) -> R) -> R? {
        var ptrs: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
        defer { ptrs.forEach { if let p = $0 { free(p) } } }
        guard !ptrs.contains(where: { $0 == nil }) else { return nil }
        ptrs.append(nil)
        return body(ptrs)
    }

    private final class ProcessSession: @unchecked Sendable {
        private let ioQueue = DispatchQueue(label: "com.halo.studio.cli.process", qos: .utility)
        private let gateLock = NSLock()
        private var launched = false
        private var preLaunchAbort: StudioCLIError?

        private let sandboxExecPath: String
        private let arguments: [String]
        private let workingDirectory: String
        private let environment: [String: String]
        private let stdinData: Data
        private let timeout: TimeInterval
        private let maxStdoutBytes: Int
        private let maxStderrBytes: Int

        // Confined to `ioQueue` once launched.
        private var childPid: pid_t = 0
        private var processGroupToken: UUID?
        private var childExited = false
        private var exitCode: Int32?
        private var stdoutData = Data()
        private var stderrData = Data()
        private var stdoutClosed = false
        private var stderrClosed = false
        private var stdinOffset = 0
        private var abortError: StudioCLIError?
        private var completed = false
        private var continuation: CheckedContinuation<ProcessOutcome, Error>?

        private var stdinSource: DispatchSourceWrite?
        private var stdoutSource: DispatchSourceRead?
        private var stderrSource: DispatchSourceRead?
        private var processSource: DispatchSourceProcess?
        private var timeoutTimer: DispatchWorkItem?
        private var escalationTimer: DispatchWorkItem?
        private var hardCapTimer: DispatchWorkItem?
        private var postExitTimer: DispatchWorkItem?

        init(
            sandboxExecPath: String,
            arguments: [String],
            workingDirectory: String,
            environment: [String: String],
            stdinData: Data?,
            timeout: TimeInterval,
            maxStdoutBytes: Int,
            maxStderrBytes: Int
        ) {
            self.sandboxExecPath = sandboxExecPath
            self.arguments = arguments
            self.workingDirectory = workingDirectory
            self.environment = environment
            self.stdinData = stdinData ?? Data()
            self.timeout = StudioCLI.clampedTimeout(timeout)
            self.maxStdoutBytes = max(0, maxStdoutBytes)
            self.maxStderrBytes = max(0, maxStderrBytes)
        }

        func start(continuation: CheckedContinuation<ProcessOutcome, Error>) {
            ioQueue.async { self.launchOnQueue(continuation: continuation) }
        }

        func requestAbort(_ error: StudioCLIError) {
            gateLock.lock()
            if !launched {
                if preLaunchAbort == nil { preLaunchAbort = error }
                gateLock.unlock()
                return
            }
            gateLock.unlock()
            ioQueue.async { self.abortOnQueue(error) }
        }

        private func launchOnQueue(continuation: CheckedContinuation<ProcessOutcome, Error>) {
            self.continuation = continuation

            gateLock.lock()
            if let pending = preLaunchAbort {
                gateLock.unlock()
                finishOnQueue(.failure(pending))
                return
            }
            launched = true
            gateLock.unlock()

            if StudioCLI.activeRegistry.isShuttingDown {
                finishOnQueue(.failure(.cancelled))
                return
            }

            guard let pipes = makePipeTriple() else {
                finishOnQueue(.failure(.launchFailed))
                return
            }

            let pid = spawnIsolatedChild(stdinPipe: pipes.stdin, stdoutPipe: pipes.stdout, stderrPipe: pipes.stderr)
            _ = Darwin.close(pipes.stdin.readFD)
            _ = Darwin.close(pipes.stdout.writeFD)
            _ = Darwin.close(pipes.stderr.writeFD)

            guard pid > 0 else {
                _ = Darwin.close(pipes.stdin.writeFD)
                _ = Darwin.close(pipes.stdout.readFD)
                _ = Darwin.close(pipes.stderr.readFD)
                finishOnQueue(.failure(.launchFailed))
                return
            }

            self.childPid = pid
            switch StudioCLI.activeRegistry.registerProcessGroup(pid) {
            case .registered(let token):
                self.processGroupToken = token
            case .rejectedShuttingDown:
                // The child's isolated process group has already been SIGTERM + SIGKILLed
                // inside `registerProcessGroup` while holding the registry lock.
                _ = Darwin.close(pipes.stdin.writeFD)
                _ = Darwin.close(pipes.stdout.readFD)
                _ = Darwin.close(pipes.stderr.readFD)
                reapChildNowOnQueue(blocking: false)
                finishOnQueue(.failure(.cancelled))
                return
            case .invalid:
                break
            }
            StudioCLI.setNonBlocking(pipes.stdout.readFD)
            StudioCLI.setNonBlocking(pipes.stderr.readFD)

            attachReadSource(fd: pipes.stdout.readFD, isStdout: true)
            attachReadSource(fd: pipes.stderr.readFD, isStdout: false)
            attachStdinWriter(fd: pipes.stdin.writeFD)
            attachProcessWatcher(pid: pid)

            scheduleTimer(&timeoutTimer, after: timeout) { [weak self] in
                self?.abortOnQueue(.timedOut)
            }

            // Handle immediate exit before the process source was armed, without reaping early.
            var si = siginfo_t()
            let (waitRC, _) = DiagnosticLog.retryOnEINTR {
                si = siginfo_t()
                let rc = Darwin.waitid(P_PID, id_t(pid), &si, WEXITED | WNOHANG | WNOWAIT)
                return (rc, rc < 0 ? errno : 0)
            }
            if waitRC == 0, si.si_pid == pid {
                onChildExitedOnQueue()
            }
        }

        private func makePipeTriple() -> (stdin: PipePair, stdout: PipePair, stderr: PipePair)? {
            guard let stdin = PipePair.make() else { return nil }
            guard let stdout = PipePair.make() else { stdin.closeBoth(); return nil }
            guard let stderr = PipePair.make() else { stdin.closeBoth(); stdout.closeBoth(); return nil }
            return (stdin, stdout, stderr)
        }

        private func spawnIsolatedChild(
            stdinPipe: PipePair,
            stdoutPipe: PipePair,
            stderrPipe: PipePair
        ) -> pid_t {
            var fileActions: posix_spawn_file_actions_t?
            guard posix_spawn_file_actions_init(&fileActions) == 0 else { return -1 }
            defer { posix_spawn_file_actions_destroy(&fileActions) }

            var attr: posix_spawnattr_t?
            guard posix_spawnattr_init(&attr) == 0 else { return -1 }
            defer { posix_spawnattr_destroy(&attr) }

            guard posix_spawn_file_actions_addchdir_np(&fileActions, workingDirectory) == 0,
                  posix_spawn_file_actions_adddup2(&fileActions, stdinPipe.readFD, STDIN_FILENO) == 0,
                  posix_spawn_file_actions_adddup2(&fileActions, stdoutPipe.writeFD, STDOUT_FILENO) == 0,
                  posix_spawn_file_actions_adddup2(&fileActions, stderrPipe.writeFD, STDERR_FILENO) == 0,
                  posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
                  posix_spawnattr_setpgroup(&attr, 0) == 0
            else {
                return -1
            }

            let envStrings = environment.map { "\($0.key)=\($0.value)" }
            let spawned: pid_t? = StudioCLI.withCStringArray([sandboxExecPath] + arguments) { argv in
                StudioCLI.withCStringArray(envStrings) { envp in
                    var pid: pid_t = 0
                    let rc = posix_spawn(&pid, sandboxExecPath, &fileActions, &attr, argv, envp)
                    return rc == 0 ? pid : -1
                } ?? -1
            }
            return spawned ?? -1
        }

        private func scheduleTimer(_ slot: inout DispatchWorkItem?, after delay: TimeInterval, action: @escaping () -> Void) {
            slot?.cancel()
            let item = DispatchWorkItem(block: action)
            slot = item
            ioQueue.asyncAfter(deadline: .now() + delay, execute: item)
        }

        private func attachStdinWriter(fd: Int32) {
            if stdinData.isEmpty {
                _ = Darwin.close(fd)
                return
            }
            StudioCLI.setNonBlocking(fd)
            _ = Darwin.fcntl(fd, F_SETNOSIGPIPE, 1)

            let source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: ioQueue)
            source.setCancelHandler { _ = Darwin.close(fd) }
            source.setEventHandler { [weak self] in self?.writeStdinChunkOnQueue(fd: fd) }
            stdinSource = source
            source.resume()
        }

        private func writeStdinChunkOnQueue(fd: Int32) {
            while stdinOffset < stdinData.count {
                let (written, writeErr): (Int, Int32) = stdinData.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return (-1, EINVAL) }
                    let n = Darwin.write(fd, base.advanced(by: stdinOffset), stdinData.count - stdinOffset)
                    return (n, n < 0 ? errno : 0)
                }
                if written > 0 {
                    stdinOffset += written
                } else if written < 0, writeErr == EINTR {
                    continue
                } else if written < 0, (writeErr == EAGAIN || writeErr == EWOULDBLOCK) {
                    return
                } else {
                    cancelStdinOnQueue()
                    return
                }
            }
            cancelStdinOnQueue()
        }

        private func attachReadSource(fd: Int32, isStdout: Bool) {
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
            source.setCancelHandler { _ = Darwin.close(fd) }
            source.setEventHandler { [weak self] in self?.readChunkOnQueue(fd: fd, isStdout: isStdout) }
            if isStdout { stdoutSource = source } else { stderrSource = source }
            source.resume()
        }

        private func readChunkOnQueue(fd: Int32, isStdout: Bool) {
            if completed || abortError != nil {
                closeReadSourceOnQueue(isStdout: isStdout)
                return
            }

            let limit = isStdout ? maxStdoutBytes : maxStderrBytes
            var scratch = [UInt8](repeating: 0, count: 16 * 1024)

            while true {
                let (count, readErr): (Int, Int32) = scratch.withUnsafeMutableBytes { buf in
                    guard let base = buf.baseAddress else { return (-1, EINVAL) }
                    let n = Darwin.read(fd, base, buf.count)
                    return (n, n < 0 ? errno : 0)
                }
                if count > 0 {
                    let currentCount = isStdout ? stdoutData.count : stderrData.count
                    if currentCount + count > limit {
                        abortOnQueue(.outputLimitExceeded)
                        return
                    }
                    if isStdout {
                        stdoutData.append(contentsOf: scratch[0..<count])
                    } else {
                        stderrData.append(contentsOf: scratch[0..<count])
                    }
                } else if count == 0 {
                    closeReadSourceOnQueue(isStdout: isStdout)
                    tryCompleteNormalOnQueue()
                    return
                } else if readErr == EINTR {
                    continue
                } else if readErr == EAGAIN || readErr == EWOULDBLOCK {
                    return
                } else {
                    closeReadSourceOnQueue(isStdout: isStdout)
                    tryCompleteNormalOnQueue()
                    return
                }
            }
        }

        private func attachProcessWatcher(pid: pid_t) {
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: ioQueue)
            // Strong capture keeps `self` alive until the child is reaped and `processSource` is cleared.
            source.setEventHandler { self.onChildExitedOnQueue() }
            processSource = source
            source.resume()
        }

        private func onChildExitedOnQueue() {
            guard !completed, !childExited else { return }
            childExited = true
            escalationTimer?.cancel()
            escalationTimer = nil

            if let abortError {
                // Kill any surviving SIGTERM-ignoring descendants in the isolated PGID
                // BEFORE reaping `childPid` (while `childPid` cannot be recycled by the OS).
                StudioCLI.signalIsolatedProcessGroup(pid: childPid, signal: SIGKILL)
                reapChildNowOnQueue(blocking: true)
                finishOnQueue(.failure(abortError))
                return
            }

            if stdoutClosed && stderrClosed {
                reapChildNowOnQueue(blocking: true)
                finishNormalOnQueue()
                return
            }

            // Direct child exited while pipes remain open (buffered output or a stray
            // descendant holding pipes). Keep `childPid` unreaped during this bounded window
            // so the PGID cannot be recycled before signaling stray descendants.
            if postExitTimer == nil {
                scheduleTimer(&postExitTimer, after: StudioCLI.postExitPipeGraceSeconds) { [weak self] in
                    self?.cleanupLingeringDescendantsAfterExitOnQueue()
                }
            }
        }

        private func reapChildNowOnQueue(blocking: Bool) {
            guard childPid > 0, exitCode == nil else { return }
            // Unregister BEFORE calling `waitpid` so shutdown termination can
            // never signal a recycled PID once XNU reaps this child.
            if let token = processGroupToken {
                processGroupToken = nil
                StudioCLI.activeRegistry.unregisterProcessGroup(token)
            }
            // XNU delivers kqueue `NOTE_EXIT` during `proc_exit` slightly before marking
            // the child `SZOMB`. When `childExited` is already confirmed, a blocking
            // `waitpid(..., 0)` finishes in microseconds and always yields the true exit
            // status without leaking a zombie or falling back to `-1`. When `!childExited`
            // (e.g. abort hard-cap on an unkillable D-state child), keep `WNOHANG` so
            // `ioQueue` can never block indefinitely.
            let options: Int32 = (blocking && childExited) ? 0 : WNOHANG
            var status: Int32 = 0
            while true {
                let rc = Darwin.waitpid(childPid, &status, options)
                if rc == childPid {
                    exitCode = StudioCLI.decodeWaitStatus(status)
                    processSource?.setEventHandler {}
                    processSource?.cancel()
                    processSource = nil
                    return
                } else if rc < 0 {
                    let waitErr = errno
                    if waitErr == EINTR {
                        continue
                    } else if waitErr == ECHILD {
                        exitCode = -1
                        processSource?.setEventHandler {}
                        processSource?.cancel()
                        processSource = nil
                        return
                    } else {
                        return
                    }
                } else {
                    return
                }
            }
        }

        private func cleanupLingeringDescendantsAfterExitOnQueue() {
            guard !completed, abortError == nil else { return }
            StudioCLI.signalIsolatedProcessGroup(pid: childPid, signal: SIGTERM)

            let remaining = max(0.05, StudioCLI.postExitPipeKillCapSeconds - StudioCLI.postExitPipeGraceSeconds)
            scheduleTimer(&hardCapTimer, after: remaining) { [weak self] in
                guard let self, !self.completed, self.abortError == nil else { return }
                StudioCLI.signalIsolatedProcessGroup(pid: self.childPid, signal: SIGKILL)
                self.reapChildNowOnQueue(blocking: true)
                self.cancelAllIOOnQueue()
                self.finishNormalOnQueue()
            }
        }

        private func abortOnQueue(_ error: StudioCLIError) {
            if completed { return }
            if abortError == nil { abortError = error }

            timeoutTimer?.cancel()
            timeoutTimer = nil
            postExitTimer?.cancel()
            postExitTimer = nil

            // Close all pipe handles immediately so descendants holding pipes cannot block us.
            cancelAllIOOnQueue()

            if childExited || exitCode != nil {
                if exitCode == nil {
                    StudioCLI.signalIsolatedProcessGroup(pid: childPid, signal: SIGKILL)
                    reapChildNowOnQueue(blocking: true)
                }
                finishOnQueue(.failure(abortError!))
                return
            }

            if childPid > 0 {
                StudioCLI.signalIsolatedProcessGroup(pid: childPid, signal: SIGTERM)
            }

            if escalationTimer == nil {
                scheduleTimer(&escalationTimer, after: StudioCLI.sigtermGraceSeconds) { [weak self] in
                    guard let self, !self.childExited, self.exitCode == nil, self.childPid > 0 else { return }
                    StudioCLI.signalIsolatedProcessGroup(pid: self.childPid, signal: SIGKILL)
                }
            }

            if hardCapTimer == nil {
                scheduleTimer(&hardCapTimer, after: StudioCLI.abortReapCapSeconds) { [weak self] in
                    guard let self, !self.completed else { return }
                    if self.exitCode == nil, self.childPid > 0 {
                        StudioCLI.signalIsolatedProcessGroup(pid: self.childPid, signal: SIGKILL)
                        self.reapChildNowOnQueue(blocking: false)
                    }
                    if !self.completed {
                        self.finishOnQueue(.failure(self.abortError ?? error))
                    }
                }
            }
        }

        private func tryCompleteNormalOnQueue() {
            guard !completed, abortError == nil, childExited, stdoutClosed, stderrClosed else { return }
            reapChildNowOnQueue(blocking: true)
            finishNormalOnQueue()
        }

        private func finishNormalOnQueue() {
            guard !completed else { return }
            let code = exitCode ?? -1
            if (code == 65 || code == 71),
               String(decoding: stderrData, as: UTF8.self).contains("sandbox-exec:") {
                finishOnQueue(.failure(.isolationUnavailable))
            } else {
                finishOnQueue(.success(ProcessOutcome(exitCode: code, stdout: stdoutData, stderr: stderrData)))
            }
        }

        private func finishOnQueue(_ result: Result<ProcessOutcome, StudioCLIError>) {
            guard !completed else { return }
            completed = true
            timeoutTimer?.cancel(); timeoutTimer = nil
            escalationTimer?.cancel(); escalationTimer = nil
            hardCapTimer?.cancel(); hardCapTimer = nil
            postExitTimer?.cancel(); postExitTimer = nil
            if let token = processGroupToken {
                processGroupToken = nil
                StudioCLI.activeRegistry.unregisterProcessGroup(token)
            }
            if exitCode == nil, childPid > 0 {
                StudioCLI.reapOrphanChildInBackground(pid: childPid)
            }
            childPid = 0
            processSource?.setEventHandler {}
            processSource?.cancel(); processSource = nil
            cancelAllIOOnQueue()

            let cont = continuation
            continuation = nil
            switch result {
            case .success(let outcome): cont?.resume(returning: outcome)
            case .failure(let error):   cont?.resume(throwing: error)
            }
        }

        private func cancelAllIOOnQueue() {
            cancelStdinOnQueue()
            closeReadSourceOnQueue(isStdout: true)
            closeReadSourceOnQueue(isStdout: false)
        }

        private func cancelStdinOnQueue() {
            stdinSource?.cancel()
            stdinSource = nil
        }

        private func closeReadSourceOnQueue(isStdout: Bool) {
            if isStdout {
                stdoutClosed = true
                stdoutSource?.cancel()
                stdoutSource = nil
            } else {
                stderrClosed = true
                stderrSource?.cancel()
                stderrSource = nil
            }
        }
    }

    private static func runSandboxedProcess(
        executablePath: String,
        arguments: [String],
        workspace: IsolatedWorkspace,
        policy: SandboxPolicy,
        environment: [String: String],
        stdinData: Data?,
        timeout: TimeInterval,
        maxStdoutBytes: Int,
        maxStderrBytes: Int,
        config: Configuration
    ) async throws -> ProcessOutcome {
        try Task.checkCancellation()
        if activeRegistry.isShuttingDown {
            throw StudioCLIError.cancelled
        }
        guard isValidExecutable(config.sandboxExecPath) else {
            throw StudioCLIError.isolationUnavailable
        }

        let profileText = try seatbeltProfile(workspace: workspace, policy: policy)
        try writePrivateFile(Data(profileText.utf8), to: workspace.sandboxProfileFile)

        let wrappedArgs = ["-f", workspace.sandboxProfileFile.path, "--", executablePath] + arguments
        let session = ProcessSession(
            sandboxExecPath: config.sandboxExecPath,
            arguments: wrappedArgs,
            workingDirectory: workspace.work.path,
            environment: environment,
            stdinData: stdinData,
            timeout: timeout,
            maxStdoutBytes: maxStdoutBytes,
            maxStderrBytes: maxStderrBytes
        )

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.start(continuation: continuation)
            }
        } onCancel: {
            session.requestAbort(.cancelled)
        }
    }
}
