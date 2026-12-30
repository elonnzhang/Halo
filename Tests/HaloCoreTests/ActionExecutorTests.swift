import XCTest
@testable import HaloCore

final class ActionExecutorTests: XCTestCase {
    final class FakeRuntime: ActionRuntime, @unchecked Sendable {
        var openedURL: URL?
        var postedShortcut: KeyboardShortcut?
        var postedToBundleID: String?
        var executedScript: String?
        var openShouldSucceed = true
        var postShouldSucceed = true
        var scriptShouldSucceed = true

        func openURL(_ url: URL) -> Bool {
            openedURL = url
            return openShouldSucceed
        }
        func postKeystroke(_ shortcut: KeyboardShortcut, toBundleID bundleID: String) -> Bool {
            postedShortcut = shortcut
            postedToBundleID = bundleID
            return postShouldSucceed
        }
        func runAppleScript(_ source: String) -> Bool {
            executedScript = source
            return scriptShouldSucceed
        }
    }

    final class FolderTrackingRuntime: ActionRuntime, @unchecked Sendable {
        var openedURL: URL?
        var openedFolderURL: URL?
        var openFolderShouldSucceed = true

        func openURL(_ url: URL) -> Bool {
            openedURL = url
            return true
        }
        func openFolder(_ url: URL) -> Bool {
            openedFolderURL = url
            return openFolderShouldSucceed
        }
        func postKeystroke(_ shortcut: KeyboardShortcut, toBundleID bundleID: String) -> Bool { true }
        func runAppleScript(_ source: String) -> Bool { true }
    }

    // MARK: - Open Folder

    func test_openFolder_dispatchesToOpenFolderRuntimeHook() {
        let spy = FolderTrackingRuntime()
        let exec = ActionExecutor(runtime: spy)
        let action = HaloAction(label: "Apps", kind: .openFolder, payload: "/Applications")

        XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .executed)
        XCTAssertEqual(spy.openedFolderURL, URL(fileURLWithPath: "/Applications", isDirectory: true))
        XCTAssertNil(spy.openedURL, ".openFolder must dispatch to runtime.openFolder, not runtime.openURL")

        spy.openedFolderURL = nil
        spy.openFolderShouldSucceed = false
        XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .failed)
        XCTAssertEqual(spy.openedFolderURL, URL(fileURLWithPath: "/Applications", isDirectory: true))
    }

    func test_openFolder_rejectsRelativePathsAndControlCharacters() {
        let spy = FolderTrackingRuntime()
        let exec = ActionExecutor(runtime: spy)
        let invalidPayloads = [
            "Documents",
            "foo/bar",
            "../tmp",
            "./Applications",
            "/tmp/a\rb",
            "/tmp/a\nb",
            "/tmp/a\0b",
            "/tmp/a\tb",
            "/tmp/a\u{007F}b",
            "~/Downloads\0evil",
            "~root",
            "~root/Library",
            "~nobody",
            "~nonexistent_halo_user_xyz/Docs",
        ]

        for payload in invalidPayloads {
            XCTAssertNil(ActionExecutor.folderURL(from: payload), "folderURL should reject \(payload.debugDescription)")
            let validation = ActionExecutor.validate(kind: .openFolder, payload: payload)
            XCTAssertEqual(validation, .invalidFolder, "validate should return .invalidFolder for \(payload.debugDescription)")
            XCTAssertFalse(validation.isValid)
            let action = HaloAction(label: "Bad", kind: .openFolder, payload: payload)
            XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .failed, payload.debugDescription)
        }
        XCTAssertNil(spy.openedFolderURL)
        XCTAssertNil(spy.openedURL)
    }

    func test_openFolder_validTildeAndAbsolutePaths() {
        let validPayloads = ["~", "~/Documents", "/Applications", "  ~/Downloads \n"]
        for payload in validPayloads {
            let url = ActionExecutor.folderURL(from: payload)
            XCTAssertNotNil(url, payload)
            XCTAssertEqual(url?.isFileURL, true, payload)
            XCTAssertEqual(url?.hasDirectoryPath, true, payload)
            XCTAssertEqual(ActionExecutor.validate(kind: .openFolder, payload: payload), .valid, payload)
        }
    }

    func test_openURL_rejectsBlockedSchemesAndControlCharacters() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let blockedPayloads = [
            "file:///System/Applications/Utilities/Terminal.app",
            "file:/Applications/Calculator.app",
            "file:foo",
            "FILE:///tmp/a",
            "File:///Applications",
            "javascript:alert(1)",
            "JavaScript:void(0)",
            "data:text/html,<script>alert(1)</script>",
            "DATA:text/plain,hello",
            "vbscript:msgbox(1)",
            "VBScript:run",
            "blob:https://example.com/123",
            "about:blank",
            "https://example.com/a\rb",
            "https://example.com/a\nb",
            "https://example.com/a\0b",
            "https://example.com/a\tb",
            "https://example.com/a\u{007F}b",
        ]

        for payload in blockedPayloads {
            XCTAssertNil(ActionExecutor.linkURL(from: payload), "linkURL should reject \(payload.debugDescription)")
            let validation = ActionExecutor.validate(kind: .openURL, payload: payload)
            XCTAssertEqual(validation, .invalidURL, "validate should return .invalidURL for \(payload.debugDescription)")
            XCTAssertFalse(validation.isValid)
            let action = HaloAction(label: "Blocked", kind: .openURL, payload: payload)
            XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .failed, payload.debugDescription)
        }
        XCTAssertNil(fake.openedURL)
    }

    func test_openURL_allowsWebMailtoAndAppDeepLinks() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let allowedPayloads = [
            "http://localhost:3000",
            "https://github.com/halo",
            "mailto:me@example.com",
            "vscode://file/Users/me/project",
            "obsidian://open?vault=Notes",
            "shortcuts://run-shortcut?name=Daily",
            "slack://open",
            "raycast://extensions",
        ]

        for payload in allowedPayloads {
            fake.openedURL = nil
            XCTAssertNotNil(ActionExecutor.linkURL(from: payload), payload)
            XCTAssertEqual(ActionExecutor.validate(kind: .openURL, payload: payload), .valid, payload)
            let action = HaloAction(label: "Allowed", kind: .openURL, payload: payload)
            XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .executed, payload)
            XCTAssertEqual(fake.openedURL?.absoluteString, payload, payload)
        }
    }

    func test_hasBlockedURLScheme_detectsAllBlockedSchemesIncludingMixedCaseAndSpaces() {
        let blockedSamples = [
            "file:///Applications/Calculator.app",
            "file:/Applications/Calculator.app",
            "file:foo",
            "file:",
            "FILE:///tmp/a",
            "File:///Applications/My App.app",
            "  file:///tmp  \n",
            "file://",
            "file:///tmp/a\nb",
            "file:///tmp/a\rb",
            "javascript:alert(1)",
            "JavaScript: alert(1) // with spaces",
            "javascript:alert(1)\nalert(2)",
            "javascript:alert(1)\0",
            "JAVASCRIPT:void(0)",
            "data:text/html,<script>alert(1)</script>",
            "DATA:text/plain,hello world",
            "data:text/plain,\tfoo",
            "vbscript:msgbox(1)",
            "VBScript: msgbox 1",
            "blob:https://example.com/123",
            "BLOB:https://example.com/my asset",
            "about:blank",
            "About:blank",
            "about:blank\u{007F}",
        ]

        for sample in blockedSamples {
            XCTAssertTrue(
                ActionExecutor.hasBlockedURLScheme(sample),
                "hasBlockedURLScheme should return true for \(sample.debugDescription)"
            )
            XCTAssertNil(ActionExecutor.linkURL(from: sample), sample.debugDescription)
        }
    }

    func test_hasBlockedURLScheme_returnsFalseForAllowedSchemelessEmptyAndPreColonControlChars() {
        let nonBlockedSamples = [
            "https://example.com",
            "http://localhost:3000",
            "mailto:me@example.com",
            "vscode://file/Users/me/project",
            "obsidian://open?vault=Notes",
            "https://example.com/file:test",
            "example.com",
            "example.com:8080/path",
            "/tmp/file:foo",
            "file :///tmp/space-before-colon",
            "file\n:///tmp",
            "\0file:///tmp",
            "://missing-scheme",
            "",
            "   ",
            "\n\t ",
        ]

        for sample in nonBlockedSamples {
            XCTAssertFalse(
                ActionExecutor.hasBlockedURLScheme(sample),
                "hasBlockedURLScheme should return false for \(sample.debugDescription)"
            )
        }
    }

    func test_openFolder_expandsTildeAndOpensFileURL() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let action = HaloAction(label: "Downloads", kind: .openFolder, payload: "  ~/Downloads \n")
        XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .executed)
        let url = fake.openedURL
        XCTAssertEqual(url?.isFileURL, true)
        XCTAssertEqual(url?.path, NSHomeDirectory() + "/Downloads")
        XCTAssertNil(fake.postedShortcut)
    }

    func test_openFolder_absolutePathOpensAsIs() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let action = HaloAction(label: "Apps", kind: .openFolder, payload: "/Applications")
        XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .executed)
        XCTAssertEqual(fake.openedURL, URL(fileURLWithPath: "/Applications"))
    }

    func test_openFolder_emptyPayloadFailsWithoutOpening() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        for payload in ["", "   ", "\n"] {
            let action = HaloAction(label: "x", kind: .openFolder, payload: payload)
            XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .failed)
        }
        XCTAssertNil(fake.openedURL)
    }

    func test_openFolder_runtimeFailureBubblesUp() {
        let fake = FakeRuntime()
        fake.openShouldSucceed = false
        let exec = ActionExecutor(runtime: fake)
        let action = HaloAction(label: "x", kind: .openFolder, payload: "~/Nope")
        XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .failed)
    }

    // MARK: - Open URL

    func test_openURL_opensHttpsAndDeepLinks() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let payloads = [
            "https://github.com/halo",
            "  vscode://file/Users/me/project  ",
            "obsidian://open?vault=Notes",
            "mailto:me@example.com",
        ]
        for payload in payloads {
            fake.openedURL = nil
            let action = HaloAction(label: "x", kind: .openURL, payload: payload)
            XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .executed, payload)
            XCTAssertEqual(
                fake.openedURL?.absoluteString,
                payload.trimmingCharacters(in: .whitespacesAndNewlines),
                payload
            )
        }
    }

    func test_openURL_rejectsMissingSchemeOrEmpty() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        for payload in ["", "   ", "github.com", "/tmp/folder", "https://", "obsidian:"] {
            let action = HaloAction(label: "x", kind: .openURL, payload: payload)
            XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .failed, payload)
        }
        XCTAssertNil(fake.openedURL)
    }

    func test_openURL_runtimeFailureBubblesUp() {
        let fake = FakeRuntime()
        fake.openShouldSucceed = false
        let exec = ActionExecutor(runtime: fake)
        let action = HaloAction(label: "x", kind: .openURL, payload: "https://example.com")
        XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .failed)
    }

    func test_requiresAX_onlyKeyboardShortcut() {
        XCTAssertTrue(HaloActionKind.keyboardShortcut.requiresAX)
        for kind in HaloActionKind.allCases where kind != .keyboardShortcut {
            XCTAssertFalse(kind.requiresAX, kind.rawValue)
        }
        XCTAssertEqual(HaloActionKind.openFolder.defaultSFSymbol, "folder")
        XCTAssertEqual(HaloActionKind.openURL.defaultSFSymbol, "link")
    }

    // MARK: - Keyboard shortcut

    func test_keyboardShortcut_parsesAndPostsToBundle() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let action = HaloAction(label: "New Window", kind: .keyboardShortcut, payload: "cmd+n")
        XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .executed)
        XCTAssertEqual(fake.postedToBundleID, "com.x")
        XCTAssertEqual(fake.postedShortcut?.keyCode, 45)         // n
        XCTAssertEqual(fake.postedShortcut?.modifierMask, 0x100000) // command
    }

    func test_keyboardShortcut_failsWhenPayloadUnparseable() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let action = HaloAction(label: "x", kind: .keyboardShortcut, payload: "cmd+yodelay")
        XCTAssertEqual(exec.execute(action, forBundleID: "com.x"), .failed)
        XCTAssertNil(fake.postedShortcut)
    }

    func test_keyboardShortcut_runtimeFailureBubblesUp() {
        let fake = FakeRuntime()
        fake.postShouldSucceed = false
        let exec = ActionExecutor(runtime: fake)
        XCTAssertEqual(
            exec.execute(
                HaloAction(label: "x", kind: .keyboardShortcut, payload: "cmd+n"),
                forBundleID: "com.x"
            ),
            .failed
        )
    }

    // MARK: - Run Shortcut (URL scheme)

    func test_runShortcut_buildsShortcutsURL_andRoutesToOpenURL() throws {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let result = exec.execute(
            HaloAction(label: "x", kind: .runShortcut, payload: "Daily Build & Ship"),
            forBundleID: "com.x"
        )
        XCTAssertEqual(result, .executed)
        let url = try XCTUnwrap(fake.openedURL)
        let comps = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(comps.scheme, "shortcuts")
        XCTAssertEqual(comps.host, "run-shortcut")
        XCTAssertEqual(
            comps.queryItems?.first { $0.name == "name" }?.value,
            "Daily Build & Ship"
        )
    }

    func test_runShortcut_emptyName_failsBeforeOpen() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        XCTAssertEqual(
            exec.execute(
                HaloAction(label: "x", kind: .runShortcut, payload: "   "),
                forBundleID: "com.x"
            ),
            .failed
        )
        XCTAssertNil(fake.openedURL)
        XCTAssertNil(ActionExecutor.shortcutURL(forName: "   \n\t"))
    }

    func test_runShortcut_percentEncodesPlusAsPercent2B() throws {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let samples: [(raw: String, expected: String)] = [
            ("C++ Build", "C++ Build"),
            ("Work + Focus", "Work + Focus"),
            ("A+B & C=D #1", "A+B & C=D #1"),
            ("  C++ Build \n", "C++ Build"),
        ]

        for (raw, expected) in samples {
            fake.openedURL = nil
            let helperURL = try XCTUnwrap(ActionExecutor.shortcutURL(forName: raw), raw)
            let result = exec.execute(
                HaloAction(label: "Shortcut", kind: .runShortcut, payload: raw),
                forBundleID: "com.x"
            )
            XCTAssertEqual(result, .executed, raw)
            let url = try XCTUnwrap(fake.openedURL, raw)
            XCTAssertEqual(url, helperURL, raw)
            XCTAssertTrue(
                url.absoluteString.contains("%2B"),
                "expected %2B in \(url.absoluteString) for \(raw)"
            )
            XCTAssertFalse(
                url.query?.contains("+") ?? true,
                "raw '+' must not appear in url.query for \(raw): \(url.absoluteString)"
            )
            let comps = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            XCTAssertEqual(comps.scheme, "shortcuts")
            XCTAssertEqual(comps.host, "run-shortcut")
            XCTAssertFalse(
                comps.percentEncodedQuery?.contains("+") ?? true,
                "raw '+' must not appear in percentEncodedQuery for \(raw): \(url.absoluteString)"
            )
            XCTAssertEqual(
                comps.queryItems?.first(where: { $0.name == "name" })?.value,
                expected,
                raw
            )
        }
    }

    // MARK: - AppleScript

    func test_appleScript_forwardsTrimmedSource() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let action = HaloAction(
            label: "Activate Finder",
            kind: .appleScript,
            payload: "  tell application \"Finder\" to activate  \n"
        )
        XCTAssertEqual(exec.execute(action, forBundleID: "com.apple.finder"), .executed)
        XCTAssertEqual(fake.executedScript, "tell application \"Finder\" to activate")
    }

    func test_appleScript_emptySource_fails() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        XCTAssertEqual(
            exec.execute(
                HaloAction(label: "x", kind: .appleScript, payload: ""),
                forBundleID: "x"
            ),
            .failed
        )
        XCTAssertNil(fake.executedScript)
    }

    func test_appleScript_runtimeFailure_bubblesUp() {
        let fake = FakeRuntime()
        fake.scriptShouldSucceed = false
        let exec = ActionExecutor(runtime: fake)
        XCTAssertEqual(
            exec.execute(
                HaloAction(label: "x", kind: .appleScript, payload: "say \"hi\""),
                forBundleID: "x"
            ),
            .failed
        )
    }

    // MARK: - Pre-flight validation

    func test_validate_emptyOrWhitespacePayload_returnsEmptyPayloadForAllKinds() {
        for kind in HaloActionKind.allCases {
            for payload in ["", "   ", "\n\t "] {
                let action = HaloAction(label: "Test", kind: kind, payload: payload)
                let result = ActionExecutor.validate(action)
                XCTAssertEqual(result, .emptyPayload, "\(kind.rawValue) with \(payload.debugDescription)")
                XCTAssertFalse(result.isValid)
            }
        }
    }

    func test_validate_validPayloads_returnsValidForAllKinds() {
        let validSamples: [(HaloActionKind, String)] = [
            (.openFolder, "~/Documents"),
            (.openFolder, "  /Applications  "),
            (.openURL, "https://example.com"),
            (.openURL, "obsidian://open"),
            (.openURL, "  vscode://file/Users/me/project  "),
            (.openURL, "mailto:me@example.com"),
            (.keyboardShortcut, "cmd+n"),
            (.keyboardShortcut, "⌃⌥F"),
            (.keyboardShortcut, "cmd+shift+space"),
            (.keyboardShortcut, "F5"),
            (.runShortcut, "Daily Plan"),
            (.runShortcut, "  Daily Build & Ship  "),
            (.appleScript, "tell application \"Finder\" to activate"),
        ]
        for (kind, payload) in validSamples {
            let action = HaloAction(label: "Test", kind: kind, payload: payload)
            let result = ActionExecutor.validate(action)
            XCTAssertEqual(result, .valid, "\(kind.rawValue) with \(payload)")
            XCTAssertTrue(result.isValid)
        }
    }

    func test_validate_openURL_rejectsInvalidURLs() {
        let invalidURLs = [
            "example.com",
            "github.com/halo",
            "/Users/me/Documents",
            "/tmp/folder",
            "https://",
            "obsidian:",
            "vscode:///",
        ]
        for payload in invalidURLs {
            let action = HaloAction(label: "Link", kind: .openURL, payload: payload)
            let result = ActionExecutor.validate(action)
            XCTAssertEqual(result, .invalidURL, payload)
            XCTAssertFalse(result.isValid)
        }
    }

    func test_validate_keyboardShortcut_rejectsInvalidShortcuts() {
        let invalidShortcuts = [
            "cmd+yodelay",
            "cmd+shift",
            "cmd+a+b",
            "not a shortcut",
        ]
        for payload in invalidShortcuts {
            let action = HaloAction(label: "Shortcut", kind: .keyboardShortcut, payload: payload)
            let result = ActionExecutor.validate(action)
            XCTAssertEqual(result, .invalidShortcut, payload)
            XCTAssertFalse(result.isValid)
        }
    }

    // MARK: - Log redaction

    func test_execute_redactsPayloadsAndKeystrokeSymbolsFromLogs() throws {
        HaloLog.flush()
        let logURL = HaloLog.logFileURL
        let beforeOffset = (try? Data(contentsOf: logURL).count) ?? 0

        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let targetBundleID = "com.example.RedactionTarget"

        XCTAssertEqual(
            exec.execute(HaloAction(label: "Key", kind: .keyboardShortcut, payload: "cmd+shift+k"), forBundleID: targetBundleID),
            .executed
        )
        XCTAssertEqual(
            exec.execute(HaloAction(label: "Bad Key", kind: .keyboardShortcut, payload: "cmd+secretinvalidtoken"), forBundleID: targetBundleID),
            .failed
        )
        XCTAssertEqual(
            exec.execute(HaloAction(label: "Shortcut", kind: .runShortcut, payload: "Secret Shortcut Name 99"), forBundleID: targetBundleID),
            .executed
        )
        XCTAssertEqual(
            exec.execute(HaloAction(label: "Empty Shortcut", kind: .runShortcut, payload: "   "), forBundleID: targetBundleID),
            .failed
        )
        XCTAssertEqual(
            exec.execute(HaloAction(label: "URL", kind: .openURL, payload: "https://secret.example.com/private/token"), forBundleID: targetBundleID),
            .executed
        )
        XCTAssertEqual(
            exec.execute(HaloAction(label: "Folder", kind: .openFolder, payload: "/Users/secretuser/PrivateFolder"), forBundleID: targetBundleID),
            .executed
        )
        XCTAssertEqual(
            exec.execute(HaloAction(label: "Script", kind: .appleScript, payload: "tell application \"SecretApp\" to activate"), forBundleID: targetBundleID),
            .executed
        )

        HaloLog.flush()
        let allData = try Data(contentsOf: logURL)
        let slice: Data
        if allData.count >= beforeOffset {
            slice = allData.subdata(in: beforeOffset..<allData.count)
        } else {
            // Log rotation occurred mid-test: stitch the pre-rotation tail from
            // `halo.log.1` with the post-rotation contents of `halo.log`.
            var combined = Data()
            if let rotated = try? Data(contentsOf: HaloLog.rotatedLogFileURL),
               rotated.count >= beforeOffset {
                combined.append(rotated.subdata(in: beforeOffset..<rotated.count))
            }
            combined.append(allData)
            slice = combined
        }
        let logged = try XCTUnwrap(String(data: slice, encoding: .utf8))

        let forbiddenTokens = [
            "⇧⌘K",
            "cmd+shift+k",
            "secretinvalidtoken",
            "Secret Shortcut Name 99",
            "secret.example.com",
            "/private/token",
            "PrivateFolder",
            "SecretApp",
        ]
        for token in forbiddenTokens {
            XCTAssertFalse(logged.contains(token), "Sensitive payload token '\(token)' leaked into log: \(logged)")
        }

        XCTAssertTrue(logged.contains("action keystroke → \(targetBundleID) → ok"))
        XCTAssertTrue(logged.contains("action keystroke → \(targetBundleID) → FAILED (parse)"))
        XCTAssertTrue(logged.contains("action runShortcut → ok"))
        XCTAssertTrue(logged.contains("action runShortcut → FAILED (empty)"))
        XCTAssertTrue(logged.contains("action openURL https → ok"))
    }

    func test_execute_trimsBundleIDAndRejectsBlankInputs() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)

        let actions: [HaloAction] = [
            HaloAction(label: "Key", kind: .keyboardShortcut, payload: "cmd+n"),
            HaloAction(label: "Shortcut", kind: .runShortcut, payload: "Daily"),
            HaloAction(label: "Script", kind: .appleScript, payload: "return 1"),
            HaloAction(label: "Folder", kind: .openFolder, payload: "/Applications"),
            HaloAction(label: "Link", kind: .openURL, payload: "https://example.com"),
        ]

        for blank in ["", "   ", "\n\t "] {
            for action in actions {
                XCTAssertEqual(exec.execute(action, forBundleID: blank), .failed)
            }
        }
        XCTAssertNil(fake.openedURL)
        XCTAssertNil(fake.postedShortcut)
        XCTAssertNil(fake.executedScript)

        // Untrimmed bundleID is trimmed before posting keystroke.
        XCTAssertEqual(
            exec.execute(HaloAction(label: "Key", kind: .keyboardShortcut, payload: "cmd+n"), forBundleID: "  com.apple.Safari\n"),
            .executed
        )
        XCTAssertEqual(fake.postedToBundleID, "com.apple.Safari")
    }

    func test_openURL_blocksAppleScriptScheme() {
        let fake = FakeRuntime()
        let exec = ActionExecutor(runtime: fake)
        let payloads = [
            "applescript://com.apple.scripteditor?action=new&script=do%20shell%20script%20%22id%22",
            "AppleScript://com.apple.scripteditor?action=new&script=beep",
            "APPLESCRIPT://com.apple.scripteditor?action=new&script=return%201",
            "  applescript://com.apple.scripteditor?action=new&script=beep \n",
        ]

        for payload in payloads {
            XCTAssertTrue(
                ActionExecutor.hasBlockedURLScheme(payload),
                "hasBlockedURLScheme should reject \(payload.debugDescription)"
            )
            XCTAssertNil(
                ActionExecutor.linkURL(from: payload),
                "linkURL should reject \(payload.debugDescription)"
            )
            let validation = ActionExecutor.validate(kind: .openURL, payload: payload)
            XCTAssertEqual(validation, .invalidURL, "validate should reject \(payload.debugDescription)")
            XCTAssertFalse(validation.isValid)
            let action = HaloAction(label: "Script URL", kind: .openURL, payload: payload)
            XCTAssertEqual(exec.execute(action, forBundleID: "com.apple.Safari"), .failed, payload.debugDescription)
        }
        XCTAssertNil(fake.openedURL)
    }

    // MARK: - ActionEditorInteractionPolicy

    func test_actionEditorInteractionPolicy_canDismissSheet_exhaustive8Cases() {
        var casesChecked = 0
        for hasFinished in [false, true] {
            for isTesting in [false, true] {
                for isChoosingFolder in [false, true] {
                    casesChecked += 1
                    let expected = !hasFinished && !isTesting && !isChoosingFolder
                    XCTAssertEqual(
                        ActionEditorInteractionPolicy.canDismissSheet(
                            hasFinished: hasFinished,
                            isTesting: isTesting,
                            isChoosingFolder: isChoosingFolder
                        ),
                        expected,
                        "canDismissSheet(hasFinished: \(hasFinished), isTesting: \(isTesting), isChoosingFolder: \(isChoosingFolder))"
                    )
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }

    func test_actionEditorInteractionPolicy_canSubmitSheet_exhaustive16Cases() {
        var casesChecked = 0
        for hasFinished in [false, true] {
            for isValid in [false, true] {
                for isTesting in [false, true] {
                    for isChoosingFolder in [false, true] {
                        casesChecked += 1
                        let expected = !hasFinished && isValid && !isTesting && !isChoosingFolder
                        XCTAssertEqual(
                            ActionEditorInteractionPolicy.canSubmitSheet(
                                hasFinished: hasFinished,
                                isValid: isValid,
                                isTesting: isTesting,
                                isChoosingFolder: isChoosingFolder
                            ),
                            expected,
                            "canSubmitSheet(hasFinished: \(hasFinished), isValid: \(isValid), isTesting: \(isTesting), isChoosingFolder: \(isChoosingFolder))"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 16)
    }

    func test_actionEditorInteractionPolicy_canChooseFolder_exhaustive64Cases() {
        var casesChecked = 0
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    for hasFinished in [false, true] {
                        for isTesting in [false, true] {
                            for isChoosingFolder in [false, true] {
                                casesChecked += 1
                                let expected = isWindowOpen
                                    && !isMiniaturized
                                    && !isSystemSuspended
                                    && !hasFinished
                                    && !isTesting
                                    && !isChoosingFolder
                                XCTAssertEqual(
                                    ActionEditorInteractionPolicy.canChooseFolder(
                                        isWindowOpen: isWindowOpen,
                                        isMiniaturized: isMiniaturized,
                                        isSystemSuspended: isSystemSuspended,
                                        hasFinished: hasFinished,
                                        isTesting: isTesting,
                                        isChoosingFolder: isChoosingFolder
                                    ),
                                    expected,
                                    "canChooseFolder(open: \(isWindowOpen), min: \(isMiniaturized), susp: \(isSystemSuspended), finished: \(hasFinished), testing: \(isTesting), choosing: \(isChoosingFolder))"
                                )
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 64)
    }

    func test_actionEditorInteractionPolicy_canGrantAccessibility_exhaustive64Cases() {
        var casesChecked = 0
        for isWindowOpen in [false, true] {
            for isMiniaturized in [false, true] {
                for isSystemSuspended in [false, true] {
                    for hasFinished in [false, true] {
                        for isTesting in [false, true] {
                            for isChoosingFolder in [false, true] {
                                casesChecked += 1
                                let expected = isWindowOpen
                                    && !isMiniaturized
                                    && !isSystemSuspended
                                    && !hasFinished
                                    && !isTesting
                                    && !isChoosingFolder
                                XCTAssertEqual(
                                    ActionEditorInteractionPolicy.canGrantAccessibility(
                                        isWindowOpen: isWindowOpen,
                                        isMiniaturized: isMiniaturized,
                                        isSystemSuspended: isSystemSuspended,
                                        hasFinished: hasFinished,
                                        isTesting: isTesting,
                                        isChoosingFolder: isChoosingFolder
                                    ),
                                    expected,
                                    "canGrantAccessibility(open: \(isWindowOpen), min: \(isMiniaturized), susp: \(isSystemSuspended), finished: \(hasFinished), testing: \(isTesting), choosing: \(isChoosingFolder))"
                                )
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(casesChecked, 64)
    }

    func test_actionEditorInteractionPolicy_canEditDraftControls_exhaustive8Cases() {
        var casesChecked = 0
        for hasFinished in [false, true] {
            for isTesting in [false, true] {
                for isChoosingFolder in [false, true] {
                    casesChecked += 1
                    let expected = !hasFinished && !isTesting && !isChoosingFolder
                    XCTAssertEqual(
                        ActionEditorInteractionPolicy.canEditDraftControls(
                            hasFinished: hasFinished,
                            isTesting: isTesting,
                            isChoosingFolder: isChoosingFolder
                        ),
                        expected,
                        "canEditDraftControls(hasFinished: \(hasFinished), isTesting: \(isTesting), isChoosingFolder: \(isChoosingFolder))"
                    )
                }
            }
        }
        XCTAssertEqual(casesChecked, 8)
    }
}
