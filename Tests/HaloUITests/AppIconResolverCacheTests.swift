import XCTest
import AppKit
@testable import HaloUI

@MainActor
final class AppIconResolverCacheTests: XCTestCase {

    override func setUp() {
        super.setUp()
        AppIconResolver._resetCacheForTests()
    }

    /// Same bundleID resolved twice should return the exact same NSImage
    /// reference — that's the whole point of the cache. The second call
    /// must NOT round-trip through NSWorkspace.
    func test_repeatLookup_returnsSameNSImageInstance() throws {
        // Finder is on every Mac; if NSWorkspace can't find it the test
        // bails rather than failing — there's no useful signal there.
        guard let first = AppIconResolver.icon(for: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }
        let second = AppIconResolver.icon(for: "com.apple.finder")
        XCTAssertTrue(first === second,
                      "Second lookup should hit the cache, not a fresh NSImage")
    }

    /// Cache must have a non-zero count limit so a long-running session
    /// can't grow unbounded.
    func test_cacheHasFiniteCountLimit() {
        let limit = AppIconResolver._cacheCountLimit()
        XCTAssertGreaterThan(limit, 0)
        XCTAssertLessThanOrEqual(limit, 4096,
                                 "An NSCache limit in the thousands suggests someone removed the cap")
    }

    /// Unknown bundle IDs return nil and don't poison the cache for the
    /// next lookup of the same key (e.g. an app that installs after).
    func test_unknownBundleID_returnsNil_andIsNotCached() {
        let probe = "com.halo.tests.intentionally.unregistered.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.icon(for: probe))
        // Second call should still return nil but more importantly we
        // shouldn't crash from a cached-nil contradicting NSImage's
        // non-optional setObject signature.
        XCTAssertNil(AppIconResolver.icon(for: probe))
    }

    /// `prefetchIcon(bundleID:url:)` warms the `NSImage` cache without
    /// rasterizing a 160×160 `CGImage` bitmap into `cgCache`.
    func test_prefetchIcon_populatesNSImageCacheWithoutCGImage() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        // Use a synthetic bundle ID with Finder's URL so `icon(for:)` can only
        // succeed if `prefetchIcon` populated `cache` itself (NSWorkspace lookup
        // by this synthetic bundle ID returns nil).
        let syntheticID = "com.halo.tests.prefetchIcon.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.icon(for: syntheticID))
        XCTAssertNil(AppIconResolver.cachedCGIcon(for: syntheticID))

        AppIconResolver.prefetchIcon(bundleID: syntheticID, url: finderURL)

        let cachedImage = AppIconResolver.icon(for: syntheticID)
        XCTAssertNotNil(cachedImage, "prefetchIcon must populate the NSImage cache")
        XCTAssertNil(
            AppIconResolver.cachedCGIcon(for: syntheticID),
            "prefetchIcon must not rasterize or populate cgCache"
        )

        // Calling prefetchIcon again keeps the existing cached NSImage identity.
        AppIconResolver.prefetchIcon(bundleID: syntheticID, url: finderURL)
        XCTAssertTrue(cachedImage === AppIconResolver.icon(for: syntheticID))

        // Subsequent cgIcon rasterizes into cgCache while preserving the existing NSImage.
        let cg = AppIconResolver.cgIcon(for: syntheticID, url: finderURL)
        XCTAssertNotNil(cg)
        XCTAssertNotNil(AppIconResolver.cachedCGIcon(for: syntheticID))
        XCTAssertTrue(cachedImage === AppIconResolver.icon(for: syntheticID))

        // Cold cgIcon populates both caches after rasterizing.
        let coldID = "com.halo.tests.coldCGIcon.\(UUID().uuidString)"
        XCTAssertNotNil(AppIconResolver.cgIcon(for: coldID, url: finderURL))
        XCTAssertNotNil(AppIconResolver.cachedCGIcon(for: coldID))
        XCTAssertNotNil(AppIconResolver.icon(for: coldID))
    }
}

