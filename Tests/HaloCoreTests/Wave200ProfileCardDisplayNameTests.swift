import XCTest
@testable import HaloCore

final class Wave200ProfileCardDisplayNameTests: XCTestCase {

    func test_lowercaseTwoSegmentDotAppFilenamesStripExtensionToStem() {
        let cases: [(raw: String, bundleID: String, expected: String)] = [
            ("studio.app", "com.example.Studio", "studio"),
            ("cloud.app", "com.example.Cloud", "cloud"),
            ("design.app", "com.example.Design", "design"),
            ("dev.app", "com.example.Dev", "dev"),
            ("ai.app", "com.example.AI", "ai"),
            ("tech.app", "com.example.Tech", "tech"),
            ("software.app", "com.example.Software", "software"),
            ("studio.APP", "com.example.Studio", "studio"),
            ("app.app", "com.example.MyApp", "app"),
        ]

        for testCase in cases {
            let actual = ProfileCardModel.sanitizeDisplayName(
                testCase.raw,
                fallbackBundleID: testCase.bundleID
            )
            XCTAssertEqual(
                actual,
                testCase.expected,
                "Expected \(testCase.raw) to sanitize to \(testCase.expected), got \(actual)"
            )
        }
    }

    func test_lowercaseDotAppConsistentWithPathPrefixedAndCapitalizedForms() {
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "/Applications/studio.app",
                fallbackBundleID: "com.example.Studio"
            ),
            "studio"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "studio.app",
                fallbackBundleID: "com.example.Studio"
            ),
            "studio"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "Studio.app",
                fallbackBundleID: "com.example.Studio"
            ),
            "Studio"
        )
    }

    func test_reverseDNSAndBrandNameRegressionsPreserved() {
        // 3+ segment reverse-DNS ending in .App / .app still resolves to last component.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "Com.Company.App",
                fallbackBundleID: "com.other.Client"
            ),
            "App"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "com.example.app",
                fallbackBundleID: "com.other.Client"
            ),
            "app"
        )

        // Genuine 2-segment reverse-DNS bundle IDs still extract their trailing component.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "com.spotify",
                fallbackBundleID: "com.spotify"
            ),
            "spotify"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "io.tailscale",
                fallbackBundleID: "io.tailscale.ipn.macos"
            ),
            "tailscale"
        )
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "dev.warp",
                fallbackBundleID: "dev.warp.Warp-Stable"
            ),
            "warp"
        )

        // Capitalized 2-segment brand names remain untouched.
        XCTAssertEqual(
            ProfileCardModel.sanitizeDisplayName(
                "Studio.fm",
                fallbackBundleID: "fm.studio.Desktop"
            ),
            "Studio.fm"
        )
    }
}
