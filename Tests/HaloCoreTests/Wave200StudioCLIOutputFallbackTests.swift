import Foundation
import XCTest
@testable import HaloCore

final class Wave200StudioCLIOutputFallbackTests: XCTestCase {

    private let validJSON = Data(#"{"theme":"aurora","ok":true}"#.utf8)
    private let validSchema = Data("""
    {"type":"object","properties":{"theme":{"type":"string"},"ok":{"type":"boolean"}},"required":["theme","ok"],"additionalProperties":false}
    """.utf8)

    // MARK: - Unit tests for selectCodexOutputPayload + extractValidatedJSONData

    func test_missingEmptyAndWhitespaceOnlyOutputFilesFallBackToStdout() throws {
        let blankOutputFiles: [Data?] = [
            nil,
            Data(),
            Data("\n".utf8),
            Data("\r\n".utf8),
            Data("  \t \n ".utf8),
        ]

        for fileData in blankOutputFiles {
            let selected = StudioCLI.selectCodexOutputPayload(
                outputFileData: fileData,
                stdout: validJSON
            )
            XCTAssertEqual(selected, validJSON)

            let validated = try StudioCLI.extractValidatedJSONData(
                from: selected,
                maxBytes: 64 * 1024
            )
            XCTAssertEqual(validated, validJSON)
        }
    }

    func test_bothOutputFileAndStdoutBlankStillThrowsEmptyOutput() {
        let selected = StudioCLI.selectCodexOutputPayload(
            outputFileData: Data("\n".utf8),
            stdout: Data(" \t\r\n ".utf8)
        )

        XCTAssertThrowsError(
            try StudioCLI.extractValidatedJSONData(from: selected, maxBytes: 64 * 1024)
        ) { error in
            XCTAssertEqual(error as? StudioCLIError, .emptyOutput)
        }
    }

    func test_validOutputFileTakesPrecedenceOverNoisyNonJSONStdout() throws {
        let noisyStdout = Data("Downloading metadata...\nBanner: codex exec\n".utf8)
        let selected = StudioCLI.selectCodexOutputPayload(
            outputFileData: validJSON,
            stdout: noisyStdout
        )
        XCTAssertEqual(selected, validJSON)

        let validated = try StudioCLI.extractValidatedJSONData(
            from: selected,
            maxBytes: 64 * 1024
        )
        XCTAssertEqual(validated, validJSON)
    }

    func test_invalidUTF8AndMalformedNonBlankOutputFileFailClosedWithoutFallingBackToStdout() {
        let invalidPayloads: [Data] = [
            Data([0xFF, 0xFE]),
            Data("not json".utf8),
        ]

        for badFileData in invalidPayloads {
            let selected = StudioCLI.selectCodexOutputPayload(
                outputFileData: badFileData,
                stdout: validJSON
            )
            XCTAssertEqual(selected, badFileData)

            XCTAssertThrowsError(
                try StudioCLI.extractValidatedJSONData(from: selected, maxBytes: 64 * 1024)
            ) { error in
                XCTAssertEqual(error as? StudioCLIError, .invalidJSONOutput)
            }
        }
    }

    // MARK: - End-to-end StudioCLI.generate verification

    func test_generateEndToEndFallsBackToStdoutWhenOutputFileContainsOnlyNewline() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let testRoot = repoRoot.appendingPathComponent(
            ".build/wave200-studio-cli-fallback-\(UUID().uuidString)",
            isDirectory: true
        )
        let fakeHome = testRoot.appendingPathComponent("home", isDirectory: true)
        let tempBase = testRoot.appendingPathComponent("tmp", isDirectory: true)

        let fm = FileManager.default
        try fm.createDirectory(
            at: fakeHome.appendingPathComponent(".local/bin", isDirectory: true),
            withIntermediateDirectories: true
        )
        try fm.createDirectory(at: tempBase, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: testRoot) }

        let mockOllama = fakeHome.appendingPathComponent(".local/bin/ollama")
        try writeExecutable(at: mockOllama, script: """
        #!/bin/sh
        [ "$1" = "show" ] || exit 1
        echo "FROM $0"
        """)

        let mockCodex = testRoot.appendingPathComponent("newline-output-codex")
        try writeExecutable(at: mockCodex, script: """
        #!/bin/sh
        if [ "$1" = "exec" ] && [ "$2" = "--help" ]; then
          cat <<'EOF'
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
          -o, --output-last-message <FILE>
        EOF
          exit 0
        fi

        OUT_FILE=""
        while [ "$#" -gt 0 ]; do
          if [ "$1" = "-o" ]; then
            shift
            OUT_FILE="$1"
          fi
          shift
        done

        # Consume stdin prompt cleanly.
        cat >/dev/null

        # Write only a trailing newline to `-o` while emitting valid JSON on stdout.
        if [ -n "$OUT_FILE" ]; then
          printf '\\n' > "$OUT_FILE"
        fi
        printf '{"theme":"aurora","ok":true}'
        """)

        let config = StudioCLI.Configuration(
            environment: ["PATH": "/usr/bin:/bin"],
            homeDirectory: fakeHome.path,
            temporaryBaseDirectory: tempBase,
            sandboxExecPath: "/usr/bin/sandbox-exec",
            detectTimeoutSeconds: 5.0,
            generateTimeoutSeconds: 5.0,
            imageTimeoutSeconds: 5.0,
            maxStdoutBytes: 64 * 1024,
            maxStderrBytes: 16 * 1024,
            maxPromptBytes: 8 * 1024,
            maxSchemaBytes: 16 * 1024,
            maxImageBytes: 1024 * 1024
        )

        let data = try await StudioCLI.generate(
            .codex,
            path: mockCodex.path,
            model: "qwen2.5:7b",
            prompt: "generate aurora theme",
            schema: validSchema,
            config: config
        )

        XCTAssertEqual(String(data: data, encoding: .utf8), #"{"theme":"aurora","ok":true}"#)
        let remaining = try fm.contentsOfDirectory(atPath: tempBase.path)
        XCTAssertTrue(remaining.isEmpty, "Workspace leaked: \(remaining)")
    }

    private func writeExecutable(at url: URL, script: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(script.utf8).write(to: url, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
}
