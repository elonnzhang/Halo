import XCTest
import AppKit
import SwiftUI
import os
import HaloCore
@testable import HaloUI

@MainActor
final class AppIconResolverCacheTests: XCTestCase {

    override func setUp() {
        super.setUp()
        AppIconResolver._resetCacheForTests()
    }

    override func tearDown() {
        AppIconResolver._resetCacheForTests()
        super.tearDown()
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

    // MARK: - Bounded monotonic negative cache

    func test_negativeCache_suppressesRepeatedLookupsWithinTTL() {
        let state = OSAllocatedUnfairLock(initialState: (now: TimeInterval(1000.0), calls: 0))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { _ in
                state.withLock { $0.calls += 1 }
                return nil
            }
        )

        let probe = "com.halo.tests.missing.suppress.\(UUID().uuidString)"
        XCTAssertEqual(AppIconResolver._missingCacheCountLimit(), 256)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probe))

        // First miss hits the URL resolver once and caches the negative result.
        XCTAssertNil(AppIconResolver.icon(for: probe))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probe))
        XCTAssertNil(AppIconResolver.cachedIcon(for: probe))

        // Subsequent lookups across icon, cgIcon, and prefetchIcon (including
        // whitespace-padded variants) short-circuit without calling the resolver.
        state.withLock { $0.now = 1029.5 }
        XCTAssertNil(AppIconResolver.icon(for: probe))
        XCTAssertNil(AppIconResolver.icon(for: "  \(probe)\n"))
        XCTAssertNil(AppIconResolver.cgIcon(for: probe))
        AppIconResolver.prefetchIcon(bundleID: probe)
        XCTAssertEqual(state.withLock { $0.calls }, 1)
    }

    func test_negativeCache_expiresAfterTTLAndRetriesResolution() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let state = OSAllocatedUnfairLock(initialState: (
            now: TimeInterval(500.0),
            calls: 0,
            resolvedURL: URL?.none
        ))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { _ in
                state.withLock { s in
                    s.calls += 1
                    return s.resolvedURL
                }
            }
        )

        let probe = "com.halo.tests.missing.expiry.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.icon(for: probe))
        XCTAssertEqual(state.withLock { $0.calls }, 1)

        // App becomes available before expiry, but negative cache holds until TTL elapses.
        state.withLock {
            $0.resolvedURL = finderURL
            $0.now = 529.9
        }
        XCTAssertNil(AppIconResolver.icon(for: probe))
        XCTAssertEqual(state.withLock { $0.calls }, 1)

        // Once monotonic clock reaches expiry, resolver is retried and succeeds.
        state.withLock { $0.now = 530.0 }
        let resolved = AppIconResolver.icon(for: probe)
        XCTAssertNotNil(resolved)
        XCTAssertEqual(state.withLock { $0.calls }, 2)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probe))
    }

    func test_applicationURL_sharesNegativeCacheWithIconAndRespectsInvalidation() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let state = OSAllocatedUnfairLock(initialState: (
            now: TimeInterval(600.0),
            calls: 0,
            resolvedURL: URL?.none
        ))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { _ in
                state.withLock { s in
                    s.calls += 1
                    return s.resolvedURL
                }
            }
        )

        // Blank / whitespace bundle IDs return nil without hitting the resolver or negative cache.
        for blank in ["", " ", "  \t\n "] {
            XCTAssertNil(AppIconResolver.applicationURL(for: blank))
        }
        XCTAssertEqual(state.withLock { $0.calls }, 0)

        // Miss via applicationURL populates the shared negative cache and suppresses
        // redundant lookups from both applicationURL and icon(for:).
        let probe = "com.halo.tests.appURL.shared.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.applicationURL(for: probe))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probe))

        state.withLock { $0.now = 615.0 }
        XCTAssertNil(AppIconResolver.applicationURL(for: "  \(probe)\n"))
        XCTAssertNil(AppIconResolver.icon(for: probe))
        XCTAssertNil(AppIconResolver.cgIcon(for: probe))
        XCTAssertEqual(state.withLock { $0.calls }, 1)

        // Reverse direction: miss via icon(for:) also suppresses applicationURL(for:).
        let probeFromIcon = "com.halo.tests.appURL.fromIcon.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.icon(for: probeFromIcon))
        XCTAssertEqual(state.withLock { $0.calls }, 2)
        XCTAssertNil(AppIconResolver.applicationURL(for: probeFromIcon))
        XCTAssertEqual(state.withLock { $0.calls }, 2)

        // invalidateMissing clears the shared negative entry immediately so
        // applicationURL(for:) retries and returns the newly available URL.
        state.withLock {
            $0.resolvedURL = finderURL
            $0.now = 620.0
        }
        AppIconResolver.invalidateMissing(for: "  \(probe)\t")
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probe))

        let resolvedURL = AppIconResolver.applicationURL(for: probe)
        XCTAssertEqual(resolvedURL, finderURL)
        XCTAssertEqual(state.withLock { $0.calls }, 3)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probe))
    }

    func test_negativeCache_invalidateMissingClearsEntryImmediately() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let state = OSAllocatedUnfairLock(initialState: (
            now: TimeInterval(200.0),
            calls: 0,
            resolvedURL: URL?.none
        ))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { _ in
                state.withLock { s in
                    s.calls += 1
                    return s.resolvedURL
                }
            }
        )

        let probe = "com.halo.tests.missing.invalidate.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.icon(for: probe))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probe))

        // Invalidating (even with surrounding whitespace) clears the entry before TTL expires.
        state.withLock {
            $0.resolvedURL = finderURL
            $0.now = 205.0
        }
        AppIconResolver.invalidateMissing(for: "  \(probe)\t")
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probe))

        let resolved = AppIconResolver.icon(for: probe)
        XCTAssertNotNil(resolved)
        XCTAssertEqual(state.withLock { $0.calls }, 2)
    }

    func test_negativeCache_explicitURLPositiveResolutionClearsNegativeEntry() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let state = OSAllocatedUnfairLock(initialState: (now: TimeInterval(800.0), calls: 0))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { _ in
                state.withLock { $0.calls += 1 }
                return nil
            }
        )

        // prefetchIcon with explicit URL clears any negative entry without invoking URL resolver.
        let probePrefetch = "com.halo.tests.missing.explicitPrefetch.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.icon(for: probePrefetch))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probePrefetch))

        AppIconResolver.prefetchIcon(bundleID: probePrefetch, url: finderURL)
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probePrefetch))
        XCTAssertNotNil(AppIconResolver.icon(for: probePrefetch))

        // cgIcon with explicit URL also clears any negative entry without invoking URL resolver.
        let probeCG = "com.halo.tests.missing.explicitCG.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.cgIcon(for: probeCG))
        XCTAssertEqual(state.withLock { $0.calls }, 2)
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probeCG))

        XCTAssertNotNil(AppIconResolver.cgIcon(for: probeCG, url: finderURL))
        XCTAssertEqual(state.withLock { $0.calls }, 2)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probeCG))
        XCTAssertNotNil(AppIconResolver.cachedCGIcon(for: probeCG))
    }

    func test_staleExplicitURL_uninstalledAppDoesNotPoisonCacheAndPopulatesNegativeCache() {
        let state = OSAllocatedUnfairLock(initialState: (now: TimeInterval(900.0), calls: 0))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { _ in
                state.withLock { $0.calls += 1 }
                return nil
            }
        )

        let nonexistentURL = URL(fileURLWithPath: "/Applications/HaloNonexistent-\(UUID().uuidString).app")

        // cgIcon with a stale/deleted explicit URL must fall back to resolver, return nil,
        // avoid caching macOS's generic blank document icon, and populate the negative cache.
        let probeCG = "com.halo.tests.staleURL.cg.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.cgIcon(for: probeCG, url: nonexistentURL))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertNil(AppIconResolver.cachedIcon(for: probeCG))
        XCTAssertNil(AppIconResolver.cachedCGIcon(for: probeCG))
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probeCG))

        // Repeat lookup hits negative cache without invoking resolver again.
        XCTAssertNil(AppIconResolver.cgIcon(for: probeCG, url: nonexistentURL))
        XCTAssertEqual(state.withLock { $0.calls }, 1)

        // prefetchIcon with a stale/deleted explicit URL also refuses to poison cache
        // and populates the negative cache cleanly.
        let probePrefetch = "com.halo.tests.staleURL.prefetch.\(UUID().uuidString)"
        AppIconResolver.prefetchIcon(bundleID: probePrefetch, url: nonexistentURL)
        XCTAssertEqual(state.withLock { $0.calls }, 2)
        XCTAssertNil(AppIconResolver.cachedIcon(for: probePrefetch))
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probePrefetch))
    }

    func test_staleExplicitURL_movedAppFallsBackToResolvedApplicationURL() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let state = OSAllocatedUnfairLock(initialState: (now: TimeInterval(950.0), calls: 0))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { _ in
                state.withLock { $0.calls += 1 }
                return finderURL
            }
        )

        let nonexistentURL = URL(fileURLWithPath: "/Applications/HaloMoved-\(UUID().uuidString).app")

        // cgIcon with stale explicit URL falls back to resolveApplicationURL and caches real icon.
        let probeCG = "com.halo.tests.staleURL.moved.cg.\(UUID().uuidString)"
        XCTAssertNotNil(AppIconResolver.cgIcon(for: probeCG, url: nonexistentURL))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertNotNil(AppIconResolver.cachedCGIcon(for: probeCG))
        XCTAssertNotNil(AppIconResolver.cachedIcon(for: probeCG))
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probeCG))

        // prefetchIcon with stale explicit URL also falls back cleanly to resolveApplicationURL.
        let probePrefetch = "com.halo.tests.staleURL.moved.prefetch.\(UUID().uuidString)"
        AppIconResolver.prefetchIcon(bundleID: probePrefetch, url: nonexistentURL)
        XCTAssertEqual(state.withLock { $0.calls }, 2)
        XCTAssertNotNil(AppIconResolver.cachedIcon(for: probePrefetch))
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probePrefetch))

        // Non-file URLs (e.g. https://) are rejected by validatedExplicitURL and fall back cleanly.
        let nonFileURL = URL(string: "https://example.com/app")!
        let probeNonFile = "com.halo.tests.staleURL.nonFile.cg.\(UUID().uuidString)"
        XCTAssertNotNil(AppIconResolver.cgIcon(for: probeNonFile, url: nonFileURL))
        XCTAssertEqual(state.withLock { $0.calls }, 3)
        XCTAssertNotNil(AppIconResolver.cachedCGIcon(for: probeNonFile))
        XCTAssertNotNil(AppIconResolver.cachedIcon(for: probeNonFile))
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probeNonFile))
    }

    func test_negativeCache_nonPositiveTTLDisablesNegativeCaching() {
        for ttl in [0.0, -5.0] {
            AppIconResolver._resetCacheForTests()
            let state = OSAllocatedUnfairLock(initialState: (now: TimeInterval(100.0), calls: 0))
            AppIconResolver._setNegativeCacheForTests(
                ttl: ttl,
                clock: { state.withLock { $0.now } },
                urlResolver: { _ in
                    state.withLock { $0.calls += 1 }
                    return nil
                }
            )

            let probe = "com.halo.tests.missing.disabledTTL.\(UUID().uuidString)"
            XCTAssertNil(AppIconResolver.icon(for: probe))
            XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probe))
            XCTAssertNil(AppIconResolver.icon(for: probe))
            XCTAssertEqual(
                state.withLock { $0.calls },
                2,
                "ttl=\(ttl) must disable negative caching and retry every lookup"
            )
        }
    }

    func test_boundedCache_removeValueDecrementsCostAndRecoversFromIntMaxSaturation() {
        let cache = AppIconResolver.BoundedCache<Int>(countLimit: 4, totalCostLimit: 0)

        // Removing a missing key is a clean no-op.
        cache.removeValue(forKey: "absent")
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.totalCost, 0)

        // Normal cost subtraction.
        cache.setValue(1, forKey: "a", cost: 30)
        cache.setValue(2, forKey: "b", cost: 45)
        XCTAssertEqual(cache.totalCost, 75)
        cache.removeValue(forKey: "a")
        XCTAssertNil(cache.value(forKey: "a"))
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.totalCost, 45)

        // Removing a saturated Int.max key recalculates remaining totalCost accurately.
        cache.setValue(3, forKey: "huge", cost: Int.max)
        XCTAssertEqual(cache.totalCost, Int.max)
        cache.removeValue(forKey: "huge")
        XCTAssertNil(cache.value(forKey: "huge"))
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.totalCost, 45)

        // Removing the last entry zeroes totalCost cleanly.
        cache.removeValue(forKey: "b")
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.totalCost, 0)
    }

    // MARK: - BoundedCache invariants & saturating cost

    func test_boundedCache_saturatesTotalCostAndRespectsLimits() {
        // Negative limits sanitize to 0 (unbounded).
        let unbounded = AppIconResolver.BoundedCache<Int>(countLimit: -5, totalCostLimit: -10)
        XCTAssertEqual(unbounded.countLimit, 0)
        XCTAssertEqual(unbounded.totalCostLimit, 0)

        // Adding Int.max + 100 must saturate instead of trapping on Int overflow.
        unbounded.setValue(1, forKey: "a", cost: Int.max)
        unbounded.setValue(2, forKey: "b", cost: 100)
        XCTAssertEqual(unbounded.totalCost, Int.max)
        XCTAssertEqual(unbounded.count, 2)

        // Replacing the Int.max key recalculates totalCost accurately without underflow/drift.
        unbounded.setValue(3, forKey: "a", cost: 50)
        XCTAssertEqual(unbounded.totalCost, 150)

        // Negative costs (including Int.min) clamp to 0 without overflow.
        unbounded.setValue(4, forKey: "neg", cost: Int.min)
        XCTAssertEqual(unbounded.totalCost, 150)

        // Count-only limit with saturated totalCost recalculates cleanly after count eviction.
        let countOnly = AppIconResolver.BoundedCache<Int>(countLimit: 2, totalCostLimit: 0)
        countOnly.setValue(1, forKey: "oldMax", cost: Int.max)
        countOnly.setValue(2, forKey: "mid", cost: 40)
        XCTAssertEqual(countOnly.totalCost, Int.max)
        countOnly.setValue(3, forKey: "newest", cost: 60)
        XCTAssertNil(countOnly.value(forKey: "oldMax"))
        XCTAssertEqual(countOnly.count, 2)
        XCTAssertEqual(countOnly.totalCost, 100)

        // Bounded by totalCostLimit == Int.max: inserting an item that would overflow
        // evicts LRU entries before adding so totalCost never exceeds totalCostLimit.
        let maxBounded = AppIconResolver.BoundedCache<Int>(countLimit: 10, totalCostLimit: Int.max)
        maxBounded.setValue(1, forKey: "old", cost: Int.max - 10)
        maxBounded.setValue(2, forKey: "new", cost: 100)
        XCTAssertNil(maxBounded.value(forKey: "old"))
        XCTAssertEqual(maxBounded.value(forKey: "new"), 2)
        XCTAssertEqual(maxBounded.totalCost, 100)

        // Count limit & cost limit reject oversized entries and evict LRU.
        let lru = AppIconResolver.BoundedCache<String>(countLimit: 2, totalCostLimit: 100)
        lru.setValue("oversized", forKey: "huge", cost: 101)
        XCTAssertNil(lru.value(forKey: "huge"))
        XCTAssertEqual(lru.count, 0)
        XCTAssertEqual(lru.totalCost, 0)

        lru.setValue("one", forKey: "k1", cost: 40)
        lru.setValue("two", forKey: "k2", cost: 40)
        _ = lru.value(forKey: "k1") // refresh k1 so k2 is LRU
        lru.setValueIfAbsent("three", forKey: "k3", cost: 40)
        XCTAssertEqual(lru.value(forKey: "k1"), "one")
        XCTAssertNil(lru.value(forKey: "k2"))
        XCTAssertEqual(lru.value(forKey: "k3"), "three")
        XCTAssertLessThanOrEqual(lru.count, 2)
        XCTAssertLessThanOrEqual(lru.totalCost, 100)

        // setValueIfAbsent keeps existing value intact.
        lru.setValueIfAbsent("ignored", forKey: "k1", cost: 10)
        XCTAssertEqual(lru.value(forKey: "k1"), "one")

        // Replacing an existing key with an oversized cost (> totalCostLimit) removes old value and deducts its cost.
        let costBeforeOversize = lru.totalCost
        lru.setValue("too-big", forKey: "k1", cost: 200)
        XCTAssertNil(lru.value(forKey: "k1"))
        XCTAssertEqual(lru.totalCost, costBeforeOversize - 40)

        lru.removeAll()
        XCTAssertEqual(lru.count, 0)
        XCTAssertEqual(lru.totalCost, 0)
    }

    func test_boundedCache_getOrInsertPreservesIdentityAndPromotesMRU() {
        final class Box: @unchecked Sendable {
            let tag: String
            init(_ tag: String) { self.tag = tag }
        }

        let cache = AppIconResolver.BoundedCache<Box>(countLimit: 2, totalCostLimit: 100)
        let first = Box("first")
        let duplicate = Box("duplicate")
        let second = Box("second")
        let third = Box("third")

        // Cold insert stores and returns candidate.
        let inserted = cache.getOrInsert(first, forKey: "k1", cost: 40)
        XCTAssertTrue(inserted === first)
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.totalCost, 40)

        // Second key makes k1 older than k2.
        XCTAssertTrue(cache.getOrInsert(second, forKey: "k2", cost: 40) === second)

        // Existing key returns the original instance AND promotes k1 to MRU.
        let existing = cache.getOrInsert(duplicate, forKey: "k1", cost: 10)
        XCTAssertTrue(existing === first, "getOrInsert must preserve existing cached instance identity")
        XCTAssertEqual(cache.totalCost, 80, "getOrInsert hit must not mutate existing entry cost")

        // Inserting k3 evicts LRU (k2), proving k1 was promoted to MRU by getOrInsert.
        XCTAssertTrue(cache.getOrInsert(third, forKey: "k3", cost: 40) === third)
        XCTAssertTrue(cache.value(forKey: "k1") === first)
        XCTAssertNil(cache.value(forKey: "k2"))
        XCTAssertTrue(cache.value(forKey: "k3") === third)
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.totalCost, 80)

        // Oversized candidate (> totalCostLimit) is returned without inserting or evicting.
        let huge = Box("huge")
        XCTAssertTrue(cache.getOrInsert(huge, forKey: "huge", cost: 101) === huge)
        XCTAssertNil(cache.value(forKey: "huge"))
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.totalCost, 80)

        // Extreme negative / Int.max costs clamp and saturate safely in getOrInsert.
        let unbounded = AppIconResolver.BoundedCache<Box>(countLimit: 4, totalCostLimit: 0)
        let neg = Box("neg")
        let maxBox = Box("max")
        XCTAssertTrue(unbounded.getOrInsert(neg, forKey: "neg", cost: Int.min) === neg)
        XCTAssertEqual(unbounded.totalCost, 0)
        XCTAssertTrue(unbounded.getOrInsert(maxBox, forKey: "max", cost: Int.max) === maxBox)
        XCTAssertEqual(unbounded.totalCost, Int.max)
    }

    func test_cachedIcon_isNonBlockingAndDoesNotPopulateColdEntries() throws {
        // Blank/whitespace keys return nil without touching LaunchServices.
        for blank in ["", " ", "  \t\n "] {
            XCTAssertNil(AppIconResolver.cachedIcon(for: blank))
        }

        // Cold Finder lookup via cachedIcon returns nil and must not populate cache.
        XCTAssertNil(AppIconResolver.cachedIcon(for: "com.apple.finder"))
        XCTAssertNil(AppIconResolver.cachedIcon(for: "  com.apple.finder \n"))

        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let syntheticID = "com.halo.tests.cachedIcon.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.cachedIcon(for: syntheticID))

        // After prefetchIcon inserts into cache, cachedIcon returns the exact NSImage instance.
        AppIconResolver.prefetchIcon(bundleID: syntheticID, url: finderURL)
        let cached = AppIconResolver.cachedIcon(for: syntheticID)
        XCTAssertNotNil(cached)
        XCTAssertTrue(cached === AppIconResolver.cachedIcon(for: "  \(syntheticID)\t"))
        XCTAssertTrue(cached === AppIconResolver.icon(for: syntheticID))
    }

    func test_cachedIcon_zeroResolverCallsNoNegativeCachePollution_andPrefetchRecoversAfterInvalidate() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let state = OSAllocatedUnfairLock(initialState: (
            now: TimeInterval(400.0),
            calls: 0,
            resolvedURL: URL?.none
        ))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { _ in
                state.withLock { s in
                    s.calls += 1
                    return s.resolvedURL
                }
            }
        )

        let probeExplicit = "com.halo.tests.cachedIcon.zeroResolver.explicit.\(UUID().uuidString)"
        let probeDiscovered = "com.halo.tests.cachedIcon.zeroResolver.discovered.\(UUID().uuidString)"

        // Non-blocking cachedIcon lookup invokes urlResolver 0 times and does not pollute negative cache.
        XCTAssertNil(AppIconResolver.cachedIcon(for: probeExplicit))
        XCTAssertNil(AppIconResolver.cachedIcon(for: "  \(probeExplicit)\n"))
        XCTAssertEqual(state.withLock { $0.calls }, 0)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probeExplicit))

        // Missing probe populates the negative cache with 1 resolver call; cachedIcon still skips resolver.
        XCTAssertNil(AppIconResolver.icon(for: probeExplicit))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probeExplicit))
        XCTAssertNil(AppIconResolver.cachedIcon(for: probeExplicit))
        XCTAssertEqual(state.withLock { $0.calls }, 1)

        // After invalidateMissing, prefetchIcon(bundleID:url:) cleanly restores a warm cache hit.
        AppIconResolver.invalidateMissing(for: probeExplicit)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probeExplicit))
        AppIconResolver.prefetchIcon(bundleID: probeExplicit, url: finderURL)
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probeExplicit))
        let warmedExplicit = AppIconResolver.cachedIcon(for: probeExplicit)
        XCTAssertNotNil(warmedExplicit)
        XCTAssertTrue(warmedExplicit === AppIconResolver.icon(for: probeExplicit))
        XCTAssertEqual(state.withLock { $0.calls }, 1)

        // Same recovery path when prefetchIcon discovers the URL via urlResolver after invalidateMissing.
        XCTAssertNil(AppIconResolver.icon(for: probeDiscovered))
        XCTAssertEqual(state.withLock { $0.calls }, 2)
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probeDiscovered))

        state.withLock { $0.resolvedURL = finderURL }
        AppIconResolver.invalidateMissing(for: probeDiscovered)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probeDiscovered))
        AppIconResolver.prefetchIcon(bundleID: probeDiscovered, url: nil)
        XCTAssertEqual(state.withLock { $0.calls }, 3)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probeDiscovered))
        let warmedDiscovered = AppIconResolver.cachedIcon(for: probeDiscovered)
        XCTAssertNotNil(warmedDiscovered)
        XCTAssertTrue(warmedDiscovered === AppIconResolver.icon(for: probeDiscovered))
        XCTAssertEqual(state.withLock { $0.calls }, 3)
    }

    // MARK: - Blank / whitespace bundleID rejection

    func test_blankAndWhitespaceBundleIDs_areRejectedEarly() throws {
        let blanks = ["", " ", "   \t\n  "]
        let fallbackURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")

        for blank in blanks {
            XCTAssertNil(AppIconResolver.icon(for: blank))
            XCTAssertNil(AppIconResolver.cgIcon(for: blank, url: fallbackURL))
            XCTAssertNil(AppIconResolver.cachedCGIcon(for: blank))
            AppIconResolver.prefetchIcon(bundleID: blank, url: fallbackURL)
            XCTAssertNil(AppIconResolver.icon(for: blank))
        }

        // Valid bundleID with surrounding whitespace trims to the canonical cache key.
        guard let finderURL = fallbackURL else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }
        let syntheticID = "com.halo.tests.trimmed.\(UUID().uuidString)"
        AppIconResolver.prefetchIcon(bundleID: "  \(syntheticID)\n", url: finderURL)
        let img1 = AppIconResolver.icon(for: syntheticID)
        let img2 = AppIconResolver.icon(for: "\t\(syntheticID) ")
        XCTAssertNotNil(img1)
        XCTAssertTrue(img1 === img2)
    }

    // MARK: - Color(studioHex:) hardening

    func test_studioHex_parsesValidAndRejectsInvalidStrings() throws {
        func srgb(_ hex: String) throws -> (r: CGFloat, g: CGFloat, b: CGFloat) {
            let ns = try XCTUnwrap(NSColor(Color(studioHex: hex)).usingColorSpace(.sRGB))
            return (ns.redComponent, ns.greenComponent, ns.blueComponent)
        }

        let hashRGB = try srgb("#FF8000")
        XCTAssertEqual(hashRGB.r, 1.0, accuracy: 0.005)
        XCTAssertEqual(hashRGB.g, 128.0 / 255.0, accuracy: 0.005)
        XCTAssertEqual(hashRGB.b, 0.0, accuracy: 0.005)

        // Accepts omitted '#' and surrounding whitespace/newlines.
        let bareRGB = try srgb("  3366cc \n")
        XCTAssertEqual(bareRGB.r, 0x33 / 255.0, accuracy: 0.005)
        XCTAssertEqual(bareRGB.g, 0x66 / 255.0, accuracy: 0.005)
        XCTAssertEqual(bareRGB.b, 0xCC / 255.0, accuracy: 0.005)

        // Invalid inputs fall back cleanly to black (0x000000).
        for invalid in ["", "   ", "#", "#123", "#1234567", "#GGGGGG", "+12345", "not-a-color"] {
            let c = try srgb(invalid)
            XCTAssertEqual(c.r, 0, accuracy: 0.005, "Expected black fallback for '\(invalid)'")
            XCTAssertEqual(c.g, 0, accuracy: 0.005, "Expected black fallback for '\(invalid)'")
            XCTAssertEqual(c.b, 0, accuracy: 0.005, "Expected black fallback for '\(invalid)'")
        }
    }

    // MARK: - StudioArtwork & StudioBotanicalWheel non-finite smoke test

    @MainActor
    func test_studioArtworkAndBotanicalWheel_renderSafelyWithDegenerateInputs() {
        var theme = StudioTheme()
        theme.shape = .leaf
        theme.opacity = .nan
        var petal = StudioTheme.Petal()
        petal.color = "invalid"
        petal.length = .nan
        petal.iconScale = .infinity
        theme.petals["com.test.nan"] = petal
        let artwork = StudioArtwork(theme: theme)

        let layout = RadialGeometry.ringLayout(
            slotCount: 6,
            baseDiscDiameter: 380,
            baseTotalDiameter: 460,
            deadzoneRadius: 44,
            baseIconSize: 52,
            baseIconRadius: 118
        )
        let ring = layout.rings[0]
        let sector = StudioSector(slot: 0, ring: ring, layout: layout, theme: theme, length: .nan)

        let sectorView = StudioSectorFill(
            sector: sector,
            artwork: artwork,
            color: Color(studioHex: "bad"),
            discDiameter: .nan,
            innerRadius: .infinity,
            outerRadius: -.infinity
        )
        let mountView = StudioMount(mount: .tile, iconSize: .nan)
        let slots = (0..<6).map { idx in
            HaloSlot(
                id: idx,
                app: AppRef(bundleID: idx == 0 ? "com.test.nan" : "com.test.\(idx)", name: "App \(idx)"),
                identityColor: IdentityColor(lightness: 0.6, chroma: 0.12, hue: 180),
                runState: .running
            )
        }
        let botanicalView = StudioBotanicalWheel(artwork: artwork, layout: layout, slots: slots)

        for view in [AnyView(sectorView.frame(width: 64, height: 64)),
                     AnyView(mountView.frame(width: 32, height: 32)),
                     AnyView(botanicalView)] {
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            _ = renderer.cgImage
        }
    }

    // MARK: - Non-blocking RadialView icon lookup & background prefetch

    func test_coldCachedIcon_skipsResolver_andBackgroundPrefetchPopulatesMainActorCache() async throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let state = OSAllocatedUnfairLock(initialState: (calls: 0, url: finderURL))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            urlResolver: { _ in
                state.withLock { s in
                    s.calls += 1
                    return s.url
                }
            }
        )

        let probe = "com.halo.tests.radial.asyncWarm.\(UUID().uuidString)"

        // Cold non-blocking lookup on @MainActor returns nil without invoking urlResolver.
        XCTAssertNil(AppIconResolver.cachedIcon(for: probe))
        XCTAssertEqual(state.withLock { $0.calls }, 0)

        // Off-main prefetch warms the shared NSImage cache safely.
        await Task.detached(priority: .userInitiated) {
            AppIconResolver.prefetchIcon(bundleID: probe)
        }.value

        XCTAssertEqual(state.withLock { $0.calls }, 1)
        let warmed = AppIconResolver.cachedIcon(for: probe)
        XCTAssertNotNil(warmed)
        // Subsequent @MainActor cache hits do not re-invoke urlResolver.
        XCTAssertTrue(warmed === AppIconResolver.cachedIcon(for: probe))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
    }

    func test_radialCenterHubPresentation_andTargetBundleID_handleColdToWarmCacheTransition() async throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let state = OSAllocatedUnfairLock(initialState: (calls: 0, url: finderURL))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            urlResolver: { _ in
                state.withLock { s in
                    s.calls += 1
                    return s.url
                }
            }
        )

        let hoveredColor = IdentityColor(lightness: 0.62, chroma: 0.18, hue: 210)
        let hoveredID = "com.halo.tests.centerHub.hover.\(UUID().uuidString)"
        let originID = "com.halo.tests.centerHub.origin.\(UUID().uuidString)"
        let hoveredSlot = HaloSlot(
            id: 0,
            app: AppRef(bundleID: hoveredID, name: "Safari"),
            identityColor: hoveredColor,
            runState: .running
        )
        let arc = ActiveArc(
            slotIndex: 0,
            bundleID: hoveredID,
            appName: "Safari",
            chips: [.builtin(.quit), .builtin(.fullscreenToggle), .builtin(.hide), .emptyCustom],
            appIsFullscreen: false,
            axGranted: false
        )

        // Priority of target bundle ID resolution for background warming.
        XCTAssertEqual(
            RadialView.centerHubTargetBundleID(
                activeArc: arc,
                hoveredSlot: nil,
                isHoveredIdentityHidden: false,
                summonOriginBundleID: originID
            ),
            hoveredID
        )
        XCTAssertEqual(
            RadialView.centerHubTargetBundleID(
                activeArc: nil,
                hoveredSlot: hoveredSlot,
                isHoveredIdentityHidden: false,
                summonOriginBundleID: originID
            ),
            hoveredID
        )
        XCTAssertEqual(
            RadialView.centerHubTargetBundleID(
                activeArc: nil,
                hoveredSlot: hoveredSlot,
                isHoveredIdentityHidden: true,
                summonOriginBundleID: originID
            ),
            originID
        )
        XCTAssertNil(
            RadialView.centerHubTargetBundleID(
                activeArc: nil,
                hoveredSlot: nil,
                isHoveredIdentityHidden: false,
                summonOriginBundleID: nil
            )
        )

        // Cold cache: centerHubPresentation backed by cachedIcon falls back cleanly with 0 resolver calls.
        let coldHover = RadialView.centerHubPresentation(
            activeArc: nil,
            slots: [hoveredSlot],
            hoveredSlot: hoveredSlot,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { AppIconResolver.cachedIcon(for: $0) != nil }
        )
        XCTAssertEqual(coldHover, .monogram(letter: "S", color: hoveredColor))

        let coldOrigin = RadialView.centerHubPresentation(
            activeArc: nil,
            slots: [hoveredSlot],
            hoveredSlot: nil,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { AppIconResolver.cachedIcon(for: $0) != nil }
        )
        XCTAssertEqual(coldOrigin, .empty)
        XCTAssertEqual(state.withLock { $0.calls }, 0)

        // After off-main prefetch, cachedIcon returns warm icons immediately for both hovered and origin.
        await Task.detached(priority: .userInitiated) {
            AppIconResolver.prefetchIcon(bundleID: hoveredID)
            AppIconResolver.prefetchIcon(bundleID: originID)
        }.value
        XCTAssertEqual(state.withLock { $0.calls }, 2)

        let warmHover = RadialView.centerHubPresentation(
            activeArc: nil,
            slots: [hoveredSlot],
            hoveredSlot: hoveredSlot,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { AppIconResolver.cachedIcon(for: $0) != nil }
        )
        XCTAssertEqual(warmHover, .icon(bundleID: hoveredID))

        let warmOrigin = RadialView.centerHubPresentation(
            activeArc: nil,
            slots: [hoveredSlot],
            hoveredSlot: nil,
            isHoveredIdentityHidden: false,
            summonOriginBundleID: originID,
            hasIcon: { AppIconResolver.cachedIcon(for: $0) != nil }
        )
        XCTAssertEqual(warmOrigin, .icon(bundleID: originID))
        XCTAssertEqual(state.withLock { $0.calls }, 2)
    }

    // MARK: - Aspect-fit rasterization & DominantColorExtractor AppKit hardening

    func test_aspectFittedRect_handlesWideTallSquareZeroAndNonFiniteSizes() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)

        let wide = AppIconResolver.aspectFittedRect(for: CGSize(width: 200, height: 100), in: bounds)
        XCTAssertEqual(wide.origin.x, 0, accuracy: 0.001)
        XCTAssertEqual(wide.origin.y, 25, accuracy: 0.001)
        XCTAssertEqual(wide.width, 100, accuracy: 0.001)
        XCTAssertEqual(wide.height, 50, accuracy: 0.001)

        let tall = AppIconResolver.aspectFittedRect(for: CGSize(width: 100, height: 200), in: bounds)
        XCTAssertEqual(tall.origin.x, 25, accuracy: 0.001)
        XCTAssertEqual(tall.origin.y, 0, accuracy: 0.001)
        XCTAssertEqual(tall.width, 50, accuracy: 0.001)
        XCTAssertEqual(tall.height, 100, accuracy: 0.001)

        let square = AppIconResolver.aspectFittedRect(for: CGSize(width: 64, height: 64), in: bounds)
        XCTAssertEqual(square.origin.x, 0, accuracy: 0.001)
        XCTAssertEqual(square.origin.y, 0, accuracy: 0.001)
        XCTAssertEqual(square.width, 100, accuracy: 0.001)
        XCTAssertEqual(square.height, 100, accuracy: 0.001)

        let zero = AppIconResolver.aspectFittedRect(for: .zero, in: bounds)
        XCTAssertEqual(zero, bounds)

        let nanSize = AppIconResolver.aspectFittedRect(for: CGSize(width: CGFloat.nan, height: 100), in: bounds)
        XCTAssertEqual(nanSize, bounds)

        let infSize = AppIconResolver.aspectFittedRect(for: CGSize(width: 100, height: CGFloat.infinity), in: bounds)
        XCTAssertEqual(infSize, bounds)
    }

    func test_rasterize_wideDrawingHandlerNSImage_preservesTransparentLetterboxing() throws {
        let wideImage = NSImage(size: NSSize(width: 200, height: 100), flipped: false) { rect in
            NSColor(srgbRed: 0.15, green: 0.55, blue: 0.95, alpha: 1.0).setFill()
            rect.fill()
            return true
        }

        let side = 64
        let cg = try XCTUnwrap(AppIconResolver.rasterize(wideImage, pixelSide: side))
        XCTAssertEqual(cg.width, side)
        XCTAssertEqual(cg.height, side)

        // Read back RGBA pixels to verify top/bottom letterboxing bands are transparent
        // while the center band (rows 16..<48) is opaque.
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let readCtx = try XCTUnwrap(CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        readCtx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        func alphaAt(x: Int, y: Int) -> UInt8 {
            pixels[(y * side + x) * 4 + 3]
        }

        let midX = side / 2
        XCTAssertEqual(alphaAt(x: midX, y: 4), 0, "Top letterbox band should be transparent")
        XCTAssertEqual(alphaAt(x: midX, y: side - 5), 0, "Bottom letterbox band should be transparent")
        XCTAssertEqual(alphaAt(x: midX, y: side / 2), 255, "Center band should be opaque")
    }

    func test_dominantColorExtractor_handlesDegenerateSizesNonSquareColorAndRestoresGraphicsContext() throws {
        let extractor = DominantColorExtractor()

        // Zero and NaN sizes return nil cleanly.
        let zeroImage = NSImage(size: .zero)
        XCTAssertNil(extractor.extract(from: zeroImage))

        let nanImage = NSImage(size: NSSize(width: CGFloat.nan, height: 64))
        XCTAssertNil(extractor.extract(from: nanImage))

        // Set a sentinel graphics context and verify extract(from:) restores it.
        let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let sentinelCG = try XCTUnwrap(CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let sentinelContext = NSGraphicsContext(cgContext: sentinelCG, flipped: false)
        let priorContext = NSGraphicsContext.current
        NSGraphicsContext.current = sentinelContext
        defer { NSGraphicsContext.current = priorContext }

        // Non-square vivid orange image (200×100) should extract an orange hue (~35–60° in OKLCH)
        // without stretching or clobbering NSGraphicsContext.current.
        let nonSquareOrange = NSImage(size: NSSize(width: 200, height: 100), flipped: false) { rect in
            NSColor(srgbRed: 0.98, green: 0.45, blue: 0.08, alpha: 1.0).setFill()
            rect.fill()
            return true
        }
        let extracted = try XCTUnwrap(extractor.extract(from: nonSquareOrange))
        XCTAssertGreaterThan(extracted.chroma, 0.08)
        XCTAssertTrue(
            extracted.hue >= 20 && extracted.hue <= 75,
            "Expected orange hue in OKLCH, got \(extracted.hue)"
        )
        XCTAssertTrue(
            NSGraphicsContext.current === sentinelContext,
            "DominantColorExtractor.extract(from:) must restore NSGraphicsContext.current"
        )
    }

    // MARK: - Negative cache non-finite clock/TTL & rasterize overflow hardening

    func test_negativeCache_nonFiniteNowDoesNotEvictValidEntry() {
        let state = OSAllocatedUnfairLock(initialState: (now: TimeInterval(1000.0), calls: 0))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { _ in
                state.withLock { $0.calls += 1 }
                return nil
            }
        )

        let probe = "com.halo.tests.missing.nonFiniteNow.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.icon(for: probe))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probe))

        // Non-finite clock readings must not evict the valid cached expiration.
        for badNow: TimeInterval in [.nan, .infinity, -.infinity] {
            state.withLock { $0.now = badNow }
            XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probe))
            // Even a lookup while the clock is non-finite must not overwrite/evict the valid entry.
            XCTAssertNil(AppIconResolver.icon(for: probe))
        }
        let callsAfterNonFinite = state.withLock { $0.calls }
        XCTAssertEqual(callsAfterNonFinite, 4)

        // Once the clock returns to a finite timestamp before expiry, the original entry is still active.
        state.withLock { $0.now = 1015.0 }
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probe))
        XCTAssertNil(AppIconResolver.icon(for: probe))
        XCTAssertEqual(
            state.withLock { $0.calls },
            callsAfterNonFinite,
            "Valid negative cache entry must survive transient non-finite clock readings"
        )
    }

    func test_negativeCache_nonFiniteOrNonPositiveTTLAndOverflowingExpiryNeverPoisonCache() {
        for badTTL: TimeInterval in [.infinity, -.infinity, .nan, 0.0, -1.0] {
            AppIconResolver._resetCacheForTests()
            let state = OSAllocatedUnfairLock(initialState: (now: TimeInterval(100.0), calls: 0))
            AppIconResolver._setNegativeCacheForTests(
                ttl: badTTL,
                clock: { state.withLock { $0.now } },
                urlResolver: { _ in
                    state.withLock { $0.calls += 1 }
                    return nil
                }
            )

            let probe = "com.halo.tests.missing.badTTL.\(UUID().uuidString)"
            XCTAssertNil(AppIconResolver.icon(for: probe))
            XCTAssertFalse(
                AppIconResolver._isMissingCachedForTests(probe),
                "ttl=\(badTTL) must never insert into missingCache"
            )
            XCTAssertNil(AppIconResolver.icon(for: probe))
            XCTAssertEqual(
                state.withLock { $0.calls },
                2,
                "ttl=\(badTTL) must not suppress subsequent lookups"
            )
        }

        // Finite now + finite ttl that overflows Double to .infinity must not poison missingCache.
        AppIconResolver._resetCacheForTests()
        let overflowState = OSAllocatedUnfairLock(
            initialState: (now: TimeInterval.greatestFiniteMagnitude, calls: 0)
        )
        AppIconResolver._setNegativeCacheForTests(
            ttl: TimeInterval.greatestFiniteMagnitude,
            clock: { overflowState.withLock { $0.now } },
            urlResolver: { _ in
                overflowState.withLock { $0.calls += 1 }
                return nil
            }
        )
        let overflowProbe = "com.halo.tests.missing.overflowTTL.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.icon(for: overflowProbe))
        overflowState.withLock { $0.now = 100.0 }
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(overflowProbe))
        XCTAssertNil(AppIconResolver.icon(for: overflowProbe))
        XCTAssertEqual(overflowState.withLock { $0.calls }, 2)
    }

    func test_rasterize_overflowingOrNonPositivePixelSideSafelyReturnsNil() {
        let image = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }

        for invalidSide in [Int.min, -1, 0, Int.max / 2, Int.max] {
            XCTAssertNil(
                AppIconResolver.rasterize(image, pixelSide: invalidSide),
                "rasterize must return nil safely for pixelSide=\(invalidSide)"
            )
        }
    }

    // MARK: - Localized app display names

    func test_resolvedAppName_coversAllFiveFallbackTiersTrimmingNonStringsAndNonAppURLs() {
        let appURL = URL(fileURLWithPath: "/Applications/RawDiskApp.app")

        // Tier 1: localized CFBundleDisplayName (trimmed) wins over all lower tiers.
        XCTAssertEqual(
            AppIconResolver.resolvedAppName(
                localizedInfo: [
                    "CFBundleDisplayName": "  备忘录 \n",
                    "CFBundleName": "LocalizedShort",
                ],
                info: [
                    "CFBundleDisplayName": "InfoDisplay",
                    "CFBundleName": "InfoName",
                ],
                bundleURL: appURL
            ),
            "备忘录"
        )

        // Tier 2: localized CFBundleName used when localized display name is blank or non-String.
        XCTAssertEqual(
            AppIconResolver.resolvedAppName(
                localizedInfo: [
                    "CFBundleDisplayName": "   \t\n ",
                    "CFBundleName": "\tLocalizedName  ",
                ],
                info: [
                    "CFBundleDisplayName": "InfoDisplay",
                    "CFBundleName": "InfoName",
                ],
                bundleURL: appURL
            ),
            "LocalizedName"
        )
        XCTAssertEqual(
            AppIconResolver.resolvedAppName(
                localizedInfo: [
                    "CFBundleDisplayName": 42,
                    "CFBundleName": "LocalizedAfterInt",
                ],
                info: [
                    "CFBundleDisplayName": "InfoDisplay",
                    "CFBundleName": "InfoName",
                ],
                bundleURL: appURL
            ),
            "LocalizedAfterInt"
        )

        // Tier 3: info CFBundleDisplayName used when localized entries are missing/blank/non-String.
        XCTAssertEqual(
            AppIconResolver.resolvedAppName(
                localizedInfo: [
                    "CFBundleDisplayName": ["not", "a", "string"],
                    "CFBundleName": "   ",
                ],
                info: [
                    "CFBundleDisplayName": "  Notes Display \n",
                    "CFBundleName": "NotesName",
                ],
                bundleURL: appURL
            ),
            "Notes Display"
        )

        // Tier 4: info CFBundleName used when higher tiers are missing/blank/non-String.
        XCTAssertEqual(
            AppIconResolver.resolvedAppName(
                localizedInfo: nil,
                info: [
                    "CFBundleDisplayName": NSNumber(value: 1),
                    "CFBundleName": "  Notes Short \t",
                ],
                bundleURL: appURL
            ),
            "Notes Short"
        )

        // Tier 5a: trimmed filename stem when all dictionary candidates fail.
        XCTAssertEqual(
            AppIconResolver.resolvedAppName(
                localizedInfo: ["CFBundleDisplayName": "", "CFBundleName": 0],
                info: ["CFBundleDisplayName": " \n ", "CFBundleName": false],
                bundleURL: URL(fileURLWithPath: "/Applications/  My Utility .app")
            ),
            "My Utility"
        )

        // Tier 5b: blank stem after deleting extension falls back to lastPathComponent.
        let blankStemURL = URL(fileURLWithPath: "/Applications/   .app")
        XCTAssertEqual(
            AppIconResolver.resolvedAppName(
                localizedInfo: nil,
                info: nil,
                bundleURL: blankStemURL
            ),
            "   .app"
        )

        // Non-.app URLs fall back cleanly to stem / lastPathComponent.
        XCTAssertEqual(
            AppIconResolver.resolvedAppName(
                localizedInfo: nil,
                info: nil,
                bundleURL: URL(fileURLWithPath: "/tmp/Readme.txt")
            ),
            "Readme"
        )
        XCTAssertEqual(
            AppIconResolver.resolvedAppName(
                localizedInfo: nil,
                info: nil,
                bundleURL: URL(fileURLWithPath: "/usr/local/bin/halo-cli")
            ),
            "halo-cli"
        )
    }

    func test_localizedAppName_syntheticLocalizedBundleAndCacheBehavior() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("HaloLocalizedAppNameTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let bundleURL = tempRoot.appendingPathComponent("RawDiskBundleName.app", isDirectory: true)
        let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        let resourcesURL = contentsURL.appendingPathComponent("Resources", isDirectory: true)
        let baseLprojURL = resourcesURL.appendingPathComponent("Base.lproj", isDirectory: true)
        let enLprojURL = resourcesURL.appendingPathComponent("en.lproj", isDirectory: true)

        try FileManager.default.createDirectory(at: baseLprojURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: enLprojURL, withIntermediateDirectories: true)

        let infoPlist: [String: Any] = [
            "CFBundleIdentifier": "com.halo.tests.synthetic.localized.\(UUID().uuidString)",
            "CFBundleDevelopmentRegion": "en",
            "CFBundlePackageType": "APPL",
            "CFBundleDisplayName": "Unlocalized Info Display",
            "CFBundleName": "Unlocalized Info Name",
        ]
        let plistData = try PropertyListSerialization.data(
            fromPropertyList: infoPlist,
            format: .xml,
            options: 0
        )
        try plistData.write(to: contentsURL.appendingPathComponent("Info.plist"))

        let stringsContent = "\"CFBundleDisplayName\" = \"Localized Test App\";\n"
        try stringsContent.write(
            to: baseLprojURL.appendingPathComponent("InfoPlist.strings"),
            atomically: true,
            encoding: .utf8
        )
        try stringsContent.write(
            to: enLprojURL.appendingPathComponent("InfoPlist.strings"),
            atomically: true,
            encoding: .utf8
        )

        XCTAssertEqual(AppIconResolver._nameCacheCountLimit(), 256)
        XCTAssertEqual(AppIconResolver._nameCacheCountForTests(), 0)

        let first = AppIconResolver.localizedAppName(for: bundleURL)
        XCTAssertEqual(first, "Localized Test App")
        XCTAssertEqual(AppIconResolver._nameCacheCountForTests(), 1)

        // Repeat call (including non-standardized path variant) hits the same cache entry.
        let unstandardizedURL = tempRoot
            .appendingPathComponent(".", isDirectory: true)
            .appendingPathComponent("RawDiskBundleName.app", isDirectory: true)
        let second = AppIconResolver.localizedAppName(for: unstandardizedURL)
        XCTAssertEqual(second, "Localized Test App")
        XCTAssertEqual(AppIconResolver._nameCacheCountForTests(), 1)

        // Regular file with .app extension (not a bundle directory) falls back without caching.
        let fakeFileAppURL = tempRoot.appendingPathComponent("NotADirectory.app", isDirectory: false)
        try Data("stub".utf8).write(to: fakeFileAppURL)
        XCTAssertEqual(AppIconResolver.localizedAppName(for: fakeFileAppURL), "NotADirectory")
        XCTAssertEqual(AppIconResolver._nameCacheCountForTests(), 1)
    }

    func test_localizedAppName_nonexistentAndNonAppURLsFallBackCleanlyWithoutCaching() {
        let missingAppURL = URL(fileURLWithPath: "/Applications/HaloNonexistent-\(UUID().uuidString).app")
        let expectedStem = (missingAppURL.lastPathComponent as NSString).deletingPathExtension
        XCTAssertEqual(AppIconResolver.localizedAppName(for: missingAppURL), expectedStem)
        XCTAssertEqual(AppIconResolver._nameCacheCountForTests(), 0)

        let nonAppURL = URL(fileURLWithPath: "/tmp/HaloArchive.zip")
        XCTAssertEqual(AppIconResolver.localizedAppName(for: nonAppURL), "HaloArchive")
        XCTAssertEqual(AppIconResolver._nameCacheCountForTests(), 0)

        let remoteURL = URL(string: "https://example.com/RemoteTool.app")!
        XCTAssertEqual(AppIconResolver.localizedAppName(for: remoteURL), "RemoteTool")
        XCTAssertEqual(AppIconResolver._nameCacheCountForTests(), 0)
    }

    func test_localizedAppName_finderBundleResolvesAndCaches() throws {
        let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        try XCTSkipUnless(
            FileManager.default.fileExists(atPath: finderURL.path),
            "Finder.app not present at /System/Library/CoreServices/Finder.app"
        )

        let resolved = AppIconResolver.localizedAppName(for: finderURL)
        XCTAssertFalse(resolved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertEqual(AppIconResolver._nameCacheCountForTests(), 1)

        if let bundle = Bundle(url: finderURL) {
            let expected = AppIconResolver.resolvedAppName(
                localizedInfo: bundle.localizedInfoDictionary,
                info: bundle.infoDictionary,
                bundleURL: finderURL
            )
            XCTAssertEqual(resolved, expected)
        }

        // Second lookup returns the identical cached name without adding a duplicate entry.
        XCTAssertEqual(AppIconResolver.localizedAppName(for: finderURL), resolved)
        XCTAssertEqual(AppIconResolver._nameCacheCountForTests(), 1)
    }

    // MARK: - Live running-instance URL resolution

    func test_resolvedApplicationURL_prefersExistingRunningURLAndShortCircuitsWorkspaceLookup() {
        let runningURL = URL(fileURLWithPath: "/Users/test/Desktop/RelocatedApp.app")
        let workspaceOtherURL = URL(fileURLWithPath: "/Applications/OldApp.app")

        // When workspaceURL would return nil, existing runningURL wins and workspaceURL is never invoked.
        var workspaceCallsWhenNil = 0
        let resolvedWhenNil = AppIconResolver.resolvedApplicationURL(
            runningURL: runningURL,
            workspaceURL: {
                workspaceCallsWhenNil += 1
                return nil
            },
            fileExists: { $0 == runningURL.path }
        )
        XCTAssertEqual(resolvedWhenNil, runningURL)
        XCTAssertEqual(workspaceCallsWhenNil, 0, "Existing runningURL must short-circuit workspaceURL()")

        // When workspaceURL would return a different path, existing runningURL still wins and short-circuits.
        var workspaceCallsWhenDifferent = 0
        let resolvedWhenDifferent = AppIconResolver.resolvedApplicationURL(
            runningURL: runningURL,
            workspaceURL: {
                workspaceCallsWhenDifferent += 1
                return workspaceOtherURL
            },
            fileExists: { $0 == runningURL.path }
        )
        XCTAssertEqual(resolvedWhenDifferent, runningURL)
        XCTAssertEqual(workspaceCallsWhenDifferent, 0, "Existing runningURL must short-circuit workspaceURL()")
    }

    func test_resolvedApplicationURL_fallsBackToWorkspaceURLWhenRunningURLIsNilNonFileOrMissingOnDisk() {
        let workspaceURL = URL(fileURLWithPath: "/Applications/FallbackApp.app")

        // 1. runningURL is nil.
        var calls = 0
        let fromNil = AppIconResolver.resolvedApplicationURL(
            runningURL: nil,
            workspaceURL: {
                calls += 1
                return workspaceURL
            },
            fileExists: { _ in
                XCTFail("fileExists should not be called when runningURL is nil")
                return false
            }
        )
        XCTAssertEqual(fromNil, workspaceURL)
        XCTAssertEqual(calls, 1)

        // 2. runningURL is a non-file URL.
        let remoteURL = URL(string: "https://example.com/App.app")!
        let fromNonFile = AppIconResolver.resolvedApplicationURL(
            runningURL: remoteURL,
            workspaceURL: {
                calls += 1
                return workspaceURL
            },
            fileExists: { _ in
                XCTFail("fileExists should not be called for non-file URLs")
                return true
            }
        )
        XCTAssertEqual(fromNonFile, workspaceURL)
        XCTAssertEqual(calls, 2)

        // 3. runningURL is deleted on disk (fileExists == false).
        let deletedURL = URL(fileURLWithPath: "/Applications/DeletedWhileRunning.app")
        var checkedPaths: [String] = []
        let fromDeleted = AppIconResolver.resolvedApplicationURL(
            runningURL: deletedURL,
            workspaceURL: {
                calls += 1
                return workspaceURL
            },
            fileExists: { path in
                checkedPaths.append(path)
                return false
            }
        )
        XCTAssertEqual(fromDeleted, workspaceURL)
        XCTAssertEqual(calls, 3)
        XCTAssertEqual(checkedPaths, [deletedURL.path])

        // 4. Both runningURL (missing on disk) and workspaceURL (nil) return nil cleanly.
        let bothMissing = AppIconResolver.resolvedApplicationURL(
            runningURL: deletedURL,
            workspaceURL: {
                calls += 1
                return nil
            },
            fileExists: { _ in false }
        )
        XCTAssertNil(bothMissing)
        XCTAssertEqual(calls, 4)
    }

    func test_liveApplicationURL_returnsNilForEmptyAndWhitespaceBundleIDsWithoutCachingNegative() {
        for blank in ["", " ", "   \t\n  "] {
            XCTAssertNil(AppIconResolver.liveApplicationURL(for: blank))
            XCTAssertFalse(AppIconResolver._isMissingCachedForTests(blank))
        }

        // Live lookups never populate missingCache even when an app is absent.
        let probe = "com.halo.tests.liveURL.absent.\(UUID().uuidString)"
        XCTAssertNil(AppIconResolver.liveApplicationURL(for: probe))
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probe))
    }

    // MARK: - BoundedCache invalidation epochs & stale-writeback prevention

    func test_boundedCache_epochInvalidationOnRemoveValueHitAndMissAndKeyIsolation() {
        final class Box: @unchecked Sendable {
            let tag: String
            init(_ tag: String) { self.tag = tag }
        }

        let cache = AppIconResolver.BoundedCache<Box>(countLimit: 8, totalCostLimit: 0)

        // 1. Capture epochs on cold (absent) keys A and B.
        let epochA0 = cache.epoch(forKey: "a")
        let epochB0 = cache.epoch(forKey: "b")

        // Invalidating an ABSENT key ("a") must still bump its epoch without touching "b".
        cache.removeValue(forKey: "a")
        XCTAssertNotEqual(cache.epoch(forKey: "a"), epochA0)
        XCTAssertEqual(cache.epoch(forKey: "b"), epochB0)

        let staleA = Box("staleA")
        XCTAssertFalse(cache.setValue(staleA, forKey: "a", ifEpoch: epochA0))
        XCTAssertNil(cache.value(forKey: "a"))
        XCTAssertFalse(cache.setValueIfAbsent(staleA, forKey: "a", ifEpoch: epochA0))
        XCTAssertNil(cache.value(forKey: "a"))
        XCTAssertTrue(cache.getOrInsert(staleA, forKey: "a", ifEpoch: epochA0) === staleA)
        XCTAssertNil(cache.value(forKey: "a"), "stale getOrInsert must return candidate without caching it")

        // Key isolation: "b"'s earlier epoch still writes cleanly.
        let boxB = Box("b")
        XCTAssertTrue(cache.setValueIfAbsent(boxB, forKey: "b", ifEpoch: epochB0))
        XCTAssertTrue(cache.value(forKey: "b") === boxB)
        // setValueIfAbsent returns false when already present even on matching epoch.
        XCTAssertFalse(cache.setValueIfAbsent(Box("b2"), forKey: "b", ifEpoch: epochB0))
        XCTAssertTrue(cache.value(forKey: "b") === boxB)

        // 2. Capture epoch on populated key "a", then invalidate on a hit.
        let epochA1 = cache.epoch(forKey: "a")
        let initialA = Box("initialA")
        XCTAssertTrue(cache.setValue(initialA, forKey: "a", ifEpoch: epochA1))
        XCTAssertTrue(cache.value(forKey: "a") === initialA)

        cache.removeValue(forKey: "a")
        XCTAssertNil(cache.value(forKey: "a"))
        XCTAssertNotEqual(cache.epoch(forKey: "a"), epochA1)

        // Stale worker with epochA1 cannot overwrite after hit removal.
        XCTAssertFalse(cache.setValue(Box("staleAfterHit"), forKey: "a", ifEpoch: epochA1))
        XCTAssertNil(cache.value(forKey: "a"))

        // Fresh worker with updated epoch succeeds.
        let epochA2 = cache.epoch(forKey: "a")
        let freshA = Box("freshA")
        XCTAssertTrue(cache.getOrInsert(freshA, forKey: "a", ifEpoch: epochA2) === freshA)
        XCTAssertTrue(cache.value(forKey: "a") === freshA)

        // Stale getOrInsert when a fresh entry already exists returns the existing fresh value.
        let lateStaleA = Box("lateStaleA")
        XCTAssertTrue(cache.getOrInsert(lateStaleA, forKey: "a", ifEpoch: epochA1) === freshA)
        XCTAssertTrue(cache.value(forKey: "a") === freshA)
    }

    func test_boundedCache_removeAllBumpsGlobalEpochForCachedAndAbsentKeys() {
        let cache = AppIconResolver.BoundedCache<String>(countLimit: 8, totalCostLimit: 0)
        cache.setValue("v1", forKey: "cached")

        let cachedEpoch = cache.epoch(forKey: "cached")
        let absentEpoch = cache.epoch(forKey: "absent")

        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.trackedKeyEpochCount, 0)
        XCTAssertNotEqual(cache.epoch(forKey: "cached"), cachedEpoch)
        XCTAssertNotEqual(cache.epoch(forKey: "absent"), absentEpoch)

        // Stale epochs for both cached and previously absent keys are rejected.
        XCTAssertFalse(cache.setValue("stale1", forKey: "cached", ifEpoch: cachedEpoch))
        XCTAssertFalse(cache.setValueIfAbsent("stale2", forKey: "absent", ifEpoch: absentEpoch))
        XCTAssertEqual(cache.getOrInsert("stale3", forKey: "absent", ifEpoch: absentEpoch), "stale3")
        XCTAssertNil(cache.value(forKey: "cached"))
        XCTAssertNil(cache.value(forKey: "absent"))

        // Fresh epochs after removeAll succeed.
        let nextCachedEpoch = cache.epoch(forKey: "cached")
        let nextAbsentEpoch = cache.epoch(forKey: "absent")
        XCTAssertTrue(cache.setValue("fresh1", forKey: "cached", ifEpoch: nextCachedEpoch))
        XCTAssertTrue(cache.setValueIfAbsent("fresh2", forKey: "absent", ifEpoch: nextAbsentEpoch))
        XCTAssertEqual(cache.value(forKey: "cached"), "fresh1")
        XCTAssertEqual(cache.value(forKey: "absent"), "fresh2")
    }

    func test_boundedCache_maxKeyEpochsFoldsIntoGlobalEpochAndBoundsMemory() {
        let cache = AppIconResolver.BoundedCache<Int>(
            countLimit: 4,
            totalCostLimit: 0,
            maxKeyEpochs: 3
        )
        XCTAssertEqual(cache.maxKeyEpochs, 3)

        let bystanderEpoch = cache.epoch(forKey: "bystander")

        // Fill keyEpochs up to maxKeyEpochs (3 distinct keys).
        cache.removeValue(forKey: "k0")
        cache.removeValue(forKey: "k1")
        cache.removeValue(forKey: "k2")
        XCTAssertEqual(cache.trackedKeyEpochCount, 3)
        // Re-invalidating an already tracked key updates in place without folding.
        cache.removeValue(forKey: "k0")
        XCTAssertEqual(cache.trackedKeyEpochCount, 3)
        // Unrelated bystander key is still unaffected before the fold.
        XCTAssertEqual(cache.epoch(forKey: "bystander"), bystanderEpoch)

        // Invalidating a 4th distinct key folds into globalEpoch and clears keyEpochs.
        let k2EpochBeforeFold = cache.epoch(forKey: "k2")
        cache.removeValue(forKey: "k3")
        XCTAssertEqual(cache.trackedKeyEpochCount, 0)
        XCTAssertGreaterThan(cache.epoch(forKey: "bystander"), bystanderEpoch)
        XCTAssertGreaterThan(cache.epoch(forKey: "k2"), k2EpochBeforeFold)

        // Prior captured epochs are safely rejected after the fold.
        XCTAssertFalse(cache.setValue(99, forKey: "bystander", ifEpoch: bystanderEpoch))
        XCTAssertFalse(cache.setValue(22, forKey: "k2", ifEpoch: k2EpochBeforeFold))
        XCTAssertNil(cache.value(forKey: "bystander"))
        XCTAssertNil(cache.value(forKey: "k2"))

        // Fresh epoch capture after fold stores cleanly.
        let freshBystanderEpoch = cache.epoch(forKey: "bystander")
        XCTAssertTrue(cache.setValue(42, forKey: "bystander", ifEpoch: freshBystanderEpoch))
        XCTAssertEqual(cache.value(forKey: "bystander"), 42)
    }

    func test_negativeCache_inFlightMissDoesNotPoisonCacheAfterConcurrentInvalidateMissing() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let probe = "com.halo.tests.race.missing.\(UUID().uuidString)"
        let state = OSAllocatedUnfairLock(initialState: (
            now: TimeInterval(1200.0),
            calls: 0,
            resolvedURL: URL?.none
        ))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { key in
                let callNumber: Int = state.withLock { s in
                    s.calls += 1
                    return s.calls
                }
                if callNumber == 1 {
                    // Simulate app launch / install calling invalidateMissing while
                    // an earlier out-of-lock LaunchServices miss is still in flight.
                    AppIconResolver.invalidateMissing(for: key)
                    return nil
                }
                return state.withLock { $0.resolvedURL }
            }
        )

        // Stale miss must NOT populate missingCache because invalidateMissing ran mid-flight.
        XCTAssertNil(AppIconResolver.applicationURL(for: probe))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertFalse(
            AppIconResolver._isMissingCachedForTests(probe),
            "Stale miss after concurrent invalidateMissing must not poison negative cache"
        )

        // Immediate retry hits the resolver (not suppressed for 30s) and succeeds.
        state.withLock { $0.resolvedURL = finderURL }
        XCTAssertEqual(AppIconResolver.applicationURL(for: probe), finderURL)
        XCTAssertEqual(state.withLock { $0.calls }, 2)
    }

    func test_iconCgIconAndPrefetchIcon_inFlightInvalidationPreventsStaleCacheWriteback() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let state = OSAllocatedUnfairLock(initialState: (calls: 0, url: finderURL))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            urlResolver: { key in
                let url = state.withLock { s -> URL in
                    s.calls += 1
                    return s.url
                }
                // Simulate concurrent invalidateIcon while out-of-lock resolution is in flight.
                AppIconResolver.invalidateIcon(for: key)
                return url
            }
        )

        // 1. icon(for:) returns the resolved NSImage to caller, but skips caching stale result.
        let probeIcon = "com.halo.tests.race.icon.\(UUID().uuidString)"
        XCTAssertNotNil(AppIconResolver.icon(for: probeIcon))
        XCTAssertNil(
            AppIconResolver.cachedIcon(for: probeIcon),
            "icon(for:) must not write stale NSImage back into cache after concurrent invalidateIcon"
        )

        // 2. cgIcon(for:) returns the CGImage to caller, but skips caching into both cache and cgCache.
        let probeCG = "com.halo.tests.race.cgIcon.\(UUID().uuidString)"
        XCTAssertNotNil(AppIconResolver.cgIcon(for: probeCG))
        XCTAssertNil(
            AppIconResolver.cachedCGIcon(for: probeCG),
            "cgIcon(for:) must not write stale CGImage back into cgCache after concurrent invalidateIcon"
        )
        XCTAssertNil(
            AppIconResolver.cachedIcon(for: probeCG),
            "cgIcon(for:) must not write stale NSImage back into cache after concurrent invalidateIcon"
        )

        // 3. prefetchIcon(bundleID:) skips writing stale NSImage into cache.
        let probePrefetch = "com.halo.tests.race.prefetch.\(UUID().uuidString)"
        AppIconResolver.prefetchIcon(bundleID: probePrefetch)
        XCTAssertNil(
            AppIconResolver.cachedIcon(for: probePrefetch),
            "prefetchIcon must not write stale NSImage back into cache after concurrent invalidateIcon"
        )
        XCTAssertEqual(state.withLock { $0.calls }, 3)
    }

    // MARK: - Batch 275 / Wave-123: Healthy-path negative-cache epoch hygiene

    func test_boundedCache_clearPositiveEvictsAndAdvancesEpochOnlyWhenPresentOrConcurrentLoad() {
        let cache = AppIconResolver.BoundedCache<TimeInterval>(
            countLimit: 8,
            totalCostLimit: 0,
            maxKeyEpochs: 4
        )

        // Start a concurrent load for an unrelated missing key "missing".
        let missingEpoch = cache.beginLoad(forKey: "missing")
        XCTAssertEqual(cache.activeLoadCount, 1)

        // Healthy resolutions for > maxKeyEpochs distinct absent keys must NOT touch
        // keyEpochs or trigger a globalEpoch collapse.
        for i in 0..<(cache.maxKeyEpochs * 4) {
            let key = "healthy-\(i)"
            _ = cache.beginLoad(forKey: key)
            cache.clearPositive(forKey: key, activeLoadThreshold: 1)
            cache.endLoad(forKey: key)
            cache.clearPositive(forKey: key, activeLoadThreshold: 0)
        }
        XCTAssertEqual(cache.trackedKeyEpochCount, 0)
        XCTAssertEqual(cache.activeLoadCount, 1)
        XCTAssertEqual(cache.epoch(forKey: "missing"), missingEpoch)

        // Unrelated missing key still commits cleanly with its original epoch.
        XCTAssertTrue(cache.setValue(999.0, forKey: "missing", ifEpoch: missingEpoch))
        cache.endLoad(forKey: "missing")
        XCTAssertEqual(cache.activeLoadCount, 0)
        XCTAssertEqual(cache.value(forKey: "missing"), 999.0)

        // 2. When a key WAS present in missingCache (previously missing, now installed),
        // clearPositive MUST evict it and advance its epoch.
        let installedOldEpoch = cache.epoch(forKey: "missing")
        cache.clearPositive(forKey: "missing", activeLoadThreshold: 0)
        XCTAssertNil(cache.value(forKey: "missing"))
        XCTAssertGreaterThan(cache.epoch(forKey: "missing"), installedOldEpoch)
        XCTAssertFalse(cache.setValue(1000.0, forKey: "missing", ifEpoch: installedOldEpoch))

        // 3. Absent key with a concurrent active load:
        //    - Two active loads + threshold 1 -> advances epoch so stale load cannot write.
        let raceEpoch1 = cache.beginLoad(forKey: "race")
        _ = cache.beginLoad(forKey: "race")
        cache.clearPositive(forKey: "race", activeLoadThreshold: 1)
        cache.endLoad(forKey: "race")
        XCTAssertGreaterThan(cache.epoch(forKey: "race"), raceEpoch1)
        XCTAssertFalse(cache.setValue(1001.0, forKey: "race", ifEpoch: raceEpoch1))
        cache.endLoad(forKey: "race")
        XCTAssertEqual(cache.activeLoadCount, 0)

        //    - One active load + threshold 0 (e.g. explicit URL path) -> advances epoch too.
        let raceEpoch2 = cache.beginLoad(forKey: "raceExplicit")
        cache.clearPositive(forKey: "raceExplicit", activeLoadThreshold: 0)
        XCTAssertGreaterThan(cache.epoch(forKey: "raceExplicit"), raceEpoch2)
        XCTAssertFalse(cache.setValue(1002.0, forKey: "raceExplicit", ifEpoch: raceEpoch2))
        cache.endLoad(forKey: "raceExplicit")
        XCTAssertEqual(cache.activeLoadCount, 0)
    }

    func test_negativeCache_healthyResolutionsBeyondMaxKeyEpochsDoNotCollapseGlobalEpoch() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let maxEpochs = AppIconResolver._missingCacheMaxKeyEpochsForTests()
        let healthyCount = maxEpochs + 64
        let missingProbe = "com.halo.tests.healthyStorm.missing.\(UUID().uuidString)"

        let state = OSAllocatedUnfairLock(initialState: (
            now: TimeInterval(2000.0),
            missingCalls: 0,
            healthyCalls: 0
        ))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { key in
                if key == missingProbe {
                    let callNumber = state.withLock { s -> Int in
                        s.missingCalls += 1
                        return s.missingCalls
                    }
                    if callNumber == 1 {
                        // While `missingProbe` is concurrently in flight, resolve > maxKeyEpochs
                        // distinct healthy apps across applicationURL, prefetchIcon, and cgIcon.
                        for i in 0..<healthyCount {
                            let healthyKey = "com.halo.tests.healthyStorm.app.\(i)"
                            let resolved = AppIconResolver.applicationURL(for: healthyKey)
                            XCTAssertEqual(resolved, finderURL)
                        }
                        AppIconResolver.prefetchIcon(
                            bundleID: "com.halo.tests.healthyStorm.explicitPrefetch",
                            url: finderURL
                        )
                        _ = AppIconResolver.cgIcon(
                            for: "com.halo.tests.healthyStorm.explicitCG",
                            url: finderURL
                        )
                    }
                    return nil
                }
                state.withLock { $0.healthyCalls += 1 }
                return finderURL
            }
        )

        XCTAssertNil(AppIconResolver.applicationURL(for: missingProbe))
        XCTAssertEqual(state.withLock { $0.missingCalls }, 1)
        XCTAssertEqual(state.withLock { $0.healthyCalls }, healthyCount)
        XCTAssertEqual(
            AppIconResolver._missingCacheTrackedKeyEpochCountForTests(),
            0,
            "Healthy resolutions must not pollute missingCache.keyEpochs"
        )
        XCTAssertEqual(
            AppIconResolver._missingCacheActiveLoadCountForTests(),
            0,
            "All in-flight load tokens must be cleaned up"
        )
        XCTAssertTrue(
            AppIconResolver._isMissingCachedForTests(missingProbe),
            "Unrelated concurrent missing app must still commit to missingCache after >maxKeyEpochs healthy resolutions"
        )

        // Repeat lookup for missingProbe short-circuits via negative cache (no XPC storm).
        XCTAssertNil(AppIconResolver.applicationURL(for: missingProbe))
        XCTAssertEqual(state.withLock { $0.missingCalls }, 1)
    }

    func test_negativeCache_concurrentSameKeyPositiveResolutionPreventsStaleMissPoisoning() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        // Case 1: Two concurrent resolveApplicationURL calls for the SAME key where the
        // faster call resolves a valid URL before the slower call returns nil.
        let sameKeyProbe = "com.halo.tests.race.sameKey.\(UUID().uuidString)"
        let state1 = OSAllocatedUnfairLock(initialState: (now: TimeInterval(2100.0), calls: 0))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state1.withLock { $0.now } },
            urlResolver: { key in
                let callNumber = state1.withLock { s -> Int in
                    s.calls += 1
                    return s.calls
                }
                if callNumber == 1 {
                    // Concurrent resolution for the same key succeeds while call #1 is in flight.
                    let resolved = AppIconResolver.applicationURL(for: key)
                    XCTAssertEqual(resolved, finderURL)
                    // Call #1 finishes late with stale nil.
                    return nil
                }
                return finderURL
            }
        )

        XCTAssertNil(AppIconResolver.applicationURL(for: sameKeyProbe))
        XCTAssertEqual(state1.withLock { $0.calls }, 2)
        XCTAssertEqual(AppIconResolver._missingCacheActiveLoadCountForTests(), 0)
        XCTAssertFalse(
            AppIconResolver._isMissingCachedForTests(sameKeyProbe),
            "Stale nil from a slower concurrent lookup must not poison missingCache after a sibling positive resolution"
        )

        // Case 2: Explicit-URL prefetchIcon/cgIcon succeeds for the same key while an
        // applicationURL lookup is in flight and later returns nil.
        let explicitRaceProbe = "com.halo.tests.race.sameKeyExplicit.\(UUID().uuidString)"
        let state2 = OSAllocatedUnfairLock(initialState: (now: TimeInterval(2200.0), calls: 0))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state2.withLock { $0.now } },
            urlResolver: { key in
                state2.withLock { $0.calls += 1 }
                AppIconResolver.prefetchIcon(bundleID: key, url: finderURL)
                return nil
            }
        )

        XCTAssertNil(AppIconResolver.applicationURL(for: explicitRaceProbe))
        XCTAssertEqual(state2.withLock { $0.calls }, 1)
        XCTAssertEqual(AppIconResolver._missingCacheActiveLoadCountForTests(), 0)
        XCTAssertFalse(
            AppIconResolver._isMissingCachedForTests(explicitRaceProbe),
            "Stale nil must not poison missingCache after concurrent explicit-URL prefetchIcon"
        )
    }

    func test_negativeCache_clearPositiveEvictsPreviouslyMissingEntryAndAdvancesEpoch() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }

        let probe = "com.halo.tests.clearPositive.installed.\(UUID().uuidString)"
        let state = OSAllocatedUnfairLock(initialState: (
            now: TimeInterval(2300.0),
            calls: 0,
            resolvedURL: URL?.none
        ))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { _ in
                state.withLock { s in
                    s.calls += 1
                    return s.resolvedURL
                }
            }
        )

        // Populate missingCache first.
        XCTAssertNil(AppIconResolver.applicationURL(for: probe))
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probe))
        XCTAssertEqual(AppIconResolver._missingCacheTrackedKeyEpochCountForTests(), 0)

        // App installs and is warmed via explicit-URL cgIcon -> clearPositive MUST evict
        // the cached missing entry and advance its key epoch.
        XCTAssertNotNil(AppIconResolver.cgIcon(for: probe, url: finderURL))
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probe))
        XCTAssertEqual(AppIconResolver._missingCacheTrackedKeyEpochCountForTests(), 1)
        XCTAssertEqual(AppIconResolver._missingCacheActiveLoadCountForTests(), 0)

        // Subsequent applicationURL lookup retries resolver immediately instead of hitting negative cache.
        state.withLock { $0.resolvedURL = finderURL }
        XCTAssertEqual(AppIconResolver.applicationURL(for: probe), finderURL)
        XCTAssertEqual(state.withLock { $0.calls }, 2)
    }
}

