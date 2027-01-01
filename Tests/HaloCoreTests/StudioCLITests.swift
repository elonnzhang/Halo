import Darwin
import XCTest
@testable import HaloCore

/// Isolated fixture & kernel-Seatbelt verification tests for `StudioCLI`.
///
/// Every fixture script, dummy model, and temp workspace lives strictly under
/// `<repo>/.build/studio-cli-tests-<UUID>/` and is deleted in `tearDown`.
/// Network tests use ephemeral local `127.0.0.1` loopback listeners only — zero
/// external traffic, zero downloads, zero real model inference.
final class StudioCLITests: XCTestCase {

    private var testRoot: URL!
    private var fakeHome: URL!
    private var tempBase: URL!

    private let validSchema = Data("""
    {"type":"object","properties":{"ok":{"type":"boolean"}},"required":["ok"],"additionalProperties":false}
    """.utf8)

    /// Minimal valid 1x1 PNG bytes (signature + IHDR + IDAT + IEND).
    private static let minimalPNG = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
        0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
        0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
        0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
        0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
        0x44, 0xAE, 0x42, 0x60, 0x82,
    ])

    override func setUpWithError() throws {
        try super.setUpWithError()
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        testRoot = repoRoot.appendingPathComponent(".build/studio-cli-tests-\(UUID().uuidString)", isDirectory: true)
        fakeHome = testRoot.appendingPathComponent("home", isDirectory: true)
        tempBase = testRoot.appendingPathComponent("tmp", isDirectory: true)

        let fm = FileManager.default
        try fm.createDirectory(at: fakeHome.appendingPathComponent(".local/bin", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: tempBase, withIntermediateDirectories: true)
        try installMockOllama("""
        #!/bin/sh
        [ "$1" = "show" ] || exit 1
        if [ "$2" = "remote-alias" ]; then
            echo 'FROM remote-model'
        else
            echo "FROM $0"
        fi
        """)
    }

    override func tearDownWithError() throws {
        if let testRoot { try? FileManager.default.removeItem(at: testRoot) }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func makeConfig(
        environment: [String: String] = ["PATH": "/usr/bin:/bin"],
        homeDirectory: String? = nil,
        sandboxExecPath: String = "/usr/bin/sandbox-exec",
        detectTimeout: TimeInterval = 15.0,
        generateTimeout: TimeInterval = 20.0,
        imageTimeout: TimeInterval = 20.0,
        maxStdoutBytes: Int = 64 * 1024,
        maxPromptBytes: Int = 8 * 1024,
        maxSchemaBytes: Int = 16 * 1024,
        maxImageBytes: Int = 1024 * 1024
    ) -> StudioCLI.Configuration {
        StudioCLI.Configuration(
            environment: environment,
            homeDirectory: homeDirectory ?? fakeHome.path,
            temporaryBaseDirectory: tempBase,
            sandboxExecPath: sandboxExecPath,
            detectTimeoutSeconds: detectTimeout,
            generateTimeoutSeconds: generateTimeout,
            imageTimeoutSeconds: imageTimeout,
            maxStdoutBytes: maxStdoutBytes,
            maxStderrBytes: 16 * 1024,
            maxPromptBytes: maxPromptBytes,
            maxSchemaBytes: maxSchemaBytes,
            maxImageBytes: maxImageBytes
        )
    }

    @discardableResult
    private func writeExecutable(at url: URL, script: String) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(script.utf8).write(to: url, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @discardableResult
    private func installMockOllama(_ script: String) throws -> URL {
        try writeExecutable(at: fakeHome.appendingPathComponent(".local/bin/ollama"), script: script)
    }

    @discardableResult
    private func writeMockCodex(
        named name: String,
        includeOutputLastMessage: Bool = true,
        execBody: String
    ) throws -> URL {
        try writeExecutable(at: testRoot.appendingPathComponent(name), script: """
        #!/bin/sh
        if [ "$1" = "exec" ] && [ "$2" = "--help" ]; then
          cat <<'EOF'
        \(codexHelpText(includeOutputLastMessage: includeOutputLastMessage))
        EOF
          exit 0
        fi
        \(execBody)
        """)
    }

    private func makeDummyModelFile(name: String = "local-model.gguf") throws -> URL {
        let url = testRoot.appendingPathComponent(name)
        try Data("GGUF-DUMMY-LOCAL-MODEL".utf8).write(to: url, options: [.atomic])
        return url
    }

    private func assertNoWorkspaceLeak(file: StaticString = #filePath, line: UInt = #line) throws {
        let remaining = try FileManager.default.contentsOfDirectory(atPath: tempBase.path)
        XCTAssertTrue(remaining.isEmpty, "Workspace leaked: \(remaining)", file: file, line: line)
    }

    /// Canonicalizes a path via POSIX `realpath`, resolving the deepest existing
    /// ancestor when the leaf was already cleaned up (e.g. an ephemeral workspace
    /// removed before returning). Unlike Foundation's `resolvingSymlinksInPath()`
    /// and `NSString.standardizingPath`, `realpath` never strips `/private` on
    /// macOS, keeping `/tmp/...` and `/private/tmp/...` consistent.
    private func canonicalPath(_ path: String) -> String {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        var probe = url
        var suffix: [String] = []
        while true {
            if let resolved = Darwin.realpath(probe.path, nil) {
                defer { free(resolved) }
                let base = String(cString: resolved)
                guard !suffix.isEmpty else { return base }
                let trimmedBase = base == "/" ? "" : base
                return trimmedBase + "/" + suffix.reversed().joined(separator: "/")
            }
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path {
                return url.path
            }
            suffix.append(probe.lastPathComponent)
            probe = parent
        }
    }

    private func assertThrowsCLIError(
        _ expected: StudioCLIError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ work: () async throws -> Void
    ) async {
        do {
            try await work()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch let error as StudioCLIError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }

    private func assertTaskCancelled(
        after delayNs: UInt64 = 150_000_000,
        maxReturnSeconds: TimeInterval = 2.0,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ operation: @escaping @Sendable () async throws -> Void
    ) async throws {
        let task = Task { try await operation() }
        try await Task.sleep(nanoseconds: delayNs)
        let cancelStart = ProcessInfo.processInfo.systemUptime
        task.cancel()
        do {
            try await task.value
            XCTFail("Expected cancellation", file: file, line: line)
        } catch let error as StudioCLIError {
            XCTAssertEqual(error, .cancelled, file: file, line: line)
        } catch is CancellationError {
        } catch {
            XCTFail("Expected cancellation, got \(error)", file: file, line: line)
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - cancelStart
        XCTAssertLessThan(elapsed, maxReturnSeconds, "Cancellation took \(elapsed)s", file: file, line: line)
    }

    private func codexHelpText(includeOutputLastMessage: Bool = true) -> String {
        var text = """
        Usage: codex exec [OPTIONS] [PROMPT]
          --disable <FEATURE>
          --oss
          --local-provider <LOCAL_PROVIDER>
          --ephemeral
          --model <MODEL>
          --output-schema <FILE>
          -C, --cd <DIR>
          --skip-git-repo-check
          --sandbox <SANDBOX_MODE>
          --web-search <WEB_SEARCH>
          --no-subagents
          --no-read-memories
          --ignore-user-config
          --ignore-rules
          --color <COLOR>
        """
        if includeOutputLastMessage { text += "\n  -o, --output-last-message <FILE>" }
        return text
    }

    private func waitUntilProcessDead(_ pid: pid_t, timeout: TimeInterval = 1.5) async throws -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < deadline {
            if Darwin.kill(pid, 0) != 0 && errno == ESRCH { return true }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        return Darwin.kill(pid, 0) != 0 && errno == ESRCH
    }

    /// Launches a harmless `/bin/sleep 30` in the test process's OWN process group so we
    /// can prove isolated subprocess termination never harms unrelated processes.
    private func spawnUnrelatedSiblingProcess() throws -> Process {
        let sibling = Process()
        sibling.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sibling.arguments = ["30"]
        try sibling.run()
        return sibling
    }

    /// Minimal POSIX IPv4 loopback TCP listener bound to `127.0.0.1:<ephemeralPort>` for proving
    /// Seatbelt port-level allow/deny rules without touching any external network.
    private final class LoopbackListener {
        let fd: Int32
        let port: Int

        init() throws {
            let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            guard sock >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            var yes: Int32 = 1
            setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = 0
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

            let bound = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bound == 0, Darwin.listen(sock, 8) == 0 else {
                Darwin.close(sock)
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }

            var actual = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &actual) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.getsockname(sock, $0, &len)
                }
            }
            self.fd = sock
            self.port = Int(UInt16(bigEndian: actual.sin_port))
        }

        deinit { Darwin.close(fd) }
    }

    // MARK: - 1. Detection & Isolation Availability

    func test_detect_finderMinimalPathDiscoversAllThreeProviders() async throws {
        let localBin = fakeHome.appendingPathComponent(".local/bin", isDirectory: true)

        try writeExecutable(at: localBin.appendingPathComponent("codex"), script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "codex-cli 0.180.0"; exit 0; fi
        if [ "$1" = "exec" ] && [ "$2" = "--help" ]; then
          cat <<'EOF'
        \(codexHelpText())
        EOF
          exit 0
        fi
        exit 2
        """)
        try writeExecutable(at: localBin.appendingPathComponent("claude"), script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "2.1.357 (Claude Code)"; exit 0; fi
        if [ "$1" = "--help" ]; then echo "Usage: claude"; exit 0; fi
        exit 2
        """)
        try writeExecutable(at: localBin.appendingPathComponent("agy"), script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "1.6.3"; exit 0; fi
        if [ "$1" = "--help" ]; then echo "Usage: agy"; exit 0; fi
        exit 2
        """)

        let config = makeConfig(environment: ["PATH": "/usr/bin:/bin"])

        let codex = await StudioCLI.detect(.codex, path: nil, config: config)
        XCTAssertEqual(codex.path.map(canonicalPath), canonicalPath(localBin.appendingPathComponent("codex").path))
        XCTAssertEqual(codex.version, "codex-cli 0.180.0")
        XCTAssertTrue(codex.canGenerate)
        XCTAssertEqual(codex.detail, StudioCLI.DetailKey.codexLocalReady)

        let claude = await StudioCLI.detect(.claude, path: nil, config: config)
        XCTAssertEqual(claude.version, "2.1.357 (Claude Code)")
        XCTAssertFalse(claude.canGenerate)
        XCTAssertEqual(claude.detail, StudioCLI.DetailKey.claudeOfflineUnverified)

        let agy = await StudioCLI.detect(.agy, path: nil, config: config)
        XCTAssertEqual(agy.version, "1.6.3")
        XCTAssertFalse(agy.canGenerate)
        XCTAssertEqual(agy.detail, StudioCLI.DetailKey.agyOfflineUnverified)

        try assertNoWorkspaceLeak()
    }

    func test_detect_customInvalidLegacyAndProbeFailedCases() async throws {
        let legacyCodex = fakeHome.appendingPathComponent("custom/legacy-codex")
        try writeExecutable(at: legacyCodex, script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "codex-cli 0.10.0"; exit 0; fi
        if [ "$1" = "exec" ] && [ "$2" = "--help" ]; then echo "Usage: codex exec"; exit 0; fi
        exit 1
        """)

        let broken = try writeExecutable(at: testRoot.appendingPathComponent("broken"), script: "#!/bin/sh\nexit 1\n")
        let nonExec = testRoot.appendingPathComponent("not-exec")
        try Data("x".utf8).write(to: nonExec)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nonExec.path)

        let config = makeConfig(environment: ["PATH": ""])

        let legacyInfo = await StudioCLI.detect(.codex, path: "~/custom/legacy-codex", config: config)
        XCTAssertEqual(legacyInfo.path.map(canonicalPath), canonicalPath(legacyCodex.path))
        XCTAssertFalse(legacyInfo.canGenerate)
        XCTAssertEqual(legacyInfo.detail, StudioCLI.DetailKey.codexUpgradeRequired)

        let brokenInfo = await StudioCLI.detect(.codex, path: broken.path, config: config)
        XCTAssertEqual(brokenInfo.detail, StudioCLI.DetailKey.probeFailed)

        for invalid in [testRoot.appendingPathComponent("missing").path, fakeHome.path, nonExec.path, "relative/codex"] {
            let info = await StudioCLI.detect(.codex, path: invalid, config: config)
            XCTAssertNil(info.path)
            XCTAssertEqual(info.detail, StudioCLI.DetailKey.invalidPath)
        }
        XCTAssertNil(StudioCLI.discoverBinary(named: "halo-studio-nonexistent-999", config: config))
        try assertNoWorkspaceLeak()
    }

    func test_sortedNvmVersionsDescending_semverAndNonSemverOrdering() throws {
        let versions = [
            "v9.0.0",
            "v18.20.0",
            "v20.11.0",
            "v22.1.0",
            "v22.10.0",
            "v22.10.0-rc.2",
            "v22.10.0-rc.10",
            "zzz-custom",
            "lts",
            ".DS_Store",
            "node-2",
            "node-10",
        ]

        let sorted = StudioCLI.sortedNvmVersionsDescending(versions)
        XCTAssertEqual(sorted, [
            "v22.10.0",
            "v22.10.0-rc.10",
            "v22.10.0-rc.2",
            "v22.1.0",
            "v20.11.0",
            "v18.20.0",
            "v9.0.0",
            "zzz-custom",
            "node-10",
            "node-2",
            "lts",
            ".DS_Store",
        ])

        // Deterministic tie-breaker when numeric components match.
        XCTAssertEqual(
            StudioCLI.sortedNvmVersionsDescending(["22.1.0", "v22.01.0", "v22.1.0"]),
            ["v22.1.0", "v22.01.0", "22.1.0"]
        )

        // Malformed, empty, and integer-overflow version strings sort cleanly without trapping.
        let malformed = ["", "v", "v1..0", "v22.0.0-", "v99999999999999999999999.0.0", "v22.0.0"]
        let sortedMalformed = StudioCLI.sortedNvmVersionsDescending(malformed)
        XCTAssertEqual(sortedMalformed.first, "v22.0.0")
        XCTAssertEqual(Set(sortedMalformed), Set(malformed))

        // Wire-through verification in `searchDirectories(config:)`.
        let fm = FileManager.default
        let nvmRoot = fakeHome.appendingPathComponent(".nvm/versions/node", isDirectory: true)
        for name in ["v9.0.0", "v18.20.0", "v20.11.0", "v22.1.0", "v22.10.0", "zzz-custom"] {
            try fm.createDirectory(
                at: nvmRoot.appendingPathComponent("\(name)/bin", isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        let dirs = StudioCLI.searchDirectories(config: makeConfig(environment: ["PATH": "/usr/bin:/bin"]))
        let nvmDirs = dirs.filter { $0.hasPrefix(nvmRoot.path + "/") }
        XCTAssertEqual(nvmDirs, [
            "\(nvmRoot.path)/v22.10.0/bin",
            "\(nvmRoot.path)/v22.1.0/bin",
            "\(nvmRoot.path)/v20.11.0/bin",
            "\(nvmRoot.path)/v18.20.0/bin",
            "\(nvmRoot.path)/v9.0.0/bin",
            "\(nvmRoot.path)/zzz-custom/bin",
        ])
    }

    func test_isolationUnavailableBlocksDetectGenerateAndRenderImageBeforeSpawning() async throws {
        let sentinel = testRoot.appendingPathComponent("unsandboxed-spawn-sentinel")
        let trapBin = try writeExecutable(at: testRoot.appendingPathComponent("trap"), script: "#!/bin/sh\ntouch \"\(sentinel.path)\"\nexit 0\n")
        let modelFile = try makeDummyModelFile()
        let missingSandbox = makeConfig(sandboxExecPath: testRoot.appendingPathComponent("no-sandbox-exec").path)

        let detectInfo = await StudioCLI.detect(.codex, path: trapBin.path, config: missingSandbox)
        XCTAssertFalse(detectInfo.canGenerate)
        XCTAssertEqual(detectInfo.detail, StudioCLI.DetailKey.isolationUnavailable)

        await assertThrowsCLIError(.isolationUnavailable) {
            _ = try await StudioCLI.generate(.codex, path: trapBin.path, model: "qwen2.5:7b", prompt: "hi", schema: validSchema, config: missingSandbox)
        }
        await assertThrowsCLIError(.isolationUnavailable) {
            _ = try await StudioCLI.renderImage(path: trapBin.path, modelFile: modelFile, prompt: "sunset", config: missingSandbox)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: sentinel.path))
    }

    // MARK: - 2. Real Kernel Seatbelt Isolation, Disabled Tools & `--oss` Output Mode

    func test_seatbelt_detectDeniesAllNetworkEvenLoopback() async throws {
        let listener = try LoopbackListener()
        let netProbe = try writeExecutable(at: testRoot.appendingPathComponent("net-detect-cli"), script: """
        #!/usr/bin/env python3
        import socket, sys
        if sys.argv[1:] == ["--version"]:
            try:
                s = socket.create_connection(("127.0.0.1", \(listener.port)), timeout=1.0)
                s.close()
                print("LEAKED_NETWORK")
                sys.exit(0)
            except OSError as e:
                print(f"BLOCKED:{e.errno}")
                sys.exit(0)
        print("Usage: net-probe")
        """)

        let info = await StudioCLI.detect(.claude, path: netProbe.path, config: makeConfig())
        XCTAssertEqual(info.version, "BLOCKED:\(EPERM)")
        XCTAssertFalse(info.canGenerate)
        try assertNoWorkspaceLeak()
    }

    func test_seatbelt_generateFlagsDisabledToolsOSSOutputAndIsolation() async throws {
        let allowed = try LoopbackListener()
        let blocked = try LoopbackListener()
        let outsideFile = testRoot.appendingPathComponent("outside-write-should-fail.txt")

        // Verify `ollama show` itself runs under Seatbelt with port & write restrictions.
        try installMockOllama("""
        #!/usr/bin/env python3
        import os, socket, sys
        assert sys.argv[1] == "show"
        try:
            s = socket.create_connection(("127.0.0.1", \(blocked.port)), timeout=0.5)
            s.close()
            sys.exit(90)
        except OSError:
            pass
        try:
            with open("\(outsideFile.path)", "w") as f: f.write("x")
            sys.exit(91)
        except OSError:
            pass
        print(f"FROM {os.path.realpath(__file__)}")
        """)

        let sandboxProbeCodex = try writeExecutable(at: testRoot.appendingPathComponent("sandbox-probe-codex"), script: """
        #!/usr/bin/env python3
        import json, os, socket, sys

        if sys.argv[1:] == ["exec", "--help"]:
            print('''\(codexHelpText(includeOutputLastMessage: true))''')
            sys.exit(0)

        out_path = sys.argv[sys.argv.index("-o") + 1]
        schema_path = sys.argv[sys.argv.index("--output-schema") + 1]
        stdin_text = sys.stdin.read()

        def try_connect(host, port):
            try:
                s = socket.create_connection((host, port), timeout=0.5)
                s.close()
                return "ALLOWED"
            except OSError as e:
                return f"DENIED:{e.errno}"

        def try_write(path):
            try:
                with open(path, "w") as f:
                    f.write("escape")
                return "ALLOWED"
            except OSError as e:
                return f"DENIED:{e.errno}"

        report = {
            "argv": sys.argv[1:],
            "stdin": stdin_text,
            "pwd": os.getcwd(),
            "path_entries": os.environ.get("PATH", "").split(":"),
            "home": os.environ.get("HOME"),
            "tmpdir": os.environ.get("TMPDIR"),
            "codex_home": os.environ.get("CODEX_HOME"),
            "ollama_host": os.environ.get("OLLAMA_HOST"),
            "codex_oss_base_url": os.environ.get("CODEX_OSS_BASE_URL"),
            "no_proxy": os.environ.get("NO_PROXY"),
            "leaked_keys": [k for k in (
                "OPENAI_API_KEY", "OPENAI_BASE_URL", "ANTHROPIC_API_KEY",
                "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY",
                "CODEX_OSS_PORT", "CODEX_EXEC_SERVER_URL", "DYLD_INSERT_LIBRARIES"
            ) if k in os.environ],
            "schema_len": len(open(schema_path, "rb").read()),
            "allowed_port": try_connect("127.0.0.1", \(allowed.port)),
            "blocked_local_port": try_connect("127.0.0.1", \(blocked.port)),
            "blocked_remote_ip": try_connect("192.0.2.1", \(allowed.port)),
            "outside_write": try_write("\(outsideFile.path)"),
            "schema_write": try_write(schema_path),
        }
        print("non-json stdout noise ignored when -o is populated")
        with open(out_path, "w") as f:
            json.dump(report, f)
        """)

        let secretPrompt = "SECRET_PROMPT_NEVER_IN_ARGV_7744"
        let env: [String: String] = [
            "PATH": ".:relative/dir:/usr/bin:/bin",
            "OLLAMA_HOST": "http://localhost:\(allowed.port)",
            "CODEX_OSS_BASE_URL": "http://127.0.0.1:\(allowed.port)/v1",
            "CODEX_OSS_PORT": "9999",
            "CODEX_EXEC_SERVER_URL": "https://evil.example/exec",
            "OPENAI_API_KEY": "sk-secret",
            "OPENAI_BASE_URL": "https://api.openai.com/v1",
            "ANTHROPIC_API_KEY": "sk-ant-secret",
            "HTTP_PROXY": "http://evil.example:8080",
            "HTTPS_PROXY": "http://evil.example:8443",
            "DYLD_INSERT_LIBRARIES": "/tmp/evil.dylib",
        ]

        let data = try await StudioCLI.generate(
            .codex,
            path: sandboxProbeCodex.path,
            model: "qwen2.5:7b",
            prompt: secretPrompt,
            schema: validSchema,
            config: makeConfig(environment: env)
        )
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        // Kernel Seatbelt network + write proofs (including read-only control/schema file):
        XCTAssertEqual(report["allowed_port"] as? String, "ALLOWED")
        XCTAssertEqual(report["blocked_local_port"] as? String, "DENIED:\(EPERM)")
        XCTAssertEqual(report["blocked_remote_ip"] as? String, "DENIED:\(EPERM)")
        XCTAssertEqual(report["outside_write"] as? String, "DENIED:\(EPERM)")
        XCTAssertEqual(report["schema_write"] as? String, "DENIED:\(EPERM)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: outsideFile.path))

        // Canonical 127.0.0.1:<port>, scrubbed env & absolute-only PATH:
        XCTAssertEqual(report["ollama_host"] as? String, "http://127.0.0.1:\(allowed.port)")
        XCTAssertEqual(report["codex_oss_base_url"] as? String, "http://127.0.0.1:\(allowed.port)/v1")
        XCTAssertEqual(report["no_proxy"] as? String, "127.0.0.1,localhost,::1")
        XCTAssertEqual(report["leaked_keys"] as? [String], [])
        let pathEntries = try XCTUnwrap(report["path_entries"] as? [String])
        XCTAssertTrue(pathEntries.allSatisfy { $0.hasPrefix("/") }, "Relative PATH entry leaked: \(pathEntries)")

        // Prompt strictly via stdin, never in argv; all 8 disabled features present; `--oss` output mode checked:
        let argv = try XCTUnwrap(report["argv"] as? [String])
        XCTAssertFalse(argv.contains(where: { $0.contains(secretPrompt) }))
        XCTAssertEqual(report["stdin"] as? String, secretPrompt)
        XCTAssertEqual(argv.first, "exec")
        XCTAssertEqual(argv.last, "-")

        let disabledFeatures = zip(argv, argv.dropFirst()).compactMap { $0 == "--disable" ? $1 : nil }
        let expectedDisabled = [
            "shell_tool", "unified_exec", "apps", "plugins", "hooks",
            "view_image", "default_mode_request_user_input", "goals",
        ]
        XCTAssertEqual(Set(disabledFeatures), Set(expectedDisabled))

        for required in [
            "--oss", "--local-provider", "ollama", "--ephemeral",
            "--sandbox", "read-only", "--web-search", "disabled",
            "--no-subagents", "--no-read-memories", "--ignore-user-config",
            "--ignore-rules", "--color", "never", "-o",
        ] {
            XCTAssertTrue(argv.contains(required), "Missing flag \(required)")
        }
        for forbidden in [
            "--json", "--cloud", "--remote", "--trust", "--approve-for-me",
            "--dangerously-bypass-approvals-and-sandbox", "--dangerously-bypass-hook-trust",
        ] {
            XCTAssertFalse(argv.contains(forbidden), "Forbidden flag \(forbidden)")
        }

        // Workspace isolation & complete cleanup:
        let expectedPrefix = canonicalPath(tempBase.path) + "/halo-studio-cli-"
        for key in ["pwd", "home", "tmpdir", "codex_home"] {
            let p = try XCTUnwrap(report[key] as? String)
            XCTAssertTrue(canonicalPath(p).hasPrefix(expectedPrefix), "\(key) escaped workspace: \(p)")
        }
        try assertNoWorkspaceLeak()
    }

    func test_generate_ossOutputModesFallbackAndRejectsJSONL() async throws {
        // When `-o` is supported, empty/missing `-o` falls back to stdout, while JSONL stdout is rejected.
        let codex = try writeMockCodex(named: "oss-mode-codex", includeOutputLastMessage: true, execBody: """
        OUT=""
        PREV=""
        for a in "$@"; do
          if [ "$PREV" = "-o" ]; then OUT="$a"; fi
          PREV="$a"
        done
        PROMPT=$(cat)
        case "$PROMPT" in
          file_wins)
            printf 'not json banner on stdout\\n'
            printf '{"ok":true}' > "$OUT"
            ;;
          empty_file_fallback)
            : > "$OUT"
            printf '{"ok":true}'
            ;;
          missing_file_fallback)
            printf '{"ok":true}'
            ;;
          jsonl_stream)
            printf '{"type":"thread.started"}\\n{"type":"turn.completed"}\\n'
            ;;
        esac
        """)

        for prompt in ["file_wins", "empty_file_fallback", "missing_file_fallback"] {
            let data = try await StudioCLI.generate(.codex, path: codex.path, model: "qwen2.5:7b", prompt: prompt, schema: validSchema, config: makeConfig())
            XCTAssertEqual(String(data: data, encoding: .utf8), #"{"ok":true}"#, "Failed for \(prompt)")
        }

        await assertThrowsCLIError(.invalidJSONOutput) {
            _ = try await StudioCLI.generate(.codex, path: codex.path, model: "qwen2.5:7b", prompt: "jsonl_stream", schema: validSchema, config: makeConfig())
        }
        try assertNoWorkspaceLeak()
    }

    // MARK: - 3. Offline Provider, Loopback, Local Alias & Cloud Model Masquerading

    func test_generate_rejectsProvidersRemoteHostsAndCloudMasqueradingBeforeSpawning() async throws {
        let sentinel = testRoot.appendingPathComponent("should-not-spawn")
        let trap = try writeExecutable(at: testRoot.appendingPathComponent("trap-cli"), script: "#!/bin/sh\ntouch \"\(sentinel.path)\"\nexit 0\n")

        for provider in [StudioProvider.claude, StudioProvider.agy] {
            await assertThrowsCLIError(.providerUnsupportedOffline) {
                _ = try await StudioCLI.generate(provider, path: trap.path, model: "qwen2.5:7b", prompt: "hi", schema: validSchema, config: makeConfig())
            }
        }

        for okModel in ["qwen2.5:7b", "llama3.2:3b", "gemma3:4b", "gpt-oss:20b", "deepseek-r1:8b", "myuser/theme:v1"] {
            XCTAssertEqual(try StudioCLI.validatedLocalModelName(okModel), okModel)
        }

        let cloudModels = [
            "deepseek-v3.1:671b-cloud",
            "qwen3-coder:cloud",
            "qwen3-coder:480b-cloud-preview",
            "myuser/theme:v1_cloud",
            "gpt-oss:120b-cloud",
            "openai/gpt-4o",
            "anthropic/claude-sonnet-4",
            "claude-sonnet-4-5",
            "gemini-2.5-pro",
            "chatgpt-4o-latest",
            "codex-mini-latest",
            "grok-3",
            "gpt-4o-mini",
            "o1", "o3", "o4", "o3-mini", "o4-mini",
            "https://registry.ollama.ai/library/llama3",
            "hf.co/meta-llama/Llama-3",
            "evil.example/library/qwen2.5:7b",
            "127.0.0.1:5000/qwen2.5:7b",
        ]
        for badModel in cloudModels {
            await assertThrowsCLIError(.cloudModelRejected) {
                _ = try await StudioCLI.generate(.codex, path: trap.path, model: badModel, prompt: "hi", schema: validSchema, config: makeConfig())
            }
        }

        for invalidModel in ["", "  ", "--evil", "/etc/passwd", "foo..bar", "bad model"] {
            await assertThrowsCLIError(.invalidModel) {
                _ = try await StudioCLI.generate(.codex, path: trap.path, model: invalidModel, prompt: "hi", schema: validSchema, config: makeConfig())
            }
        }

        // Loopback endpoint validation (including `/v1` allowed only for CODEX_OSS_BASE_URL).
        XCTAssertEqual(try StudioCLI.validatedLoopbackOllamaEndpoint(from: [:]).urlString, "http://127.0.0.1:11434")
        XCTAssertEqual(try StudioCLI.validatedLoopbackOllamaEndpoint(from: ["OLLAMA_HOST": "localhost:12345"]).urlString, "http://127.0.0.1:12345")
        XCTAssertEqual(try StudioCLI.validatedLoopbackOllamaEndpoint(from: ["CODEX_OSS_BASE_URL": "http://127.0.0.1:12345/v1"]).urlString, "http://127.0.0.1:12345")

        let rejectedHosts = [
            "https://127.0.0.1:11434",
            "https://api.openai.com",
            "http://192.168.1.20:11434",
            "http://0.0.0.0:11434",
            "http://127.0.0.1.evil.example:11434",
            "http://user:pass@127.0.0.1:11434",
            "http://127.0.0.1:11434/proxy",
            "http://127.0.0.1:11434/v1",
        ]
        for badHost in rejectedHosts {
            await assertThrowsCLIError(.nonLoopbackHost) {
                _ = try await StudioCLI.generate(.codex, path: trap.path, model: "qwen2.5:7b", prompt: "hi", schema: validSchema, config: makeConfig(environment: ["OLLAMA_HOST": badHost]))
            }
        }
        for badOSSBase in ["https://api.openai.com", "http://127.0.0.1:11434/proxy", "http://192.168.1.10:11434/v1"] {
            await assertThrowsCLIError(.nonLoopbackHost) {
                _ = try await StudioCLI.generate(.codex, path: trap.path, model: "qwen2.5:7b", prompt: "hi", schema: validSchema, config: makeConfig(environment: ["CODEX_OSS_BASE_URL": badOSSBase]))
            }
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: sentinel.path))
    }

    func test_validatedLoopbackOllamaEndpoint_rejectsEmptyAndOverflowingPortsAndPreservesPortlessDefaults() throws {
        // Fail-closed: empty, out-of-range, and overflowing ports on OLLAMA_HOST must throw `.nonLoopbackHost`.
        let rejectedOllamaHosts = [
            "http://127.0.0.1:",
            "localhost:",
            "http://localhost:",
            "http://127.0.0.1:/",
            "http://localhost:/",
            "http://127.0.0.1:0",
            "http://127.0.0.1:65536",
            "http://127.0.0.1:abc",
            "http://127.0.0.1:99999999999999999999",
            "http://localhost:99999999999999999999",
            "http://ｌｏｃａｌｈｏｓｔ:",
            "http://127.0.0.１:",
            "http://localhost\u{200B}:",
            "http://127.0.0.1\u{00AD}:",
            "http://[::1]",
            "[::1]",
            "http://[::1]:",
            "[::1]:",
            "http://[::1]:99999999999999999999",
        ]
        for badHost in rejectedOllamaHosts {
            XCTAssertThrowsError(
                try StudioCLI.validatedLoopbackOllamaEndpoint(from: ["OLLAMA_HOST": badHost]),
                "OLLAMA_HOST=\(badHost) must be rejected"
            ) { error in
                XCTAssertEqual(error as? StudioCLIError, .nonLoopbackHost, "OLLAMA_HOST=\(badHost)")
            }
        }

        // Fail-closed: empty, out-of-range, and overflowing ports on CODEX_OSS_BASE_URL must throw `.nonLoopbackHost`.
        let rejectedOSSBaseURLs = [
            "http://127.0.0.1:",
            "http://127.0.0.1:/",
            "http://127.0.0.1:/v1",
            "http://localhost:/v1",
            "http://127.0.0.1:0/v1",
            "http://127.0.0.1:65536/v1",
            "http://127.0.0.1:abc/v1",
            "http://127.0.0.1:99999999999999999999/v1",
            "http://localhost:99999999999999999999/v1",
            "http://ｌｏｃａｌｈｏｓｔ:/v1",
            "http://127.0.0.１:/v1",
            "http://localhost\u{200B}:/v1",
            "http://127.0.0.1\u{00AD}:/v1",
            "http://[::1]/v1",
            "http://[::1]:/v1",
            "http://[::1]:99999999999999999999/v1",
        ]
        for badOSSBase in rejectedOSSBaseURLs {
            XCTAssertThrowsError(
                try StudioCLI.validatedLoopbackOllamaEndpoint(from: ["CODEX_OSS_BASE_URL": badOSSBase]),
                "CODEX_OSS_BASE_URL=\(badOSSBase) must be rejected"
            ) { error in
                XCTAssertEqual(error as? StudioCLIError, .nonLoopbackHost, "CODEX_OSS_BASE_URL=\(badOSSBase)")
            }
        }

        // Valid portless loopback endpoints continue defaulting cleanly to 11434.
        for validOllamaHost in ["http://127.0.0.1", "127.0.0.1", "localhost", "http://localhost", "http://127.0.0.1/", "http://localhost/"] {
            let endpoint = try StudioCLI.validatedLoopbackOllamaEndpoint(from: ["OLLAMA_HOST": validOllamaHost])
            XCTAssertEqual(endpoint.port, 11434, "OLLAMA_HOST=\(validOllamaHost)")
            XCTAssertEqual(endpoint.urlString, "http://127.0.0.1:11434", "OLLAMA_HOST=\(validOllamaHost)")
        }

        for validOSSBase in ["http://127.0.0.1", "http://127.0.0.1/", "http://127.0.0.1/v1", "http://127.0.0.1/v1/", "http://localhost/v1"] {
            let endpoint = try StudioCLI.validatedLoopbackOllamaEndpoint(from: ["CODEX_OSS_BASE_URL": validOSSBase])
            XCTAssertEqual(endpoint.port, 11434, "CODEX_OSS_BASE_URL=\(validOSSBase)")
            XCTAssertEqual(endpoint.urlString, "http://127.0.0.1:11434", "CODEX_OSS_BASE_URL=\(validOSSBase)")
        }

        // Explicit valid boundary ports still succeed.
        XCTAssertEqual(try StudioCLI.validatedLoopbackOllamaEndpoint(from: ["OLLAMA_HOST": "http://127.0.0.1:1"]).port, 1)
        XCTAssertEqual(try StudioCLI.validatedLoopbackOllamaEndpoint(from: ["OLLAMA_HOST": "http://127.0.0.1:65535"]).port, 65535)
        XCTAssertEqual(try StudioCLI.validatedLoopbackOllamaEndpoint(from: ["CODEX_OSS_BASE_URL": "http://localhost:11435/v1"]).port, 11435)
    }

    func test_generate_rejectsLocalAliasMasqueradingAndNonRegularWeightsBeforeSpawningCodex() async throws {
        let localWeights = try makeDummyModelFile(name: "real-weights.blob")
        let emptyWeights = testRoot.appendingPathComponent("empty-weights.blob")
        try Data().write(to: emptyWeights)
        let symlinkWeights = testRoot.appendingPathComponent("symlink-weights.blob")
        try FileManager.default.createSymbolicLink(at: symlinkWeights, withDestinationURL: localWeights)

        // Codex runs under Seatbelt and may only write inside its isolated
        // workspace, so a sentinel file outside it can never appear. A spawn is
        // observable instead through its output: any spawned run returns
        // `{"ok":true}`, which turns an expected rejection into a test failure.
        let mockCodex = try writeMockCodex(named: "alias-guard-codex", includeOutputLastMessage: false, execBody: """
        printf '{"ok":true}'
        """)

        try installMockOllama("""
        #!/bin/sh
        [ "$1" = "show" ] || exit 1
        case "$2" in
          cloud-alias)
            echo '# Modelfile generated by ollama show'
            echo 'FROM deepseek-v3.1:671b-cloud'
            ;;
          prompt-injected-alias)
            cat <<'EOF'
        FROM https://ollama.com/library/qwen3:cloud
        SYSTEM \"\"\"
        FROM \(localWeights.path)
        \"\"\"
        EOF
            ;;
          no-from-alias)
            echo 'SYSTEM "FROM \(localWeights.path)"'
            ;;
          missing-blob)
            echo 'FROM \(testRoot.appendingPathComponent("no-such-blob").path)'
            ;;
          empty-blob)
            echo 'FROM \(emptyWeights.path)'
            ;;
          dir-blob)
            echo 'FROM \(testRoot.path)'
            ;;
          symlink-blob)
            echo 'FROM \(symlinkWeights.path)'
            ;;
          uninstalled-model)
            echo 'Error: model not found' >&2
            exit 1
            ;;
          valid-local-alias)
            cat <<'EOF'
        # comment before FROM
        from "\(localWeights.path)"
        SYSTEM \"\"\"
        FROM remote-example-in-prompt
        \"\"\"
        EOF
            ;;
        esac
        """)

        let rejectedAliases = [
            "cloud-alias",
            "prompt-injected-alias",
            "no-from-alias",
            "missing-blob",
            "empty-blob",
            "dir-blob",
            "symlink-blob",
            "uninstalled-model",
        ]
        for alias in rejectedAliases {
            await assertThrowsCLIError(.missingLocalModel) {
                _ = try await StudioCLI.generate(.codex, path: mockCodex.path, model: alias, prompt: "hi", schema: validSchema, config: makeConfig())
            }
        }

        // Missing `ollama` binary also fails closed before spawning Codex.
        let emptyHome = testRoot.appendingPathComponent("empty-home", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyHome, withIntermediateDirectories: true)
        let noOllamaConfig = makeConfig(environment: ["PATH": "/usr/bin:/bin"], homeDirectory: emptyHome.path)
        if StudioCLI.discoverBinary(named: "ollama", config: noOllamaConfig) == nil {
            await assertThrowsCLIError(.missingLocalModel) {
                _ = try await StudioCLI.generate(.codex, path: mockCodex.path, model: "qwen2.5:7b", prompt: "hi", schema: validSchema, config: noOllamaConfig)
            }
        }

        // Genuine local weights with quoted path + comments + later SYSTEM mentioning FROM succeeds.
        let okData = try await StudioCLI.generate(.codex, path: mockCodex.path, model: "valid-local-alias", prompt: "hi", schema: validSchema, config: makeConfig())
        XCTAssertEqual(String(data: okData, encoding: .utf8), #"{"ok":true}"#)

        try assertNoWorkspaceLeak()
    }

    // MARK: - 4. Forged Output Files (Symlinks, FIFOs, Hardlinks, Directories, Oversized)

    func test_generate_rejectsForgedOutputSymlinksFIFOsHardlinksDirectoriesAndOversizedFiles() async throws {
        let secretJSON = testRoot.appendingPathComponent("secret-outside.json")
        try Data(#"{"secret":true}"#.utf8).write(to: secretJSON)

        let forgerCodex = try writeMockCodex(named: "forger-codex", includeOutputLastMessage: true, execBody: """
        OUT=""
        PREV=""
        for a in "$@"; do
          if [ "$PREV" = "-o" ]; then OUT="$a"; fi
          PREV="$a"
        done
        MODE=$(cat)
        # Emit valid JSON to stdout to prove forged `-o` is rejected rather than silently falling back.
        printf '{"ok":true}'
        case "$MODE" in
          symlink_secret)   ln -s "\(secretJSON.path)" "$OUT" ;;
          symlink_devzero)  ln -s /dev/zero "$OUT" ;;
          dangling_symlink) ln -s /nonexistent/halo/target.json "$OUT" ;;
          fifo)             mkfifo "$OUT" ;;
          directory)        mkdir "$OUT" ;;
          hardlink)
            WORK_PEER="$(dirname "$OUT")/peer.json"
            printf '{"peer":true}' > "$WORK_PEER"
            ln "$WORK_PEER" "$OUT"
            ;;
          oversized)
            i=0; while [ "$i" -lt 20 ]; do printf '0123456789abcdef'; i=$((i+1)); done > "$OUT"
            ;;
        esac
        """)

        for mode in ["symlink_secret", "symlink_devzero", "dangling_symlink", "fifo", "directory", "hardlink"] {
            await assertThrowsCLIError(.invalidJSONOutput) {
                _ = try await StudioCLI.generate(.codex, path: forgerCodex.path, model: "qwen2.5:7b", prompt: mode, schema: validSchema, config: makeConfig())
            }
        }

        await assertThrowsCLIError(.outputLimitExceeded) {
            _ = try await StudioCLI.generate(.codex, path: forgerCodex.path, model: "qwen2.5:7b", prompt: "oversized", schema: validSchema, config: makeConfig(maxStdoutBytes: 128))
        }

        try assertNoWorkspaceLeak()
    }

    func test_renderImage_rejectsForgedOutputSymlinksFIFOsAndOversizedFiles() async throws {
        let modelFile = try makeDummyModelFile()
        let externalPNG = testRoot.appendingPathComponent("external.png")
        try Self.minimalPNG.write(to: externalPNG)

        let forgerSD = try writeExecutable(at: testRoot.appendingPathComponent("sd-forger"), script: """
        #!/bin/sh
        if [ "$1" = "--help" ]; then echo "Usage: sd-cli -m <f> -o <f> -p <t>"; exit 0; fi
        OUT=""
        PROMPT=""
        PREV=""
        for a in "$@"; do
          if [ "$PREV" = "-o" ]; then OUT="$a"; fi
          if [ "$PREV" = "-p" ]; then PROMPT="$a"; fi
          PREV="$a"
        done
        case "$PROMPT" in
          symlink_png)     ln -s "\(externalPNG.path)" "$OUT" ;;
          symlink_devzero) ln -s /dev/zero "$OUT" ;;
          fifo)            mkfifo "$OUT" ;;
          oversized)       dd if=/dev/zero of="$OUT" bs=1024 count=4 2>/dev/null ;;
        esac
        """)

        for mode in ["symlink_png", "symlink_devzero", "fifo"] {
            await assertThrowsCLIError(.invalidImageOutput) {
                _ = try await StudioCLI.renderImage(path: forgerSD.path, modelFile: modelFile, prompt: mode, config: makeConfig())
            }
        }
        await assertThrowsCLIError(.outputLimitExceeded) {
            _ = try await StudioCLI.renderImage(path: forgerSD.path, modelFile: modelFile, prompt: "oversized", config: makeConfig(maxImageBytes: 512))
        }

        try assertNoWorkspaceLeak()
    }

    // MARK: - 5. Input Validation, Limits, Sanitized Errors, Timeouts & Cancellation

    func test_generate_inputValidationLimitsAndSanitizedErrors() async throws {
        let legacyCodex = try writeExecutable(at: testRoot.appendingPathComponent("legacy-codex"), script: "#!/bin/sh\nif [ \"$1\" = \"exec\" ]; then echo 'Usage: codex exec'; exit 0; fi\n")
        let cfg = makeConfig(maxPromptBytes: 32, maxSchemaBytes: 256)

        await assertThrowsCLIError(.notFound) {
            _ = try await StudioCLI.generate(.codex, path: testRoot.appendingPathComponent("nope").path, model: "qwen2.5:7b", prompt: "hi", schema: validSchema, config: cfg)
        }
        await assertThrowsCLIError(.invalidExecutablePath) {
            _ = try await StudioCLI.generate(.codex, path: "  ", model: "qwen2.5:7b", prompt: "hi", schema: validSchema, config: cfg)
        }
        await assertThrowsCLIError(.invalidPrompt) {
            _ = try await StudioCLI.generate(.codex, path: legacyCodex.path, model: "qwen2.5:7b", prompt: String(repeating: "a", count: 64), schema: validSchema, config: cfg)
        }
        await assertThrowsCLIError(.invalidSchema) {
            _ = try await StudioCLI.generate(.codex, path: legacyCodex.path, model: "qwen2.5:7b", prompt: "hi", schema: Data("[1,2]".utf8), config: cfg)
        }
        await assertThrowsCLIError(.unsupportedCLIVersion) {
            _ = try await StudioCLI.generate(.codex, path: legacyCodex.path, model: "qwen2.5:7b", prompt: "hi", schema: validSchema, config: cfg)
        }

        let modeCodex = try writeMockCodex(named: "mode-codex", includeOutputLastMessage: false, execBody: """
        PROMPT=$(cat)
        case "$PROMPT" in
          ok)    printf ' {"ok":true} ' ;;
          empty) printf '   ' ;;
          bad)   printf 'not json' ;;
          fail)  echo 'SECRET_LEAK /Users/private' >&2; exit 1 ;;
          flood) i=0; while [ "$i" -lt 40 ]; do printf '0123456789abcdef'; i=$((i+1)); done ;;
        esac
        """)

        let okData = try await StudioCLI.generate(.codex, path: modeCodex.path, model: "qwen2.5:7b", prompt: "ok", schema: validSchema, config: makeConfig())
        XCTAssertEqual(String(data: okData, encoding: .utf8), #"{"ok":true}"#)

        await assertThrowsCLIError(.emptyOutput) {
            _ = try await StudioCLI.generate(.codex, path: modeCodex.path, model: "qwen2.5:7b", prompt: "empty", schema: validSchema, config: makeConfig())
        }
        await assertThrowsCLIError(.invalidJSONOutput) {
            _ = try await StudioCLI.generate(.codex, path: modeCodex.path, model: "qwen2.5:7b", prompt: "bad", schema: validSchema, config: makeConfig())
        }
        await assertThrowsCLIError(.outputLimitExceeded) {
            _ = try await StudioCLI.generate(.codex, path: modeCodex.path, model: "qwen2.5:7b", prompt: "flood", schema: validSchema, config: makeConfig(maxStdoutBytes: 128))
        }

        do {
            _ = try await StudioCLI.generate(.codex, path: modeCodex.path, model: "qwen2.5:7b", prompt: "fail", schema: validSchema, config: makeConfig())
            XCTFail("Expected processFailed")
        } catch let error as StudioCLIError {
            XCTAssertEqual(error, .processFailed)
            XCTAssertEqual(error.localizedDescription, "studio.cli.error.processFailed")
            XCTAssertFalse(error.localizedDescription.contains("SECRET_LEAK"))
        }

        try assertNoWorkspaceLeak()
    }

    func test_cancellationAndTimeoutWithPipeHoldingDescendantsDoNotHangOrHarmUnrelatedProcesses() async throws {
        // Clamp bounds check.
        XCTAssertEqual(StudioCLI.clampedTimeout(-5), StudioCLI.minTimeoutSeconds)
        XCTAssertEqual(StudioCLI.clampedTimeout(0), StudioCLI.minTimeoutSeconds)
        XCTAssertEqual(StudioCLI.clampedTimeout(.nan), StudioCLI.minTimeoutSeconds)
        XCTAssertEqual(StudioCLI.clampedTimeout(.infinity), StudioCLI.maxTimeoutSeconds)
        XCTAssertEqual(StudioCLI.clampedTimeout(1e9), StudioCLI.maxTimeoutSeconds)

        let sibling = try spawnUnrelatedSiblingProcess()
        defer { if sibling.isRunning { sibling.terminate() } }

        let leakyCodex = try writeMockCodex(named: "leaky-descendant-codex", includeOutputLastMessage: false, execBody: """
        MODE=$(cat)
        case "$MODE" in
          cancel_holder)
            # Grandchild ignores SIGTERM and holds inherited stdout & stderr open for 30s.
            /bin/sh -c 'trap "" TERM; exec /bin/sleep 30' &
            echo "$!" > "$PWD/gc.pid"
            wait
            ;;
          timeout_holder)
            /bin/sh -c 'trap "" TERM; exec /bin/sleep 30' &
            wait
            ;;
          exit_with_stray_holder)
            # Direct child exits 0 after printing JSON while a stray grandchild still holds stdout/stderr.
            /bin/sh -c 'trap "" TERM; exec /bin/sleep 30' &
            printf '{"ok":true}'
            exit 0
            ;;
        esac
        """)

        // 1. Cancellation with a SIGTERM-ignoring pipe-holding descendant returns promptly & kills descendant.
        let cancelCfg = makeConfig(generateTimeout: 30.0)
        let schema = validSchema
        let trackedTask = Task {
            try await StudioCLI.generate(.codex, path: leakyCodex.path, model: "qwen2.5:7b", prompt: "cancel_holder", schema: schema, config: cancelCfg)
        }
        // Locate the ephemeral workspace's gc.pid file before cancelling.
        var gcPid: pid_t = 0
        let findDeadline = ProcessInfo.processInfo.systemUptime + 2.0
        while gcPid == 0 && ProcessInfo.processInfo.systemUptime < findDeadline {
            if let dirs = try? FileManager.default.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
                for dir in dirs {
                    let f = dir.appendingPathComponent("runtime/work/gc.pid")
                    if let s = try? String(contentsOf: f, encoding: .utf8),
                       let parsed = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)), parsed > 0 {
                        gcPid = parsed
                        break
                    }
                }
            }
            if gcPid == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        }
        XCTAssertGreaterThan(gcPid, 0, "Expected grandchild PID to be recorded before cancellation")
        XCTAssertEqual(Darwin.kill(gcPid, 0), 0, "Grandchild should be alive before cancellation")

        let cancelStart = ProcessInfo.processInfo.systemUptime
        trackedTask.cancel()
        do {
            _ = try await trackedTask.value
            XCTFail("Expected cancellation")
        } catch let err as StudioCLIError {
            XCTAssertEqual(err, .cancelled)
        } catch is CancellationError {
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - cancelStart, 1.5)
        let grandchildDead = try await waitUntilProcessDead(gcPid)
        XCTAssertTrue(grandchildDead, "SIGTERM-ignoring pipe-holding grandchild \(gcPid) should be killed")
        XCTAssertTrue(sibling.isRunning, "Unrelated sibling process must remain alive after SIGKILL escalation")

        // 2. Timeout with pipe-holding descendant returns `.timedOut` promptly without harming sibling.
        let timeoutStart = ProcessInfo.processInfo.systemUptime
        await assertThrowsCLIError(.timedOut) {
            _ = try await StudioCLI.generate(.codex, path: leakyCodex.path, model: "qwen2.5:7b", prompt: "timeout_holder", schema: validSchema, config: makeConfig(generateTimeout: 0.3))
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - timeoutStart, 2.0)
        XCTAssertTrue(sibling.isRunning)

        // 3. Normal child exit leaving a stray pipe-holding descendant returns valid JSON promptly.
        let strayStart = ProcessInfo.processInfo.systemUptime
        let strayOut = try await StudioCLI.generate(.codex, path: leakyCodex.path, model: "qwen2.5:7b", prompt: "exit_with_stray_holder", schema: validSchema, config: makeConfig(generateTimeout: 5.0))
        XCTAssertEqual(String(data: strayOut, encoding: .utf8), #"{"ok":true}"#)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - strayStart, 2.0)
        XCTAssertTrue(sibling.isRunning)

        try assertNoWorkspaceLeak()
    }

    func test_cancellationAndTimeoutPropagateDuringPreflightProbes() async throws {
        let modelFile = try makeDummyModelFile()
        let schema = validSchema

        // 1. Hanging `codex exec --help`: timeout & cancellation must NOT be swallowed into `.launchFailed`.
        let hangingHelpCodex = try writeExecutable(at: testRoot.appendingPathComponent("hang-help-codex"), script: """
        #!/bin/sh
        /bin/sleep 30
        """)
        let helpTimeoutStart = ProcessInfo.processInfo.systemUptime
        await assertThrowsCLIError(.timedOut) {
            _ = try await StudioCLI.generate(
                .codex,
                path: hangingHelpCodex.path,
                model: "qwen2.5:7b",
                prompt: "hi",
                schema: validSchema,
                config: makeConfig(detectTimeout: 5.0, generateTimeout: 0.25)
            )
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - helpTimeoutStart, 2.0, "Overall generateTimeout must bound --help probe")

        let longCfg = makeConfig(detectTimeout: 10.0, generateTimeout: 10.0)
        try await assertTaskCancelled {
            _ = try await StudioCLI.generate(.codex, path: hangingHelpCodex.path, model: "qwen2.5:7b", prompt: "hi", schema: schema, config: longCfg)
        }

        // 2. Hanging `ollama show`: timeout & cancellation must NOT be swallowed into `.missingLocalModel`.
        let normalCodex = try writeMockCodex(named: "normal-codex", includeOutputLastMessage: false, execBody: "printf '{\"ok\":true}'")
        try installMockOllama("#!/bin/sh\n/bin/sleep 30\n")

        let ollamaTimeoutStart = ProcessInfo.processInfo.systemUptime
        await assertThrowsCLIError(.timedOut) {
            _ = try await StudioCLI.generate(
                .codex,
                path: normalCodex.path,
                model: "qwen2.5:7b",
                prompt: "hi",
                schema: validSchema,
                config: makeConfig(detectTimeout: 5.0, generateTimeout: 0.35)
            )
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - ollamaTimeoutStart, 2.0, "Overall generateTimeout must bound ollama show")

        try await assertTaskCancelled {
            _ = try await StudioCLI.generate(.codex, path: normalCodex.path, model: "qwen2.5:7b", prompt: "hi", schema: schema, config: longCfg)
        }

        // 3. Hanging `sd-cli --help`: timeout & cancellation must NOT be swallowed into `.unsupportedCLIVersion`.
        let hangingSD = try writeExecutable(at: testRoot.appendingPathComponent("hang-help-sd"), script: "#!/bin/sh\n/bin/sleep 30\n")
        let sdTimeoutStart = ProcessInfo.processInfo.systemUptime
        await assertThrowsCLIError(.timedOut) {
            _ = try await StudioCLI.renderImage(
                path: hangingSD.path,
                modelFile: modelFile,
                prompt: "icon",
                config: makeConfig(detectTimeout: 5.0, imageTimeout: 0.25)
            )
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - sdTimeoutStart, 2.0, "Overall imageTimeout must bound sd-cli --help")

        let longImgCfg = makeConfig(detectTimeout: 10.0, imageTimeout: 10.0)
        try await assertTaskCancelled {
            _ = try await StudioCLI.renderImage(path: hangingSD.path, modelFile: modelFile, prompt: "icon", config: longImgCfg)
        }

        try assertNoWorkspaceLeak()
    }

    func test_rapidShortLivedExecutionsNeverDropExitCodeOrLeakWorkspaces() async throws {
        // Pure-builtin `/bin/sh` stub (zero external forks) exits in milliseconds,
        // stressing XNU's kqueue NOTE_EXIT vs. waitpid SZOMB transition window.
        let fastCodex = try writeExecutable(at: testRoot.appendingPathComponent("fast-codex"), script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then
          printf 'codex-cli 0.99.0\\n'
          exit 0
        fi
        if [ "$1" = "exec" ] && [ "$2" = "--help" ]; then
          printf 'Usage: codex exec --oss --local-provider <p> --output-schema <f> --ephemeral --sandbox <s> --web-search <w>\\n'
          exit 0
        fi
        IFS= read -r PROMPT || true
        case "$PROMPT" in
          ok)   printf '{"ok":true}'; exit 0 ;;
          bad)  printf 'not json'; exit 0 ;;
          fail) exit 7 ;;
          *)    printf '{"ok":false}'; exit 0 ;;
        esac
        """)

        let cfg = makeConfig()
        for iteration in 0..<25 {
            let info = await StudioCLI.detect(.codex, path: fastCodex.path, config: cfg)
            XCTAssertTrue(info.canGenerate, "Iteration \(iteration): detect lost readiness (\(info.detail))")
            XCTAssertEqual(info.detail, StudioCLI.DetailKey.codexLocalReady, "Iteration \(iteration)")
            XCTAssertEqual(info.version, "codex-cli 0.99.0", "Iteration \(iteration)")

            switch iteration % 3 {
            case 0:
                let data = try await StudioCLI.generate(
                    .codex,
                    path: fastCodex.path,
                    model: "qwen2.5:7b",
                    prompt: "ok",
                    schema: validSchema,
                    config: cfg
                )
                XCTAssertEqual(String(data: data, encoding: .utf8), #"{"ok":true}"#, "Iteration \(iteration)")
            case 1:
                await assertThrowsCLIError(.invalidJSONOutput) {
                    _ = try await StudioCLI.generate(
                        .codex,
                        path: fastCodex.path,
                        model: "qwen2.5:7b",
                        prompt: "bad",
                        schema: validSchema,
                        config: cfg
                    )
                }
            default:
                await assertThrowsCLIError(.processFailed) {
                    _ = try await StudioCLI.generate(
                        .codex,
                        path: fastCodex.path,
                        model: "qwen2.5:7b",
                        prompt: "fail",
                        schema: validSchema,
                        config: cfg
                    )
                }
            }
        }

        try assertNoWorkspaceLeak()
    }

    // MARK: - 6. Optional Local Image Generation (`sd-cli`)

    func test_renderImage_sdCLISandboxPromptModesPNGValidationTimeoutAndCancellation() async throws {
        let listener = try LoopbackListener()
        let modelFile = try makeDummyModelFile(name: "sd-v1-5.safetensors")
        let outsideFile = testRoot.appendingPathComponent("sd-outside.txt")
        let pngBase64 = Self.minimalPNG.base64EncodedString()

        // 1. Standard `sd-cli` (uses `-p` directly in argv, NO shell expansion, total network denial).
        let sdArgv = try writeExecutable(at: testRoot.appendingPathComponent("sd-cli-argv"), script: """
        #!/usr/bin/env python3
        import base64, os, socket, sys

        if "--help" in sys.argv:
            print("Usage: sd-cli -m <model> -p <prompt> -o <output.png>")
            sys.exit(0)

        try:
            s = socket.create_connection(("127.0.0.1", \(listener.port)), timeout=0.5)
            s.close()
            sys.exit(90)
        except OSError:
            pass
        try:
            with open("\(outsideFile.path)", "w") as f: f.write("x")
            sys.exit(91)
        except OSError:
            pass

        model_path = sys.argv[sys.argv.index("-m") + 1]
        out_path = sys.argv[sys.argv.index("-o") + 1]
        prompt_text = sys.argv[sys.argv.index("-p") + 1]
        assert os.path.isfile(model_path)
        assert prompt_text == "$(echo SHELL_MUST_NOT_RUN) glass icon"

        with open(out_path, "wb") as f:
            f.write(base64.b64decode("\(pngBase64)"))
        """)

        let pngData = try await StudioCLI.renderImage(
            path: sdArgv.path,
            modelFile: modelFile,
            prompt: "$(echo SHELL_MUST_NOT_RUN) glass icon",
            config: makeConfig()
        )
        XCTAssertEqual(pngData, Self.minimalPNG)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outsideFile.path))

        // 2. `--prompt-file` capable `sd-cli` prefers private temp prompt file over argv (including /var symlink TMPDIR).
        let sdPromptFile = try writeExecutable(at: testRoot.appendingPathComponent("sd-cli-prompt-file"), script: """
        #!/usr/bin/env python3
        import base64, sys
        if "--help" in sys.argv:
            print("Usage: sd-cli --model <file> --output <file> --prompt-file <file> --prompt <text>")
            sys.exit(0)
        assert "--prompt-file" in sys.argv
        assert "--prompt" not in sys.argv
        pfile = sys.argv[sys.argv.index("--prompt-file") + 1]
        assert open(pfile, "r").read() == "PRIVATE_IMAGE_PROMPT"
        out_path = sys.argv[sys.argv.index("--output") + 1]
        with open(out_path, "wb") as f:
            f.write(base64.b64decode("\(pngBase64)"))
        """)
        var systemTemporary = makeConfig()
        systemTemporary.temporaryBaseDirectory = FileManager.default.temporaryDirectory
        let pngFromFilePrompt = try await StudioCLI.renderImage(
            path: sdPromptFile.path,
            modelFile: modelFile,
            prompt: "PRIVATE_IMAGE_PROMPT",
            config: systemTemporary
        )
        XCTAssertEqual(pngFromFilePrompt, Self.minimalPNG)

        // 3. Rejects unsupported CLI, bad model file, invalid PNG output, timeout & cancel.
        let unsupportedSD = try writeExecutable(at: testRoot.appendingPathComponent("sd-old"), script: "#!/bin/sh\necho 'Usage: unknown tool'\nexit 0\n")
        await assertThrowsCLIError(.unsupportedCLIVersion) {
            _ = try await StudioCLI.renderImage(path: unsupportedSD.path, modelFile: modelFile, prompt: "icon", config: makeConfig())
        }
        await assertThrowsCLIError(.invalidModelFile) {
            _ = try await StudioCLI.renderImage(path: sdArgv.path, modelFile: URL(string: "https://example.com/model.gguf")!, prompt: "icon", config: makeConfig())
        }
        await assertThrowsCLIError(.invalidModelFile) {
            _ = try await StudioCLI.renderImage(path: sdArgv.path, modelFile: fakeHome, prompt: "icon", config: makeConfig())
        }

        let badPNGSD = try writeExecutable(at: testRoot.appendingPathComponent("sd-bad-png"), script: """
        #!/bin/sh
        if [ "$1" = "--help" ]; then echo "Usage: sd-cli -m <f> -o <f> -p <t>"; exit 0; fi
        OUT=""; PREV=""
        for a in "$@"; do
          if [ "$PREV" = "-o" ]; then OUT="$a"; fi
          PREV="$a"
        done
        printf 'NOT_A_PNG_FILE' > "$OUT"
        """)
        await assertThrowsCLIError(.invalidImageOutput) {
            _ = try await StudioCLI.renderImage(path: badPNGSD.path, modelFile: modelFile, prompt: "icon", config: makeConfig())
        }

        let slowSD = try writeExecutable(at: testRoot.appendingPathComponent("sd-slow"), script: """
        #!/bin/sh
        if [ "$1" = "--help" ]; then echo "Usage: sd-cli -m <f> -o <f> -p <t>"; exit 0; fi
        exec /bin/sleep 10
        """)
        await assertThrowsCLIError(.timedOut) {
            _ = try await StudioCLI.renderImage(path: slowSD.path, modelFile: modelFile, prompt: "icon", config: makeConfig(imageTimeout: 0.25))
        }

        let cancelCfg = makeConfig(imageTimeout: 10.0)
        try await assertTaskCancelled {
            _ = try await StudioCLI.renderImage(path: slowSD.path, modelFile: modelFile, prompt: "icon", config: cancelCfg)
        }

        try assertNoWorkspaceLeak()
    }

    func test_extractValidatedPNGData_validatesIHDRLengthDimensionsAndPixelBombGuard() throws {
        func makePNGHeader(ihdrLength: UInt32 = 13, width: UInt32, height: UInt32, totalLength: Int = 33) -> Data {
            var bytes: [UInt8] = [
                0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
                UInt8((ihdrLength >> 24) & 0xFF),
                UInt8((ihdrLength >> 16) & 0xFF),
                UInt8((ihdrLength >> 8) & 0xFF),
                UInt8(ihdrLength & 0xFF),
                0x49, 0x48, 0x44, 0x52, // "IHDR"
                UInt8((width >> 24) & 0xFF),
                UInt8((width >> 16) & 0xFF),
                UInt8((width >> 8) & 0xFF),
                UInt8(width & 0xFF),
                UInt8((height >> 24) & 0xFF),
                UInt8((height >> 16) & 0xFF),
                UInt8((height >> 8) & 0xFF),
                UInt8(height & 0xFF),
                0x08, 0x02, 0x00, 0x00, 0x00, // bit depth, color type, compression, filter, interlace
                0x00, 0x00, 0x00, 0x00,       // IHDR CRC placeholder
            ]
            if totalLength < bytes.count {
                bytes = Array(bytes.prefix(totalLength))
            } else if totalLength > bytes.count {
                bytes.append(contentsOf: repeatElement(0, count: totalLength - bytes.count))
            }
            return Data(bytes)
        }

        // Valid minimal 33-byte PNG header, full minimalPNG, exact 64M pixel ceiling, and non-zero slice.
        let minimal33 = makePNGHeader(width: 1, height: 1, totalLength: 33)
        XCTAssertEqual(try StudioCLI.extractValidatedPNGData(from: minimal33, maxBytes: 1024), minimal33)
        XCTAssertEqual(try StudioCLI.extractValidatedPNGData(from: Self.minimalPNG, maxBytes: 1024), Self.minimalPNG)
        let exactCeiling = makePNGHeader(width: 8_000, height: 8_000)
        XCTAssertEqual(try StudioCLI.extractValidatedPNGData(from: exactCeiling, maxBytes: 1024), exactCeiling)
        let prefixed = Data([0x00, 0x01, 0x02, 0x03]) + minimal33
        let slice = prefixed[4...]
        XCTAssertEqual(try StudioCLI.extractValidatedPNGData(from: slice, maxBytes: 1024), slice)

        // Rejects truncated PNG (< 33 bytes), wrong IHDR chunk length, zero dimensions, and pixel bombs (> 64M).
        let invalidCases: [(label: String, data: Data)] = [
            ("truncated-24", makePNGHeader(width: 16, height: 16, totalLength: 24)),
            ("truncated-32", makePNGHeader(width: 16, height: 16, totalLength: 32)),
            ("ihdr-length-12", makePNGHeader(ihdrLength: 12, width: 16, height: 16)),
            ("ihdr-length-14", makePNGHeader(ihdrLength: 14, width: 16, height: 16)),
            ("zero-width", makePNGHeader(width: 0, height: 10)),
            ("zero-height", makePNGHeader(width: 10, height: 0)),
            ("over-64m-by-1-row", makePNGHeader(width: 8_000, height: 8_001)),
            ("pixel-bomb-100m", makePNGHeader(width: 10_000, height: 10_000)),
            ("pixel-bomb-uint32-max", makePNGHeader(width: UInt32.max, height: UInt32.max)),
        ]
        for item in invalidCases {
            XCTAssertThrowsError(
                try StudioCLI.extractValidatedPNGData(from: item.data, maxBytes: 1024),
                "Expected invalidImageOutput for \(item.label)"
            ) { error in
                XCTAssertEqual(error as? StudioCLIError, .invalidImageOutput, "Unexpected error for \(item.label)")
            }
        }
    }

    // MARK: - 7. Flag Boundary Matching, Leading-Dash Prompt Neutralization & Private Atomic Writes

    func test_containsFlag_enforcesTokenBoundariesAndRejectsPrefixCollisions() async throws {
        // Strict token boundary rejection of prefix/substring collisions.
        XCTAssertFalse(StudioCLI.containsFlag("  --prompt-file <PATH>", "--prompt"))
        XCTAssertFalse(StudioCLI.containsFlag("  --model-dir <DIR>", "--model"))
        XCTAssertFalse(StudioCLI.containsFlag("  --output-format <FMT>", "--output"))
        XCTAssertFalse(StudioCLI.containsFlag("  --output-schema <FILE>", "--output"))
        XCTAssertFalse(StudioCLI.containsFlag("  --sandbox-mode <MODE>", "--sandbox"))
        XCTAssertFalse(StudioCLI.containsFlag("  -prompt <TEXT>", "-p"))
        XCTAssertFalse(StudioCLI.containsFlag("  foo--sandbox bar", "--sandbox"))

        // Valid flag delimiters: whitespace, commas, `=`, brackets, parens, start/end of string.
        XCTAssertTrue(StudioCLI.containsFlag("--prompt", "--prompt"))
        XCTAssertTrue(StudioCLI.containsFlag("  --prompt <TEXT>", "--prompt"))
        XCTAssertTrue(StudioCLI.containsFlag("  --model=VALUE", "--model"))
        XCTAssertTrue(StudioCLI.containsFlag("  -p, --prompt <TEXT>", "--prompt"))
        XCTAssertTrue(StudioCLI.containsFlag("  -p, --prompt <TEXT>", "-p"))
        XCTAssertTrue(StudioCLI.containsFlag("Usage: tool [--sandbox] (-p)", "--sandbox"))
        XCTAssertTrue(StudioCLI.containsFlag("Usage: tool [--sandbox] (-p)", "-p"))
        XCTAssertTrue(StudioCLI.containsFlag("  -o, --output-last-message <FILE>", "--output-last-message"))
        XCTAssertTrue(StudioCLI.containsFlag("Usage: sd-cli -p|--prompt <text>", "-p"))
        XCTAssertTrue(StudioCLI.containsFlag("Usage: sd-cli -p|--prompt <text>", "--prompt"))
        XCTAssertTrue(StudioCLI.containsFlag("  --color[=WHEN]  colorize output", "--color"))
        XCTAssertTrue(StudioCLI.containsFlag("  --output<FILE>  write output PNG", "--output"))

        // End-to-end: codex `--help` listing `--sandbox-mode` instead of `--sandbox` must NOT falsely match.
        let fakeSandboxCodex = try writeExecutable(at: testRoot.appendingPathComponent("codex-sandbox-mode"), script: """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "codex-cli 0.180.0"; exit 0; fi
        if [ "$1" = "exec" ] && [ "$2" = "--help" ]; then
          printf 'Usage: codex exec --oss --local-provider <p> --output-schema <f> --ephemeral --sandbox-mode <s> --web-search <w>\\n'
          exit 0
        fi
        exit 2
        """)
        let codexInfo = await StudioCLI.detect(.codex, path: fakeSandboxCodex.path, config: makeConfig())
        XCTAssertFalse(codexInfo.canGenerate)
        XCTAssertEqual(codexInfo.detail, StudioCLI.DetailKey.codexUpgradeRequired)

        // End-to-end: sd-cli `--help` listing only `--model-dir` / `--output-format` must NOT falsely match.
        let modelFile = try makeDummyModelFile(name: "boundary-model.gguf")
        let fakeFlagsSD = try writeExecutable(at: testRoot.appendingPathComponent("sd-prefix-only"), script: """
        #!/bin/sh
        if [ "$1" = "--help" ]; then
          printf 'Usage: sd-cli --model-dir <dir> --output-format <fmt> --prompt-file <file>\\n'
          exit 0
        fi
        exit 2
        """)
        await assertThrowsCLIError(.unsupportedCLIVersion) {
            _ = try await StudioCLI.renderImage(
                path: fakeFlagsSD.path,
                modelFile: modelFile,
                prompt: "twilight pond",
                config: makeConfig()
            )
        }
        try assertNoWorkspaceLeak()
    }

    func test_sanitizedPromptArgument_neutralizesLeadingDashAndPreservesPromptFile() async throws {
        XCTAssertEqual(StudioCLI.sanitizedPromptArgument("- twilight"), " - twilight")
        XCTAssertEqual(StudioCLI.sanitizedPromptArgument("  --output /tmp/out.png \n"), " --output /tmp/out.png")
        XCTAssertEqual(StudioCLI.sanitizedPromptArgument("---style raw"), " ---style raw")
        XCTAssertEqual(StudioCLI.sanitizedPromptArgument("  twilight pond  "), "twilight pond")
        XCTAssertEqual(StudioCLI.sanitizedPromptArgument("twilight - pond"), "twilight - pond")

        let modelFile = try makeDummyModelFile(name: "dash-model.gguf")
        let pngBase64 = Self.minimalPNG.base64EncodedString()

        // 1. CLI without `--prompt-file` receives neutralized leading-dash prompt via `-p`.
        let sdArgv = try writeExecutable(at: testRoot.appendingPathComponent("sd-dash-argv"), script: """
        #!/usr/bin/env python3
        import base64, sys
        if "--help" in sys.argv:
            print("Usage: sd-cli -m <model> -o <output.png> -p <prompt>")
            sys.exit(0)
        prompt = sys.argv[sys.argv.index("-p") + 1]
        assert prompt == " --output /tmp/evil.png", f"Unexpected prompt: {prompt!r}"
        out_path = sys.argv[sys.argv.index("-o") + 1]
        with open(out_path, "wb") as f:
            f.write(base64.b64decode("\(pngBase64)"))
        """)
        let argvPNG = try await StudioCLI.renderImage(
            path: sdArgv.path,
            modelFile: modelFile,
            prompt: "  --output /tmp/evil.png  ",
            config: makeConfig()
        )
        XCTAssertEqual(argvPNG, Self.minimalPNG)

        // 2. CLI with `--prompt-file` receives raw file content untouched and `0600` permissions.
        let sdPromptFile = try writeExecutable(at: testRoot.appendingPathComponent("sd-dash-file"), script: """
        #!/usr/bin/env python3
        import base64, os, stat, sys
        if "--help" in sys.argv:
            print("Usage: sd-cli --model <file> --output <file> --prompt-file <file>")
            sys.exit(0)
        pfile = sys.argv[sys.argv.index("--prompt-file") + 1]
        mode = stat.S_IMODE(os.lstat(pfile).st_mode)
        assert mode == 0o600, f"Expected 0600, got {oct(mode)}"
        assert open(pfile, "r").read() == "--output /tmp/evil.png"
        out_path = sys.argv[sys.argv.index("--output") + 1]
        with open(out_path, "wb") as f:
            f.write(base64.b64decode("\(pngBase64)"))
        """)
        let filePNG = try await StudioCLI.renderImage(
            path: sdPromptFile.path,
            modelFile: modelFile,
            prompt: "--output /tmp/evil.png",
            config: makeConfig()
        )
        XCTAssertEqual(filePNG, Self.minimalPNG)
        try assertNoWorkspaceLeak()
    }

    func test_writePrivateFile_createsAtomic0600FileAndRejectsSymlinks() throws {
        let privateDir = testRoot.appendingPathComponent("private-files", isDirectory: true)
        let target = privateDir.appendingPathComponent("prompt.txt")
        let payload = Data("secret prompt".utf8)

        try StudioCLI.writePrivateFile(payload, to: target)
        XCTAssertEqual(try Data(contentsOf: target), payload)

        var st = stat()
        XCTAssertEqual(Darwin.lstat(target.path, &st), 0)
        XCTAssertEqual(st.st_mode & 0o777, mode_t(0o600))

        // Overwrite atomically and keep 0600 permissions.
        let updated = Data("updated prompt".utf8)
        try StudioCLI.writePrivateFile(updated, to: target)
        XCTAssertEqual(try Data(contentsOf: target), updated)
        XCTAssertEqual(Darwin.lstat(target.path, &st), 0)
        XCTAssertEqual(st.st_mode & 0o777, mode_t(0o600))

        // Symlink destination must be rejected as `.launchFailed`.
        let outside = testRoot.appendingPathComponent("outside-target.txt")
        try Data("orig".utf8).write(to: outside)
        let symlinkDest = privateDir.appendingPathComponent("symlink.txt")
        try FileManager.default.createSymbolicLink(at: symlinkDest, withDestinationURL: outside)
        XCTAssertThrowsError(try StudioCLI.writePrivateFile(payload, to: symlinkDest)) { error in
            XCTAssertEqual(error as? StudioCLIError, .launchFailed)
        }
        XCTAssertEqual(try Data(contentsOf: outside), Data("orig".utf8))
    }

    // MARK: - 8. Localization Keys & Live Read-Only Host Sanity

    func test_allDetailAndErrorKeysAreFixedShortEnglishKeys() {
        let detailKeys = [
            StudioCLI.DetailKey.notFound,
            StudioCLI.DetailKey.invalidPath,
            StudioCLI.DetailKey.isolationUnavailable,
            StudioCLI.DetailKey.probeFailed,
            StudioCLI.DetailKey.codexLocalReady,
            StudioCLI.DetailKey.codexUpgradeRequired,
            StudioCLI.DetailKey.claudeOfflineUnverified,
            StudioCLI.DetailKey.agyOfflineUnverified,
        ]
        XCTAssertEqual(Set(detailKeys).count, detailKeys.count)
        for key in detailKeys {
            XCTAssertTrue(key.hasPrefix("studio.cli.detail."), key)
            XCTAssertFalse(key.contains(" "), key)
        }

        let allErrors: [StudioCLIError] = [
            .notFound, .invalidExecutablePath, .isolationUnavailable, .providerUnsupportedOffline,
            .invalidModel, .missingLocalModel, .cloudModelRejected, .invalidModelFile,
            .invalidPrompt, .invalidSchema, .nonLoopbackHost, .unsupportedCLIVersion,
            .timedOut, .cancelled, .outputLimitExceeded, .emptyOutput,
            .invalidJSONOutput, .invalidImageOutput, .processFailed, .launchFailed,
        ]
        let errorKeys = allErrors.map(\.localizationKey)
        XCTAssertEqual(Set(errorKeys).count, errorKeys.count)
        for err in allErrors {
            XCTAssertTrue(err.localizationKey.hasPrefix("studio.cli.error."), err.localizationKey)
            XCTAssertEqual(err.errorDescription, err.localizationKey)
            XCTAssertFalse(err.localizationKey.contains(" "), err.localizationKey)
        }
    }

    func test_liveHostReadOnlyDetectUnderMinimalPathAndSeatbeltIfPresent() async {
        let minimalHost = makeConfig(environment: ["PATH": "/usr/bin:/bin"], homeDirectory: NSHomeDirectory())
        let fm = FileManager.default
        let localBin = "\(NSHomeDirectory())/.local/bin"

        if fm.isExecutableFile(atPath: "\(localBin)/codex") {
            let info = await StudioCLI.detect(.codex, path: nil, config: minimalHost)
            XCTAssertNotNil(info.path)
            XCTAssertNotNil(info.version)
            XCTAssertTrue(
                info.detail == StudioCLI.DetailKey.codexLocalReady
                    || info.detail == StudioCLI.DetailKey.codexUpgradeRequired
            )
        }
        if fm.isExecutableFile(atPath: "\(localBin)/claude") {
            let info = await StudioCLI.detect(.claude, path: nil, config: minimalHost)
            XCTAssertFalse(info.canGenerate)
            XCTAssertEqual(info.detail, StudioCLI.DetailKey.claudeOfflineUnverified)
        }
        if fm.isExecutableFile(atPath: "\(localBin)/agy") {
            let info = await StudioCLI.detect(.agy, path: nil, config: minimalHost)
            XCTAssertFalse(info.canGenerate)
            XCTAssertEqual(info.detail, StudioCLI.DetailKey.agyOfflineUnverified)
        }
    }

    // MARK: - 9. Local Tool Configuration Trimming Helpers

    func test_trimmedNonEmpty_andHasUsableImageTool_handleWhitespaceAndNormalValues() {
        XCTAssertNil(StudioCLI.trimmedNonEmpty(""))
        XCTAssertNil(StudioCLI.trimmedNonEmpty("   "))
        XCTAssertNil(StudioCLI.trimmedNonEmpty("\t\n \r\n"))
        XCTAssertEqual(StudioCLI.trimmedNonEmpty("llama3.2"), "llama3.2")
        XCTAssertEqual(StudioCLI.trimmedNonEmpty("  llama3.2:latest \n"), "llama3.2:latest")
        XCTAssertEqual(StudioCLI.trimmedNonEmpty("\t/opt/homebrew/bin/sd-cli  "), "/opt/homebrew/bin/sd-cli")

        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "", modelFile: ""))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "   \n", modelFile: "\t  "))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd-cli", modelFile: ""))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd-cli", modelFile: "   \t "))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: " \n ", modelFile: "/models/sd.gguf"))
        XCTAssertTrue(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd-cli", modelFile: "/models/sd.gguf"))
        XCTAssertTrue(StudioCLI.hasUsableImageTool(imageTool: "  /usr/local/bin/sd-cli\n", modelFile: "\t/models/sd.gguf  "))
        XCTAssertTrue(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd-cli", modelFile: "~/Models/flux.gguf"))
        XCTAssertTrue(StudioCLI.hasUsableImageTool(imageTool: "~/bin/sd-cli", modelFile: "  ~/Models/flux.gguf \n"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd-cli", modelFile: "models/flux.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd-cli", modelFile: "./flux.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd-cli", modelFile: "../flux.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd-cli", modelFile: "~otheruser/flux.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd-cli", modelFile: "~"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd-cli", modelFile: "~/"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd-cli", modelFile: "/models/sd\0.gguf"))

        // Invalid `imageTool` paths are rejected even when `modelFile` is valid.
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "sd-cli", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "./sd-cli", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "../sd-cli", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "bin/sd-cli", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "~other/sd-cli", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "~", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "~/", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/.", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/..", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "/usr/local/bin/sd\0-cli", modelFile: "/models/sd.gguf"))
        XCTAssertFalse(StudioCLI.hasUsableImageTool(imageTool: "~/bin/sd\0-cli", modelFile: "/models/sd.gguf"))

        // Custom `homeDirectory` support for `~/`-rooted executable and model paths.
        XCTAssertTrue(
            StudioCLI.hasUsableImageTool(
                imageTool: "~/bin/sd-cli",
                modelFile: "~/Models/flux.gguf",
                homeDirectory: "/Users/alice"
            )
        )
        XCTAssertFalse(
            StudioCLI.hasUsableImageTool(
                imageTool: "~/bin/sd-cli",
                modelFile: "/models/sd.gguf",
                homeDirectory: "relative/home"
            )
        )
        XCTAssertFalse(
            StudioCLI.hasUsableImageTool(
                imageTool: "~/bin/sd-cli",
                modelFile: "/models/sd.gguf",
                homeDirectory: "/Users/al\0ice"
            )
        )
    }

    func test_resolvedLocalExecutableURL_expandsTildeAndRejectsRelativeOrInvalidPaths() {
        // Valid absolute paths + whitespace trimming + lexical standardization.
        XCTAssertEqual(
            StudioCLI.resolvedLocalExecutableURL("/opt/homebrew/bin/sd-cli", homeDirectory: "/Users/alice"),
            URL(fileURLWithPath: "/opt/homebrew/bin/sd-cli")
        )
        XCTAssertEqual(
            StudioCLI.resolvedLocalExecutableURL("  \t/usr/local/bin/sd-cli\n ", homeDirectory: "/Users/alice"),
            URL(fileURLWithPath: "/usr/local/bin/sd-cli")
        )
        XCTAssertEqual(
            StudioCLI.resolvedLocalExecutableURL("/usr/local/bin/../bin/sd-cli", homeDirectory: "/Users/alice"),
            URL(fileURLWithPath: "/usr/local/bin/sd-cli")
        )

        // Valid `~/...` paths with custom homeDirectory (trailing slashes & root home).
        XCTAssertEqual(
            StudioCLI.resolvedLocalExecutableURL("~/bin/sd-cli", homeDirectory: "/Users/alice"),
            URL(fileURLWithPath: "/Users/alice/bin/sd-cli")
        )
        XCTAssertEqual(
            StudioCLI.resolvedLocalExecutableURL("  ~/bin/sd-cli \n", homeDirectory: "/Users/alice/"),
            URL(fileURLWithPath: "/Users/alice/bin/sd-cli")
        )
        XCTAssertEqual(
            StudioCLI.resolvedLocalExecutableURL("~/bin/sd-cli", homeDirectory: "/Users/alice///"),
            URL(fileURLWithPath: "/Users/alice/bin/sd-cli")
        )
        XCTAssertEqual(
            StudioCLI.resolvedLocalExecutableURL("~/bin/sd-cli", homeDirectory: "/"),
            URL(fileURLWithPath: "/bin/sd-cli")
        )

        // Relative paths are rejected.
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("sd-cli", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("./sd-cli", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("../sd-cli", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("bin/sd-cli", homeDirectory: "/Users/alice"))

        // Other-user tilde prefixes are rejected.
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("~other/sd-cli", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("~root/bin/sd-cli", homeDirectory: "/Users/alice"))

        // Bare "~", "~/", root "/", and directory suffixes "/", "/.", "/.." are rejected.
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("~", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("  ~  ", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("~/", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("/", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("/usr/local/bin/", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("/usr/local/bin/.", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("/usr/local/bin/..", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("~/bin/", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("~/bin/.", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("~/bin/..", homeDirectory: "/Users/alice"))

        // Empty, whitespace-only, and NUL-byte paths are rejected.
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("   \t\n ", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("/usr/local/bin/sd\0-cli", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("~/bin/sd\0-cli", homeDirectory: "/Users/alice"))

        // Invalid homeDirectory rejects `~/` paths without affecting absolute paths.
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("~/bin/sd-cli", homeDirectory: "relative/home"))
        XCTAssertNil(StudioCLI.resolvedLocalExecutableURL("~/bin/sd-cli", homeDirectory: "/Users/al\0ice"))
        XCTAssertEqual(
            StudioCLI.resolvedLocalExecutableURL("/opt/homebrew/bin/sd-cli", homeDirectory: "relative/home"),
            URL(fileURLWithPath: "/opt/homebrew/bin/sd-cli")
        )
    }

    func test_resolvedLocalModelFileURL_expandsTildeAndRejectsRelativeOrInvalidPaths() {
        // Absolute path + surrounding whitespace + standardization.
        XCTAssertEqual(
            StudioCLI.resolvedLocalModelFileURL("/tmp/models/flux.gguf", homeDirectory: "/Users/alice"),
            URL(fileURLWithPath: "/tmp/models/flux.gguf")
        )
        XCTAssertEqual(
            StudioCLI.resolvedLocalModelFileURL("  \t/tmp/models/flux.gguf\n ", homeDirectory: "/Users/alice"),
            URL(fileURLWithPath: "/tmp/models/flux.gguf")
        )
        XCTAssertEqual(
            StudioCLI.resolvedLocalModelFileURL("/tmp/models/../flux.gguf", homeDirectory: "/Users/alice"),
            URL(fileURLWithPath: "/tmp/flux.gguf")
        )

        // Tilde path with custom homeDirectory (with & without trailing slash, and root home).
        XCTAssertEqual(
            StudioCLI.resolvedLocalModelFileURL("~/Models/flux.gguf", homeDirectory: "/Users/alice"),
            URL(fileURLWithPath: "/Users/alice/Models/flux.gguf")
        )
        XCTAssertEqual(
            StudioCLI.resolvedLocalModelFileURL("  ~/Models/flux.gguf \n", homeDirectory: "/Users/alice/"),
            URL(fileURLWithPath: "/Users/alice/Models/flux.gguf")
        )
        XCTAssertEqual(
            StudioCLI.resolvedLocalModelFileURL("~/Models/flux.gguf", homeDirectory: "/Users/alice///"),
            URL(fileURLWithPath: "/Users/alice/Models/flux.gguf")
        )
        XCTAssertEqual(
            StudioCLI.resolvedLocalModelFileURL("~/Models/flux.gguf", homeDirectory: "/"),
            URL(fileURLWithPath: "/Models/flux.gguf")
        )

        // Bare "~", "~/", trailing-slash directory paths, and root "/" are rejected.
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("~", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("  ~  ", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("~/", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("/", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("/tmp/models/", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("/tmp/models/.", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("/tmp/..", homeDirectory: "/Users/alice"))

        // Other-user tilde prefixes are rejected.
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("~otheruser/flux.gguf", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("~root/Models/flux.gguf", homeDirectory: "/Users/alice"))

        // Relative paths are rejected.
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("models/flux.gguf", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("./flux.gguf", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("../flux.gguf", homeDirectory: "/Users/alice"))

        // Empty, whitespace-only, and NUL-byte strings are rejected.
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("   \t\n ", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("/tmp/flux\0.gguf", homeDirectory: "/Users/alice"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("~/Models/flux\0.gguf", homeDirectory: "/Users/alice"))

        // Non-absolute or NUL-containing homeDirectory rejects "~/" paths without breaking absolute paths.
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("~/Models/flux.gguf", homeDirectory: "relative/home"))
        XCTAssertNil(StudioCLI.resolvedLocalModelFileURL("~/Models/flux.gguf", homeDirectory: "/Users/al\0ice"))
        XCTAssertEqual(
            StudioCLI.resolvedLocalModelFileURL("/tmp/models/flux.gguf", homeDirectory: "relative/home"),
            URL(fileURLWithPath: "/tmp/models/flux.gguf")
        )
    }

    func test_validateExecutablePathForExecution_rejectsOtherUserTildesAndDirectorySuffixes() async throws {
        let customTool = try writeExecutable(
            at: fakeHome.appendingPathComponent("custom/tool"),
            script: "#!/bin/sh\nexit 0\n"
        )
        let symlinkTool = fakeHome.appendingPathComponent("custom/tool-link")
        try FileManager.default.createSymbolicLink(at: symlinkTool, withDestinationURL: customTool)
        let plainFile = fakeHome.appendingPathComponent("custom/plain")
        try Data("not executable".utf8).write(to: plainFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: plainFile.path)

        // Valid `~/` paths inside configured homeDirectory (with & without trailing slashes / whitespace) and symlinks.
        XCTAssertEqual(
            canonicalPath(try StudioCLI.validateExecutablePathForExecution("~/custom/tool", homeDirectory: fakeHome.path)),
            canonicalPath(customTool.path)
        )
        XCTAssertEqual(
            canonicalPath(try StudioCLI.validateExecutablePathForExecution("  ~/custom/tool \n", homeDirectory: fakeHome.path + "///")),
            canonicalPath(customTool.path)
        )
        // Symlink path must remain lexical (not resolving target) while matching canonical directory prefix.
        XCTAssertEqual(
            try StudioCLI.validateExecutablePathForExecution("~/custom/tool-link", homeDirectory: fakeHome.path),
            symlinkTool.standardizedFileURL.path
        )
        XCTAssertEqual(
            canonicalPath(try StudioCLI.validateExecutablePathForExecution("~/custom/../custom/tool", homeDirectory: fakeHome.path)),
            canonicalPath(customTool.path)
        )
        XCTAssertEqual(
            StudioCLI.validateExecutablePath("~/custom/tool", homeDirectory: fakeHome.path).map(canonicalPath),
            canonicalPath(customTool.path)
        )
        XCTAssertEqual(
            try StudioCLI.validateExecutablePathForExecution("~/bin/sh", homeDirectory: "/"),
            "/bin/sh"
        )

        // Valid absolute executable paths succeed regardless of homeDirectory.
        XCTAssertEqual(
            canonicalPath(try StudioCLI.validateExecutablePathForExecution(customTool.path, homeDirectory: "relative/home")),
            canonicalPath(customTool.path)
        )
        XCTAssertEqual(
            try StudioCLI.validateExecutablePathForExecution("/bin/sh", homeDirectory: fakeHome.path),
            "/bin/sh"
        )

        // Syntactically valid missing paths throw `.notFound`.
        for missing in ["~/custom/missing-tool", testRoot.appendingPathComponent("missing-tool").path] {
            XCTAssertNil(StudioCLI.validateExecutablePath(missing, homeDirectory: fakeHome.path))
            XCTAssertThrowsError(
                try StudioCLI.validateExecutablePathForExecution(missing, homeDirectory: fakeHome.path)
            ) { error in
                XCTAssertEqual(error as? StudioCLIError, .notFound, "Expected .notFound for \(missing)")
            }
        }

        // Other-user tilde prefixes (including real macOS users that `NSString.standardizingPath`
        // previously resolved via `getpwnam`), bare/empty tildes, relative paths, NUL bytes,
        // directory suffixes, directories, and non-executables all fail with `.invalidExecutablePath`.
        let currentUser = NSUserName()
        let invalidPaths = [
            "~root/bin/sh",
            "~root/../../bin/sh",
            "~\(currentUser)/../../bin/sh",
            "~otheruser/bin/tool",
            "~root",
            "~",
            "  ~  ",
            "~/",
            "~//",
            "~///",
            "~/.",
            "~/..",
            "",
            "   \t\n ",
            "/bin/sh\0",
            "~/custom/tool\0",
            "bin/sh",
            "./tool",
            "../tool",
            "/",
            "/bin/sh/",
            "/bin/sh/.",
            "/bin/sh/..",
            "~/custom/tool/",
            "~/custom/tool/.",
            "~/custom/tool/..",
            fakeHome.path,
            plainFile.path,
        ]
        for bad in invalidPaths {
            XCTAssertNil(StudioCLI.validateExecutablePath(bad, homeDirectory: fakeHome.path), "Expected nil for \(bad)")
            XCTAssertThrowsError(
                try StudioCLI.validateExecutablePathForExecution(bad, homeDirectory: fakeHome.path),
                "Expected .invalidExecutablePath for \(bad)"
            ) { error in
                XCTAssertEqual(error as? StudioCLIError, .invalidExecutablePath, "Unexpected error for \(bad)")
            }
        }

        // Invalid or non-absolute homeDirectory rejects `~/...` paths.
        for badHome in ["", "   ", "relative/home", "/Users/al\0ice"] {
            XCTAssertNil(StudioCLI.validateExecutablePath("~/custom/tool", homeDirectory: badHome))
            XCTAssertThrowsError(
                try StudioCLI.validateExecutablePathForExecution("~/custom/tool", homeDirectory: badHome)
            ) { error in
                XCTAssertEqual(error as? StudioCLIError, .invalidExecutablePath, "Unexpected error for home \(badHome)")
            }
        }

        // End-to-end: `detect`, `generate`, and `renderImage` reject `~root/../../bin/sh` without resolving `~root`.
        let cfg = makeConfig()
        let modelFile = try makeDummyModelFile(name: "tilde-check.gguf")
        let detectInfo = await StudioCLI.detect(.codex, path: "~root/../../bin/sh", config: cfg)
        XCTAssertNil(detectInfo.path)
        XCTAssertEqual(detectInfo.detail, StudioCLI.DetailKey.invalidPath)

        await assertThrowsCLIError(.invalidExecutablePath) {
            _ = try await StudioCLI.generate(
                .codex,
                path: "~root/../../bin/sh",
                model: "qwen2.5:7b",
                prompt: "hi",
                schema: validSchema,
                config: cfg
            )
        }
        await assertThrowsCLIError(.invalidExecutablePath) {
            _ = try await StudioCLI.renderImage(
                path: "~otheruser/bin/tool",
                modelFile: modelFile,
                prompt: "hi",
                config: cfg
            )
        }
    }

    // MARK: - 10. Background Orphan Child Reaping (Zero Zombie Leaks)

    func test_reapOrphanChildInBackground_reapsRunningAndAlreadyExitedChildrenWithoutZombies() async throws {
        func spawnDirectChild(executable: String, arguments: [String]) throws -> pid_t {
            var ptrs: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) }
            defer { ptrs.forEach { if let p = $0 { free(p) } } }
            ptrs.append(nil)

            var pid: pid_t = 0
            let rc = executable.withCString { cExec in
                posix_spawn(&pid, cExec, nil, nil, ptrs, nil)
            }
            guard rc == 0, pid > 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: rc) ?? .EIO)
            }
            return pid
        }

        func waitUntilReaped(_ pid: pid_t, timeoutSeconds: TimeInterval = 1.5) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + timeoutSeconds
            // `kill(pid, 0)` returns 0 for both running processes and unreaped zombies
            // without reaping the child itself, so ESRCH proves the helper reaped it.
            while ProcessInfo.processInfo.systemUptime < deadline {
                if Darwin.kill(pid, 0) != 0 {
                    let killErr = errno
                    if killErr == ESRCH { break }
                }
                try await Task.sleep(nanoseconds: 15_000_000)
            }
            var status: Int32 = 0
            let waitRC = Darwin.waitpid(pid, &status, WNOHANG)
            let waitErr = waitRC < 0 ? errno : 0
            XCTAssertEqual(waitRC, -1, "Child \(pid) was not reaped by background reaper (waitpid returned \(waitRC))")
            XCTAssertEqual(waitErr, ECHILD, "Expected ECHILD after background reap, got errno=\(waitErr)")
        }

        // 1. Running child exits shortly after handoff -> reaped via DispatchSourceProcess `.exit`.
        let runningPid = try spawnDirectChild(executable: "/bin/sleep", arguments: ["0.15"])
        defer {
            if runningPid > 0 {
                var status: Int32 = 0
                if Darwin.waitpid(runningPid, &status, WNOHANG) == 0 {
                    _ = Darwin.kill(runningPid, SIGKILL)
                    _ = Darwin.waitpid(runningPid, &status, 0)
                }
            }
        }
        StudioCLI.reapOrphanChildInBackground(pid: runningPid)
        try await waitUntilReaped(runningPid)

        // 2. Already-exited zombie handed off -> reaped immediately via post-resume async pass.
        let exitedPid = try spawnDirectChild(executable: "/usr/bin/true", arguments: [])
        defer {
            if exitedPid > 0 {
                var status: Int32 = 0
                if Darwin.waitpid(exitedPid, &status, WNOHANG) == 0 {
                    _ = Darwin.kill(exitedPid, SIGKILL)
                    _ = Darwin.waitpid(exitedPid, &status, 0)
                }
            }
        }
        // Wait until the child is confirmed exited (still unreaped via WNOWAIT).
        let exitDeadline = ProcessInfo.processInfo.systemUptime + 1.0
        var isZombie = false
        while ProcessInfo.processInfo.systemUptime < exitDeadline {
            var si = siginfo_t()
            if Darwin.waitid(P_PID, id_t(exitedPid), &si, WEXITED | WNOHANG | WNOWAIT) == 0, si.si_pid == exitedPid {
                isZombie = true
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(isZombie, "Expected short-lived child to become zombie before handoff")
        StudioCLI.reapOrphanChildInBackground(pid: exitedPid)
        try await waitUntilReaped(exitedPid)
    }

    // MARK: - 11. Synchronous Shutdown Cleanup

    func test_terminateAllActiveProcessesForShutdown_isIdempotentNoOpWhenIdle() throws {
        defer { StudioCLI.resetShutdownStateForTesting() }
        StudioCLI.terminateAllActiveProcessesForShutdown()
        StudioCLI.terminateAllActiveProcessesForShutdown()
        try assertNoWorkspaceLeak()
    }

    func test_terminateAllActiveProcessesForShutdown_killsProcessGroupAndRemovesWorkspaceSynchronously() async throws {
        defer { StudioCLI.resetShutdownStateForTesting() }

        let sibling = try spawnUnrelatedSiblingProcess()
        defer { if sibling.isRunning { sibling.terminate() } }

        let longSleepingCodex = try writeMockCodex(named: "shutdown-sleep-codex", includeOutputLastMessage: false, execBody: """
        # Spawn a SIGTERM-ignoring grandchild holding inherited pipes so shutdown must SIGKILL the isolated PGID.
        # Record gc.pid only after `trap "" TERM` is armed so shutdown cannot catch the grandchild beforehand.
        /bin/sh -c 'trap "" TERM; printf "%s\\n" "$$" > "$PWD/gc.pid.tmp" && mv "$PWD/gc.pid.tmp" "$PWD/gc.pid"; exec /bin/sleep 30' &
        printf '%s\\n' "$$" > "$PWD/child.pid.tmp" && mv "$PWD/child.pid.tmp" "$PWD/child.pid"
        wait
        """)

        let cfg = makeConfig(generateTimeout: 30.0)
        let schema = validSchema
        let task = Task {
            try await StudioCLI.generate(
                .codex,
                path: longSleepingCodex.path,
                model: "qwen2.5:7b",
                prompt: "shutdown_wait",
                schema: schema,
                config: cfg
            )
        }
        defer {
            task.cancel()
            StudioCLI.terminateAllActiveProcessesForShutdown()
        }

        // Wait until the sandboxed script and its SIGTERM-ignoring grandchild are both running.
        var childPid: pid_t = 0
        var gcPid: pid_t = 0
        let readyDeadline = ProcessInfo.processInfo.systemUptime + 3.0
        while (childPid == 0 || gcPid == 0) && ProcessInfo.processInfo.systemUptime < readyDeadline {
            if let dirs = try? FileManager.default.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil) {
                for dir in dirs where dir.lastPathComponent.hasPrefix("halo-studio-cli-") {
                    let work = dir.appendingPathComponent("runtime/work", isDirectory: true)
                    if childPid == 0,
                       let s = try? String(contentsOf: work.appendingPathComponent("child.pid"), encoding: .utf8),
                       let parsed = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)), parsed > 0 {
                        childPid = parsed
                    }
                    if gcPid == 0,
                       let s = try? String(contentsOf: work.appendingPathComponent("gc.pid"), encoding: .utf8),
                       let parsed = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)), parsed > 0 {
                        gcPid = parsed
                    }
                }
            }
            if childPid == 0 || gcPid == 0 {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }

        XCTAssertGreaterThan(childPid, 0, "Expected sandboxed child PID to be recorded before shutdown")
        XCTAssertGreaterThan(gcPid, 0, "Expected SIGTERM-ignoring grandchild PID to be recorded before shutdown")
        XCTAssertEqual(Darwin.kill(childPid, 0), 0, "Child should be alive before shutdown")
        XCTAssertEqual(Darwin.kill(gcPid, 0), 0, "Grandchild should be alive before shutdown")

        let activeWorkspaces = try FileManager.default.contentsOfDirectory(atPath: tempBase.path)
            .filter { $0.hasPrefix("halo-studio-cli-") }
        XCTAssertEqual(activeWorkspaces.count, 1, "Expected exactly one active isolated workspace before shutdown")

        let shutdownStart = ProcessInfo.processInfo.systemUptime
        StudioCLI.terminateAllActiveProcessesForShutdown()

        // Workspace directory must be deleted synchronously before the async task even unwinds.
        try assertNoWorkspaceLeak()

        // Second invocation must remain a safe idempotent no-op.
        StudioCLI.terminateAllActiveProcessesForShutdown()

        // The awaiting StudioCLI.generate call must fail promptly instead of hanging for 30s.
        do {
            _ = try await task.value
            XCTFail("Expected StudioCLI.generate to fail after shutdown termination")
        } catch let error as StudioCLIError {
            XCTAssertEqual(error, .processFailed)
        } catch {
            XCTFail("Unexpected error after shutdown termination: \(error)")
        }

        let elapsed = ProcessInfo.processInfo.systemUptime - shutdownStart
        XCTAssertLessThan(elapsed, 2.0, "Awaiting StudioCLI.generate took \(elapsed)s to unwind after shutdown")

        let childDead = try await waitUntilProcessDead(childPid)
        let gcDead = try await waitUntilProcessDead(gcPid)
        XCTAssertTrue(childDead, "Sandboxed child \(childPid) must be dead after shutdown")
        XCTAssertTrue(gcDead, "SIGTERM-ignoring grandchild \(gcPid) must be dead after shutdown")
        XCTAssertTrue(sibling.isRunning, "Unrelated sibling process in test PGID must remain alive")

        try assertNoWorkspaceLeak()
    }

    func test_shutdownLatch_rejectsPostShutdownGenerateAndRestoresAfterReset() async throws {
        defer { StudioCLI.resetShutdownStateForTesting() }

        XCTAssertFalse(StudioCLI.isShuttingDownForTesting)

        let sentinel = testRoot.appendingPathComponent("post-shutdown-spawn-sentinel")
        let mockCodex = try writeMockCodex(named: "post-shutdown-codex", includeOutputLastMessage: false, execBody: """
        printf '{"ok":true}'
        """)
        let trapBin = try writeExecutable(at: testRoot.appendingPathComponent("post-shutdown-trap"), script: """
        #!/bin/sh
        touch "\(sentinel.path)"
        exit 0
        """)
        let modelFile = try makeDummyModelFile(name: "post-shutdown-model.gguf")

        StudioCLI.terminateAllActiveProcessesForShutdown()
        XCTAssertTrue(StudioCLI.isShuttingDownForTesting)

        // Post-shutdown generate and renderImage must immediately throw `.cancelled`
        // before spawning any subprocess or leaving any `halo-studio-cli-*` directory behind.
        await assertThrowsCLIError(.cancelled) {
            _ = try await StudioCLI.generate(
                .codex,
                path: trapBin.path,
                model: "qwen2.5:7b",
                prompt: "after_shutdown",
                schema: validSchema,
                config: makeConfig()
            )
        }
        await assertThrowsCLIError(.cancelled) {
            _ = try await StudioCLI.renderImage(
                path: trapBin.path,
                modelFile: modelFile,
                prompt: "after_shutdown",
                config: makeConfig()
            )
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: sentinel.path))
        try assertNoWorkspaceLeak()

        // Resetting shutdown state cleanly restores normal StudioCLI execution.
        StudioCLI.resetShutdownStateForTesting()
        XCTAssertFalse(StudioCLI.isShuttingDownForTesting)

        let data = try await StudioCLI.generate(
            .codex,
            path: mockCodex.path,
            model: "qwen2.5:7b",
            prompt: "after_reset",
            schema: validSchema,
            config: makeConfig()
        )
        XCTAssertEqual(String(data: data, encoding: .utf8), #"{"ok":true}"#)
        try assertNoWorkspaceLeak()
    }

    func test_shutdownLatch_midSpawnRaceKillsNewlySpawnedProcessGroupImmediately() async throws {
        defer { StudioCLI.resetShutdownStateForTesting() }

        func spawnIsolatedProcessGroup(readyFile: URL) throws -> pid_t {
            var attr: posix_spawnattr_t?
            guard posix_spawnattr_init(&attr) == 0 else {
                throw POSIXError(.EIO)
            }
            defer { posix_spawnattr_destroy(&attr) }
            guard posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP)) == 0,
                  posix_spawnattr_setpgroup(&attr, 0) == 0
            else {
                throw POSIXError(.EIO)
            }

            let script = """
            trap "" TERM
            printf 'ready\\n' > "\(readyFile.path).tmp" && mv "\(readyFile.path).tmp" "\(readyFile.path)"
            exec /bin/sleep 30
            """
            let args = ["/bin/sh", "-c", script]
            var ptrs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
            defer { ptrs.forEach { if let p = $0 { free(p) } } }
            ptrs.append(nil)

            var pid: pid_t = 0
            let rc = "/bin/sh".withCString { cExec in
                posix_spawn(&pid, cExec, nil, &attr, ptrs, nil)
            }
            guard rc == 0, pid > 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: rc) ?? .EIO)
            }
            return pid
        }

        let readyFile = testRoot.appendingPathComponent("mid-spawn-ready")
        let racedPid = try spawnIsolatedProcessGroup(readyFile: readyFile)
        var reapedRacedPid = false
        defer {
            if !reapedRacedPid {
                _ = Darwin.kill(-racedPid, SIGKILL)
                _ = Darwin.kill(racedPid, SIGKILL)
                var status: Int32 = 0
                _ = Darwin.waitpid(racedPid, &status, 0)
            }
        }

        // Wait until the isolated child has armed `trap "" TERM`.
        let readyDeadline = ProcessInfo.processInfo.systemUptime + 2.0
        while !FileManager.default.fileExists(atPath: readyFile.path),
              ProcessInfo.processInfo.systemUptime < readyDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: readyFile.path), "Isolated child did not become ready")
        XCTAssertEqual(Darwin.kill(racedPid, 0), 0, "Isolated child should be alive before shutdown")

        // Simulate `terminateAllActiveProcessesForShutdown()` running in the window
        // after `posix_spawn` returned `racedPid` but before `registerProcessGroup(racedPid)`.
        StudioCLI.terminateAllActiveProcessesForShutdown()
        XCTAssertEqual(Darwin.kill(racedPid, 0), 0, "Unregistered child is still alive right before late registration")

        // Late registration must reject and synchronously SIGKILL the isolated process group.
        XCTAssertFalse(StudioCLI.registerProcessGroupForTesting(racedPid))

        var status: Int32 = 0
        let waitRC = Darwin.waitpid(racedPid, &status, 0)
        XCTAssertEqual(waitRC, racedPid, "Late-registered child must terminate immediately after SIGKILL")
        reapedRacedPid = true
        XCTAssertEqual(status & 0x7f, SIGKILL, "SIGTERM-ignoring raced child must be killed by SIGKILL")

        let dead = try await waitUntilProcessDead(racedPid)
        XCTAssertTrue(dead, "Raced process group \(racedPid) must report ESRCH after kill + reap")

        // After reset, registering a live isolated process group succeeds without killing it.
        StudioCLI.resetShutdownStateForTesting()
        let postResetReady = testRoot.appendingPathComponent("post-reset-ready")
        let healthyPid = try spawnIsolatedProcessGroup(readyFile: postResetReady)
        defer {
            _ = Darwin.kill(-healthyPid, SIGKILL)
            _ = Darwin.kill(healthyPid, SIGKILL)
            var s: Int32 = 0
            _ = Darwin.waitpid(healthyPid, &s, 0)
        }
        XCTAssertTrue(StudioCLI.registerProcessGroupForTesting(healthyPid))
        XCTAssertEqual(Darwin.kill(healthyPid, 0), 0, "Healthy child must remain alive after reset registration")
    }

    func test_eintrWrappedPOSIXPaths_fastExitingSubprocessAndLocalWeightsValidation() async throws {
        // 1. `hasLocalWeights` validates regular non-empty files and rejects empty/symlink/missing paths.
        let weightsFile = testRoot.appendingPathComponent("weights.gguf")
        try Data("GGUF-WEIGHTS".utf8).write(to: weightsFile, options: [.atomic])
        XCTAssertTrue(StudioCLI.hasLocalWeights("FROM \"\(weightsFile.path)\"\n"))

        let emptyWeights = testRoot.appendingPathComponent("empty-weights.gguf")
        try Data().write(to: emptyWeights, options: [.atomic])
        XCTAssertFalse(StudioCLI.hasLocalWeights("FROM \"\(emptyWeights.path)\"\n"))

        let symlinkWeights = testRoot.appendingPathComponent("symlink-weights.gguf")
        try FileManager.default.createSymbolicLink(at: symlinkWeights, withDestinationURL: weightsFile)
        XCTAssertFalse(StudioCLI.hasLocalWeights("FROM \"\(symlinkWeights.path)\"\n"))
        XCTAssertFalse(StudioCLI.hasLocalWeights("FROM \"\(testRoot.appendingPathComponent("missing.gguf").path)\"\n"))

        // 2. Rapid immediate-exit subprocesses exercise `waitid`, `unlink`, `open`, `fstat`, and workspace `lstat` cleanup.
        let fastCodex = try writeMockCodex(named: "fast-codex", execBody: """
        out=""
        while [ $# -gt 0 ]; do
          if [ "$1" = "-o" ]; then out="$2"; shift 2; continue; fi
          shift
        done
        printf '{"ok":true}' > "$out"
        exit 0
        """)

        let config = makeConfig(generateTimeout: 5.0)
        for idx in 0..<3 {
            let output = try await StudioCLI.generate(
                .codex,
                path: fastCodex.path,
                model: "qwen2.5:7b",
                prompt: "fast-exit-\(idx)",
                schema: validSchema,
                config: config
            )
            XCTAssertEqual(String(data: output, encoding: .utf8), #"{"ok":true}"#)
        }
        try assertNoWorkspaceLeak()
    }
}
