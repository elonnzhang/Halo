import CoreGraphics
import Foundation
import XCTest
import HaloCore
@testable import HaloUI

final class StudioArtworkCacheTests: XCTestCase {
    private func makeTestImage(red: UInt8 = 128, green: UInt8 = 64, blue: UInt8 = 200) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixel: [UInt8] = [red, green, blue, 255]
        let ctx = try XCTUnwrap(
            CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        return try XCTUnwrap(ctx.makeImage())
    }

    private func makePondTheme() -> StudioTheme {
        var theme = StudioTheme()
        theme.backdrop = .pond
        theme.shape = .petal
        return theme
    }

    private func makeNightTheme() -> StudioTheme {
        var theme = StudioTheme()
        theme.backdrop = .night
        theme.shape = .leaf
        return theme
    }

    // MARK: - StudioArtwork.visuallyEquals

    func test_visuallyEquals_comparesThemeAndCGImageIdentities() throws {
        let defaultA = StudioArtwork()
        let defaultB = StudioArtwork()
        XCTAssertTrue(defaultA.visuallyEquals(defaultB))

        let pond = StudioArtwork(theme: makePondTheme())
        let night = StudioArtwork(theme: makeNightTheme())
        XCTAssertFalse(defaultA.visuallyEquals(pond))
        XCTAssertFalse(pond.visuallyEquals(night))
        XCTAssertTrue(pond.visuallyEquals(StudioArtwork(theme: makePondTheme())))

        let img1 = try makeTestImage(red: 10, green: 20, blue: 30)
        let img2 = try makeTestImage(red: 10, green: 20, blue: 30)
        let tex1 = try makeTestImage(red: 40, green: 50, blue: 60)
        let tex2 = try makeTestImage(red: 40, green: 50, blue: 60)

        let withImg1A = StudioArtwork(theme: makePondTheme(), image: img1, texture: tex1)
        let withImg1B = StudioArtwork(theme: makePondTheme(), image: img1, texture: tex1)
        let withImg2 = StudioArtwork(theme: makePondTheme(), image: img2, texture: tex1)
        let withTex2 = StudioArtwork(theme: makePondTheme(), image: img1, texture: tex2)
        let withoutImg = StudioArtwork(theme: makePondTheme(), image: nil, texture: tex1)
        let withoutTex = StudioArtwork(theme: makePondTheme(), image: img1, texture: nil)
        let swapped = StudioArtwork(theme: makePondTheme(), image: tex1, texture: img1)

        XCTAssertTrue(withImg1A.visuallyEquals(withImg1B))
        XCTAssertFalse(withImg1A.visuallyEquals(withImg2), "distinct CGImage instances must not compare equal")
        XCTAssertFalse(withImg1A.visuallyEquals(withTex2), "distinct texture CGImage instances must not compare equal")
        XCTAssertFalse(withImg1A.visuallyEquals(withoutImg))
        XCTAssertFalse(withImg1A.visuallyEquals(withoutTex))
        XCTAssertFalse(withImg1A.visuallyEquals(swapped))
    }

    // MARK: - ProfileArtworkCache

    func test_profileArtworkCache_storeOverwriteRemoveAndPrune() throws {
        var cache = ProfileArtworkCache()
        let idA = UUID()
        let idB = UUID()
        let idC = UUID()

        XCTAssertEqual(cache.count, 0)
        XCTAssertNil(cache.artwork(for: idA))

        let imgA = try makeTestImage(red: 255, green: 0, blue: 0)
        let artA = StudioArtwork(theme: makePondTheme(), image: imgA)
        let artB = StudioArtwork(theme: makeNightTheme())
        let artC = StudioArtwork()

        cache.store(artA, for: idA)
        cache.store(artB, for: idB)
        XCTAssertEqual(cache.count, 2)
        XCTAssertTrue(try XCTUnwrap(cache.artwork(for: idA)).visuallyEquals(artA))
        XCTAssertTrue(try XCTUnwrap(cache.artwork(for: idB)).visuallyEquals(artB))

        // Overwrite existing profile entry without growing count.
        let updatedA = StudioArtwork(theme: makeNightTheme(), image: imgA)
        cache.store(updatedA, for: idA)
        XCTAssertEqual(cache.count, 2)
        XCTAssertTrue(try XCTUnwrap(cache.artwork(for: idA)).visuallyEquals(updatedA))

        // Remove single entry and verify no-op removal of absent ID.
        cache.remove(for: idB)
        cache.remove(for: UUID())
        XCTAssertEqual(cache.count, 1)
        XCTAssertNil(cache.artwork(for: idB))
        XCTAssertNotNil(cache.artwork(for: idA))

        // Prune keeps only valid IDs.
        cache.store(artB, for: idB)
        cache.store(artC, for: idC)
        XCTAssertEqual(cache.count, 3)

        cache.prune(keeping: [idA, idC])
        XCTAssertEqual(cache.count, 2)
        XCTAssertNotNil(cache.artwork(for: idA))
        XCTAssertNil(cache.artwork(for: idB))
        XCTAssertNotNil(cache.artwork(for: idC))

        cache.prune(keeping: [])
        XCTAssertEqual(cache.count, 0)
        XCTAssertNil(cache.artwork(for: idA))
        XCTAssertNil(cache.artwork(for: idC))
    }

    // MARK: - ProfileArtworkTransition.resolve

    func test_profileArtworkTransition_coversAllFourOutcomes() throws {
        var cache = ProfileArtworkCache()
        let cachedID = UUID()
        let uncachedID = UUID()
        let img = try makeTestImage(red: 90, green: 140, blue: 220)
        let cachedArtwork = StudioArtwork(theme: makePondTheme(), image: img)
        cache.store(cachedArtwork, for: cachedID)

        // 1. Cache hit matching current artwork -> .keepCurrent
        switch ProfileArtworkTransition.resolve(
            for: cachedID,
            currentArtwork: cachedArtwork,
            cache: cache
        ) {
        case .keepCurrent:
            break
        default:
            XCTFail("Expected .keepCurrent when cached artwork visually equals current artwork")
        }

        // 2. Cache hit differing from current artwork (theme or CGImage identity) -> .applyCached
        let otherImg = try makeTestImage(red: 90, green: 140, blue: 220)
        let staleCurrents: [StudioArtwork] = [
            StudioArtwork(),
            StudioArtwork(theme: makeNightTheme()),
            StudioArtwork(theme: makePondTheme(), image: otherImg),
        ]
        for current in staleCurrents {
            switch ProfileArtworkTransition.resolve(
                for: cachedID,
                currentArtwork: current,
                cache: cache
            ) {
            case .applyCached(let resolved):
                XCTAssertTrue(resolved.visuallyEquals(cachedArtwork))
            default:
                XCTFail("Expected .applyCached when cached artwork differs from current artwork")
            }
        }

        // 3. Cache miss when current artwork is already default -> .loadWithoutReset
        switch ProfileArtworkTransition.resolve(
            for: uncachedID,
            currentArtwork: StudioArtwork(),
            cache: cache
        ) {
        case .loadWithoutReset:
            break
        default:
            XCTFail("Expected .loadWithoutReset on cache miss when current artwork is already default")
        }

        // 4. Cache miss when current artwork is non-default (custom theme or image) -> .resetToDefaultAndLoad
        let nonDefaultCurrents: [StudioArtwork] = [
            cachedArtwork,
            StudioArtwork(theme: makeNightTheme()),
            StudioArtwork(theme: StudioTheme(), image: img),
            StudioArtwork(theme: StudioTheme(), texture: img),
        ]
        for current in nonDefaultCurrents {
            switch ProfileArtworkTransition.resolve(
                for: uncachedID,
                currentArtwork: current,
                cache: cache
            ) {
            case .resetToDefaultAndLoad:
                break
            default:
                XCTFail("Expected .resetToDefaultAndLoad on cache miss when current artwork is non-default")
            }
        }
    }

    // MARK: - ProfileArtworkTransition.shouldResetBeforeReload

    func test_shouldResetBeforeReload_preservesSameProfileAndSkipsDefaultResets() throws {
        let profileA = UUID()
        let profileB = UUID()
        let img = try makeTestImage(red: 20, green: 180, blue: 120)
        let defaultArtwork = StudioArtwork()
        let nonDefaultArtworks: [StudioArtwork] = [
            StudioArtwork(theme: makePondTheme()),
            StudioArtwork(theme: makeNightTheme(), image: img),
            StudioArtwork(theme: StudioTheme(), image: img),
            StudioArtwork(theme: StudioTheme(), texture: img),
        ]

        // Same profile with non-default artwork -> false (avoid flash to default glass).
        for artwork in nonDefaultArtworks {
            XCTAssertFalse(
                ProfileArtworkTransition.shouldResetBeforeReload(
                    loadedProfileID: profileA,
                    targetProfileID: profileA,
                    currentArtwork: artwork
                )
            )
        }

        // Different profile or nil loadedProfileID with non-default artwork -> true.
        for artwork in nonDefaultArtworks {
            XCTAssertTrue(
                ProfileArtworkTransition.shouldResetBeforeReload(
                    loadedProfileID: profileA,
                    targetProfileID: profileB,
                    currentArtwork: artwork
                )
            )
            XCTAssertTrue(
                ProfileArtworkTransition.shouldResetBeforeReload(
                    loadedProfileID: nil,
                    targetProfileID: profileB,
                    currentArtwork: artwork
                )
            )
        }

        // Different profile or nil loadedProfileID with default StudioArtwork() -> false.
        XCTAssertFalse(
            ProfileArtworkTransition.shouldResetBeforeReload(
                loadedProfileID: profileA,
                targetProfileID: profileB,
                currentArtwork: defaultArtwork
            )
        )
        XCTAssertFalse(
            ProfileArtworkTransition.shouldResetBeforeReload(
                loadedProfileID: nil,
                targetProfileID: profileB,
                currentArtwork: defaultArtwork
            )
        )

        // Same profile with default StudioArtwork() -> false.
        XCTAssertFalse(
            ProfileArtworkTransition.shouldResetBeforeReload(
                loadedProfileID: profileA,
                targetProfileID: profileA,
                currentArtwork: defaultArtwork
            )
        )
    }
}
