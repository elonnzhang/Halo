import AppKit
import os
import XCTest
@testable import HaloUI

final class Wave196RuntimeAndIconCaseTests: XCTestCase {
    private typealias LiveCandidate = NSWorkspaceArcRuntime.LiveRunningCandidate

    override func setUp() {
        super.setUp()
        AppIconResolver._resetCacheForTests()
    }

    override func tearDown() {
        AppIconResolver._resetCacheForTests()
        super.tearDown()
    }

    // MARK: - Bug 422-1: Pure case-insensitive running-process candidate matching

    func testMatchingRunningCandidates_exactFastPathAndCaseVariantFallback() {
        let exactRegular = LiveCandidate(
            bundleIdentifier: "com.apple.finder",
            processIdentifier: 101,
            isTerminated: false,
            activationPolicy: .regular
        )
        let otherApp = LiveCandidate(
            bundleIdentifier: "com.apple.Safari",
            processIdentifier: 102,
            isTerminated: false,
            activationPolicy: .regular
        )
        let candidates = [otherApp, exactRegular]

        // Exact-case match hits the fast path directly.
        XCTAssertEqual(
            NSWorkspaceArcRuntime.matchingRunningCandidates(
                forBundleID: "com.apple.finder",
                in: candidates
            ),
            [exactRegular]
        )

        // Case-variant and whitespace-padded queries fall back to case-insensitive matching.
        for query in [
            "com.apple.Finder",
            "COM.APPLE.FINDER",
            "  com.apple.Finder\n",
            "\tCOM.apple.Finder  ",
        ] {
            XCTAssertEqual(
                NSWorkspaceArcRuntime.matchingRunningCandidates(
                    forBundleID: query,
                    in: candidates
                ),
                [exactRegular],
                "Expected query \(query.debugDescription) to match \(exactRegular)"
            )
        }

        // Terminated / prohibited exact-case entries do not block falling back to a live case-variant.
        let terminatedExact = LiveCandidate(
            bundleIdentifier: "com.apple.Finder",
            processIdentifier: 201,
            isTerminated: true,
            activationPolicy: .regular
        )
        let prohibitedExact = LiveCandidate(
            bundleIdentifier: "com.apple.Finder",
            processIdentifier: 202,
            isTerminated: false,
            activationPolicy: .prohibited
        )
        let liveVariant = LiveCandidate(
            bundleIdentifier: "com.apple.finder",
            processIdentifier: 203,
            isTerminated: false,
            activationPolicy: .regular
        )
        let fallbackMatches = NSWorkspaceArcRuntime.matchingRunningCandidates(
            forBundleID: "com.apple.Finder",
            in: [terminatedExact, prohibitedExact, liveVariant]
        )
        XCTAssertTrue(fallbackMatches.contains(liveVariant))
        XCTAssertEqual(
            NSWorkspaceArcRuntime.selectLiveRunningTarget(
                forBundleID: "com.apple.Finder",
                in: [terminatedExact, prohibitedExact, liveVariant]
            ),
            liveVariant
        )
    }

    func testMatchingRunningCandidates_handlesWhitespaceBlankAndNilBundleIDs() {
        let paddedCandidate = LiveCandidate(
            bundleIdentifier: "  com.example.MixedCase \t",
            processIdentifier: 301,
            isTerminated: false,
            activationPolicy: .regular
        )
        let candidates: [LiveCandidate] = [
            LiveCandidate(bundleIdentifier: nil, processIdentifier: 300, isTerminated: false, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "", processIdentifier: 302, isTerminated: false, activationPolicy: .regular),
            LiveCandidate(bundleIdentifier: "   \n\t ", processIdentifier: 303, isTerminated: false, activationPolicy: .accessory),
            paddedCandidate,
        ]

        for blank in ["", " ", "  \t\n "] {
            XCTAssertTrue(
                NSWorkspaceArcRuntime.matchingRunningCandidates(
                    forBundleID: blank,
                    in: candidates
                ).isEmpty
            )
            XCTAssertTrue(
                NSWorkspaceArcRuntime.selectTargets(
                    forBundleID: blank,
                    in: candidates,
                    selfBundleID: "com.halo.launcher"
                ).isEmpty
            )
            XCTAssertNil(
                NSWorkspaceArcRuntime.selectLiveRunningTarget(
                    forBundleID: blank,
                    in: candidates
                )
            )
        }

        XCTAssertEqual(
            NSWorkspaceArcRuntime.matchingRunningCandidates(
                forBundleID: "\tCOM.EXAMPLE.mixedcase\n",
                in: candidates
            ),
            [paddedCandidate]
        )
    }

    func testSelectTargetsAndLiveTarget_caseInsensitivePriorityTerminationAndSelfExclusion() {
        let prohibited = LiveCandidate(
            bundleIdentifier: "com.example.suite",
            processIdentifier: 400,
            isTerminated: false,
            activationPolicy: .prohibited
        )
        let terminatedRegular = LiveCandidate(
            bundleIdentifier: "com.example.suite",
            processIdentifier: 401,
            isTerminated: true,
            activationPolicy: .regular
        )
        let zeroPID = LiveCandidate(
            bundleIdentifier: "com.example.suite",
            processIdentifier: 0,
            isTerminated: false,
            activationPolicy: .regular
        )
        let accessory = LiveCandidate(
            bundleIdentifier: "com.example.suite",
            processIdentifier: 402,
            isTerminated: false,
            activationPolicy: .accessory
        )
        let selfRegular = LiveCandidate(
            bundleIdentifier: "com.example.suite",
            processIdentifier: 403,
            isTerminated: false,
            activationPolicy: .regular
        )
        let peerRegular = LiveCandidate(
            bundleIdentifier: "com.example.suite",
            processIdentifier: 404,
            isTerminated: false,
            activationPolicy: .regular
        )
        let all = [prohibited, terminatedRegular, zeroPID, accessory, selfRegular, peerRegular]

        // .regular beats .accessory and .prohibited; terminated & invalid PID excluded.
        XCTAssertEqual(
            NSWorkspaceArcRuntime.selectLiveRunningTarget(
                forBundleID: "  COM.EXAMPLE.SUITE\n",
                in: all
            ),
            selfRegular
        )
        XCTAssertEqual(
            NSWorkspaceArcRuntime.selectTargets(
                forBundleID: "COM.EXAMPLE.SUITE",
                in: all,
                selfBundleID: "com.halo.launcher",
                selfPID: 999
            ),
            [selfRegular, peerRegular]
        )

        // selfPID exclusion removes selfRegular while preserving peerRegular.
        XCTAssertEqual(
            NSWorkspaceArcRuntime.selectTargets(
                forBundleID: "COM.EXAMPLE.SUITE",
                in: all,
                selfBundleID: nil,
                selfPID: 403
            ),
            [peerRegular]
        )

        // When no live .regular remains (e.g. only selfRegular + accessory), falls back to .accessory.
        XCTAssertEqual(
            NSWorkspaceArcRuntime.selectTargets(
                forBundleID: "COM.EXAMPLE.SUITE",
                in: [prohibited, terminatedRegular, accessory, selfRegular],
                selfBundleID: nil,
                selfPID: 403
            ),
            [accessory]
        )
        XCTAssertEqual(
            NSWorkspaceArcRuntime.selectLiveRunningTarget(
                forBundleID: "COM.EXAMPLE.SUITE",
                in: [prohibited, terminatedRegular, accessory]
            ),
            accessory
        )

        // .prohibited alone yields empty / nil.
        XCTAssertTrue(
            NSWorkspaceArcRuntime.selectTargets(
                forBundleID: "COM.EXAMPLE.SUITE",
                in: [prohibited, terminatedRegular, zeroPID],
                selfBundleID: "com.halo.launcher"
            ).isEmpty
        )
        XCTAssertNil(
            NSWorkspaceArcRuntime.selectLiveRunningTarget(
                forBundleID: "COM.EXAMPLE.SUITE",
                in: [prohibited, terminatedRegular, zeroPID]
            )
        )

        // Case-insensitive selfBundleID exclusion blocks all candidates regardless of query case.
        XCTAssertTrue(
            NSWorkspaceArcRuntime.selectTargets(
                forBundleID: "  COM.EXAMPLE.SUITE ",
                in: all,
                selfBundleID: " com.example.Suite\t",
                selfPID: 999
            ).isEmpty
        )
    }

    // MARK: - Bug 422-1: Live-host Finder case-variant verification

    func testLiveHostFinder_caseVariantsResolveSamePID() throws {
        guard let canonicalFinder = NSRunningApplication.haloLiveInstance(forBundleID: "com.apple.finder") else {
            throw XCTSkip("Finder is not running on this host")
        }
        let expectedPID = canonicalFinder.processIdentifier
        XCTAssertGreaterThan(expectedPID, 0)

        for variant in [
            "com.apple.finder",
            "com.apple.Finder",
            "COM.APPLE.FINDER",
            "  com.apple.Finder\n",
        ] {
            let live = NSRunningApplication.haloLiveInstance(forBundleID: variant)
            XCTAssertEqual(
                live?.processIdentifier,
                expectedPID,
                "haloLiveInstance failed for variant \(variant.debugDescription)"
            )

            let primary = NSWorkspaceArcRuntime.primaryArcTarget(
                forBundleID: variant,
                selfBundleID: "com.halo.launcher"
            )
            XCTAssertEqual(
                primary?.processIdentifier,
                expectedPID,
                "primaryArcTarget failed for variant \(variant.debugDescription)"
            )
        }
    }

    // MARK: - Bug 422-2: Case-insensitive AppIconResolver caches & invalidation

    func testNegativeCache_sharedAndInvalidatedAcrossCaseVariants() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }
        defer { AppIconResolver._resetCacheForTests() }

        let state = OSAllocatedUnfairLock(initialState: (
            now: TimeInterval(1000.0),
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

        let uuid = UUID().uuidString
        let mixedID = "com.halo.tests.CaseApp.\(uuid)"
        let oppositeID = "COM.HALO.TESTS.caseapp.\(uuid)"

        // First miss populates the negative cache across all case variants.
        XCTAssertNil(AppIconResolver.icon(for: mixedID))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(mixedID))
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(oppositeID))
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests("  \(oppositeID)\n"))

        // Opposite-case lookups short-circuit without calling urlResolver again.
        XCTAssertNil(AppIconResolver.icon(for: oppositeID))
        XCTAssertNil(AppIconResolver.applicationURL(for: oppositeID))
        XCTAssertNil(AppIconResolver.cgIcon(for: oppositeID))
        XCTAssertEqual(state.withLock { $0.calls }, 1)

        // Invalidating via opposite casing clears the negative cache for both casings.
        state.withLock {
            $0.resolvedURL = finderURL
            $0.now = 1005.0
        }
        AppIconResolver.invalidateMissing(for: oppositeID)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(mixedID))
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(oppositeID))

        // Next lookup retries immediately and succeeds.
        XCTAssertNotNil(AppIconResolver.icon(for: mixedID))
        XCTAssertEqual(state.withLock { $0.calls }, 2)
    }

    func testPositiveCache_sharedAndInvalidatedAcrossCaseVariants() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }
        defer { AppIconResolver._resetCacheForTests() }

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

        let uuid = UUID().uuidString
        let mixedID = "com.halo.tests.Shared.\(uuid)"
        let upperID = "COM.HALO.TESTS.SHARED.\(uuid)"
        let paddedLowerID = "  com.halo.tests.shared.\(uuid.lowercased())\n"

        // Warm NSImage cache via prefetchIcon with mixed casing.
        AppIconResolver.prefetchIcon(bundleID: mixedID)
        XCTAssertEqual(state.withLock { $0.calls }, 1)

        let cachedMixed = try XCTUnwrap(AppIconResolver.cachedIcon(for: mixedID))
        let cachedUpper = try XCTUnwrap(AppIconResolver.cachedIcon(for: upperID))
        let cachedPadded = try XCTUnwrap(AppIconResolver.cachedIcon(for: paddedLowerID))
        XCTAssertTrue(cachedMixed === cachedUpper, "NSImage cache must share identity across case variants")
        XCTAssertTrue(cachedMixed === cachedPadded)
        XCTAssertTrue(AppIconResolver.icon(for: upperID) === cachedMixed)
        XCTAssertEqual(state.withLock { $0.calls }, 1, "Case-variant icon hit must not re-invoke urlResolver")

        // Warm cgCache via cgIcon with mixed casing, then verify opposite-case hit and NSImage preservation.
        let cgMixed = try XCTUnwrap(AppIconResolver.cgIcon(for: mixedID))
        XCTAssertEqual(state.withLock { $0.calls }, 2)
        let cgUpper = try XCTUnwrap(AppIconResolver.cachedCGIcon(for: upperID))
        XCTAssertEqual(cgMixed.width, cgUpper.width)
        XCTAssertEqual(cgMixed.height, cgUpper.height)
        XCTAssertNotNil(AppIconResolver.cgIcon(for: upperID))
        XCTAssertEqual(state.withLock { $0.calls }, 2, "Case-variant cgIcon hit must not re-invoke urlResolver")
        XCTAssertTrue(AppIconResolver.cachedIcon(for: upperID) === cachedMixed)

        // invalidateIcon with opposite casing evicts both cache and cgCache for all case variants.
        AppIconResolver.invalidateIcon(for: upperID)
        XCTAssertNil(AppIconResolver.cachedIcon(for: mixedID))
        XCTAssertNil(AppIconResolver.cachedIcon(for: upperID))
        XCTAssertNil(AppIconResolver.cachedCGIcon(for: mixedID))
        XCTAssertNil(AppIconResolver.cachedCGIcon(for: upperID))

        // invalidateIcon with opposite casing also clears missingCache.
        let missingState = OSAllocatedUnfairLock(initialState: (now: TimeInterval(1500.0), calls: 0))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { missingState.withLock { $0.now } },
            urlResolver: { _ in
                missingState.withLock { $0.calls += 1 }
                return nil
            }
        )
        let missingMixed = "com.halo.tests.InvalidateAll.\(uuid)"
        let missingUpper = "COM.HALO.TESTS.INVALIDATEALL.\(uuid)"
        XCTAssertNil(AppIconResolver.applicationURL(for: missingMixed))
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(missingMixed))
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(missingUpper))

        AppIconResolver.invalidateIcon(for: missingUpper)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(missingMixed))
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(missingUpper))
    }

    func testExplicitURLPositiveResolutionWithOppositeCaseClearsNegativeEntryWithoutResolverCall() throws {
        guard let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") else {
            throw XCTSkip("Finder bundle not resolvable in this environment")
        }
        defer { AppIconResolver._resetCacheForTests() }

        let state = OSAllocatedUnfairLock(initialState: (now: TimeInterval(1800.0), calls: 0))
        AppIconResolver._setNegativeCacheForTests(
            ttl: 30.0,
            clock: { state.withLock { $0.now } },
            urlResolver: { _ in
                state.withLock { $0.calls += 1 }
                return nil
            }
        )

        // 1. prefetchIcon with explicit URL and opposite casing clears negative entry with 0 extra resolver calls.
        let uuid1 = UUID().uuidString
        let probePrefetch = "com.halo.tests.ExplicitPrefetch.\(uuid1)"
        let probePrefetchOpposite = "COM.HALO.TESTS.explicitprefetch.\(uuid1)"
        XCTAssertNil(AppIconResolver.icon(for: probePrefetch))
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probePrefetch))

        AppIconResolver.prefetchIcon(bundleID: probePrefetchOpposite, url: finderURL)
        XCTAssertEqual(state.withLock { $0.calls }, 1)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probePrefetch))
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probePrefetchOpposite))
        XCTAssertNotNil(AppIconResolver.cachedIcon(for: probePrefetch))

        // 2. cgIcon with explicit URL and opposite casing clears negative entry with 0 extra resolver calls.
        let uuid2 = UUID().uuidString
        let probeCG = "com.halo.tests.ExplicitCG.\(uuid2)"
        let probeCGOpposite = "COM.HALO.TESTS.explicitcg.\(uuid2)"
        XCTAssertNil(AppIconResolver.cgIcon(for: probeCG))
        XCTAssertEqual(state.withLock { $0.calls }, 2)
        XCTAssertTrue(AppIconResolver._isMissingCachedForTests(probeCG))

        XCTAssertNotNil(AppIconResolver.cgIcon(for: probeCGOpposite, url: finderURL))
        XCTAssertEqual(state.withLock { $0.calls }, 2)
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probeCG))
        XCTAssertFalse(AppIconResolver._isMissingCachedForTests(probeCGOpposite))
        XCTAssertNotNil(AppIconResolver.cachedCGIcon(for: probeCG))
        XCTAssertNotNil(AppIconResolver.cachedIcon(for: probeCG))
    }

    func testURLResolverReceivesCallersTrimmedCasing() {
        defer { AppIconResolver._resetCacheForTests() }

        let received = OSAllocatedUnfairLock(initialState: [String]())
        AppIconResolver._setNegativeCacheForTests(
            ttl: 0.0,
            urlResolver: { id in
                received.withLock { $0.append(id) }
                return nil
            }
        )

        let uuid = UUID().uuidString
        let trimmed1 = "Com.Halo.Tests.CasePreserve.\(uuid)"
        let trimmed2 = "COM.halo.tests.OtherCase.\(uuid)"

        XCTAssertNil(AppIconResolver.applicationURL(for: "  \(trimmed1)\n"))
        XCTAssertNil(AppIconResolver.icon(for: "\t\(trimmed2)  "))

        XCTAssertEqual(received.withLock { $0 }, [trimmed1, trimmed2])
    }
}
