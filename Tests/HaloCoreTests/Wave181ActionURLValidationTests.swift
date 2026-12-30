import XCTest
@testable import HaloCore

final class Wave181ActionURLValidationTests: XCTestCase {
    private final class SpyRuntime: ActionRuntime, @unchecked Sendable {
        var openedURL: URL?

        func openURL(_ url: URL) -> Bool {
            openedURL = url
            return true
        }

        func postKeystroke(_ shortcut: KeyboardShortcut, toBundleID bundleID: String) -> Bool { true }
        func runAppleScript(_ source: String) -> Bool { true }
    }

    func test_malformedHTTPAndHTTPSURLs_rejectedByLinkURLValidateAndExecute() {
        let runtime = SpyRuntime()
        let executor = ActionExecutor(runtime: runtime)

        let malformedURLs = [
            "http:example.com",
            "https:foo",
            "HTTP:example.com",
            "HTTPS:example.com/path",
            "https://?foo",
            "https://#bar",
            "http:///etc/passwd",
            "https://:8080",
            "https://user@",
            "https://example.com:0",
            "https://example.com:65536",
            "https://example.com:99999",
            "https://example.com:99999999999999999999999999999999",
            "https://example.com:abc",
            "https://example.com:-1",
            "https://[::1]:0",
            "https://[::1]:65536",
            "https://[::1]:99999",
            "https://[::1]:abc",
            "https://%20/",
        ]

        for payload in malformedURLs {
            XCTAssertNil(
                ActionExecutor.linkURL(from: payload),
                "linkURL must reject \(payload.debugDescription)"
            )
            let validation = ActionExecutor.validate(kind: .openURL, payload: payload)
            XCTAssertEqual(
                validation,
                .invalidURL,
                "validate must return .invalidURL for \(payload.debugDescription)"
            )
            XCTAssertFalse(validation.isValid, payload.debugDescription)

            let action = HaloAction(label: "Bad URL", kind: .openURL, payload: payload)
            XCTAssertEqual(
                executor.execute(action, forBundleID: "com.apple.Safari"),
                .failed,
                "execute must fail for \(payload.debugDescription)"
            )
        }

        XCTAssertNil(runtime.openedURL)
    }

    func test_validHTTPAndHTTPSURLs_acceptedByLinkURLValidateAndExecute() {
        let runtime = SpyRuntime()
        let executor = ActionExecutor(runtime: runtime)

        let validURLs = [
            "http://localhost:3000",
            "https://example.com:443/path?a=1#b",
            "http://127.0.0.1:1/",
            "http://[::1]:65535",
            "http://[::1]:8080",
            "HTTPS://Example.COM",
            "  https://example.com/docs  \n",
        ]

        for payload in validURLs {
            runtime.openedURL = nil
            let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)

            let parsed = ActionExecutor.linkURL(from: payload)
            XCTAssertNotNil(parsed, "linkURL must accept \(payload.debugDescription)")
            XCTAssertEqual(parsed?.absoluteString, trimmed, payload.debugDescription)

            let validation = ActionExecutor.validate(kind: .openURL, payload: payload)
            XCTAssertEqual(validation, .valid, "validate must accept \(payload.debugDescription)")
            XCTAssertTrue(validation.isValid, payload.debugDescription)

            let action = HaloAction(label: "Valid URL", kind: .openURL, payload: payload)
            XCTAssertEqual(
                executor.execute(action, forBundleID: "com.apple.Safari"),
                .executed,
                "execute must succeed for \(payload.debugDescription)"
            )
            XCTAssertEqual(runtime.openedURL?.absoluteString, trimmed, payload.debugDescription)
        }
    }

    func test_nonHTTPDeepLinks_remainAllowedByLinkURLValidateAndExecute() {
        let runtime = SpyRuntime()
        let executor = ActionExecutor(runtime: runtime)

        let deepLinks = [
            "mailto:me@example.com",
            "obsidian://open?vault=Notes",
            "vscode://file/Users/me/project",
            "shortcuts://run-shortcut?name=Daily",
            "slack://open",
            "tel:+1-555-0100",
        ]

        for payload in deepLinks {
            runtime.openedURL = nil

            let parsed = ActionExecutor.linkURL(from: payload)
            XCTAssertNotNil(parsed, "linkURL must accept deep link \(payload.debugDescription)")
            XCTAssertEqual(parsed?.absoluteString, payload, payload.debugDescription)

            let validation = ActionExecutor.validate(kind: .openURL, payload: payload)
            XCTAssertEqual(validation, .valid, "validate must accept deep link \(payload.debugDescription)")

            let action = HaloAction(label: "Deep Link", kind: .openURL, payload: payload)
            XCTAssertEqual(
                executor.execute(action, forBundleID: "com.apple.Safari"),
                .executed,
                "execute must succeed for deep link \(payload.debugDescription)"
            )
            XCTAssertEqual(runtime.openedURL?.absoluteString, payload, payload.debugDescription)
        }
    }
}
