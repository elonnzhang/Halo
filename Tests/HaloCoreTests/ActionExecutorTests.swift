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

    // MARK: - Open Folder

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
        let slice = allData.count >= beforeOffset ? allData.subdata(in: beforeOffset..<allData.count) : allData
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
}
