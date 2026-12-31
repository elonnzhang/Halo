import XCTest
import HaloCore
@testable import HaloUI

final class Wave193Batch416RuntimeAndMistTests: XCTestCase {
    // MARK: - SoftMistPalette.resolve Sanitization

    func test_softMistPalette_nonFiniteHuePreservesFullThreeLobeSeparation() {
        for nonFiniteHue in [Double.nan, .infinity, -.infinity] {
            var source = IdentityColor(lightness: 0.66, chroma: 0.18, hue: 120.0)
            source.hue = nonFiniteHue

            let palette = SoftMistPalette.resolve(
                identityColor: source,
                isHovering: true,
                surface: .wheel,
                isDark: true
            )

            XCTAssertFalse(palette.isNeutralIdle)
            XCTAssertEqual(palette.primary.color.hue, 0.0, accuracy: 1e-9)
            XCTAssertEqual(palette.secondary.color.hue, 24.0, accuracy: 1e-9)
            XCTAssertEqual(palette.tertiary.color.hue, 338.0, accuracy: 1e-9)
            XCTAssertEqual(
                IdentityColor.hueDistance(palette.primary.color.hue, palette.secondary.color.hue),
                24.0,
                accuracy: 1e-9
            )
            XCTAssertEqual(
                IdentityColor.hueDistance(palette.primary.color.hue, palette.tertiary.color.hue),
                22.0,
                accuracy: 1e-9
            )
            XCTAssertTrue(palette.primary.color.lightness.isFinite)
            XCTAssertTrue(palette.primary.color.chroma.isFinite)
        }
    }

    func test_softMistPalette_nonFiniteOrNegativeChromaFallsBackToNeutralMist() {
        let legitimateNeutral = IdentityColor(lightness: 0.65, chroma: 0.0, hue: 0.0)
        let neutralIdentityPalette = SoftMistPalette.resolve(
            identityColor: legitimateNeutral,
            isHovering: true,
            surface: .wheel,
            isDark: true
        )

        for badChroma in [Double.infinity, -.infinity, .nan, -0.2] {
            var source = IdentityColor(lightness: 0.65, chroma: 0.18, hue: 135.0)
            source.chroma = badChroma

            let palette = SoftMistPalette.resolve(
                identityColor: source,
                isHovering: true,
                surface: .wheel,
                isDark: true
            )

            XCTAssertFalse(palette.isNeutralIdle)
            XCTAssertEqual(palette.primary.color.hue, SoftMistPalette.neutralMistHue, accuracy: 1e-9)
            XCTAssertEqual(palette.primary.color.chroma, SoftMistPalette.neutralMistChroma, accuracy: 1e-9)
            XCTAssertEqual(
                palette.secondary.color.hue,
                IdentityColor.wrapHue(SoftMistPalette.neutralMistHue + SoftMistPalette.secondaryHueShift),
                accuracy: 1e-9
            )
            XCTAssertEqual(
                palette.tertiary.color.hue,
                IdentityColor.wrapHue(SoftMistPalette.neutralMistHue + SoftMistPalette.tertiaryHueShift),
                accuracy: 1e-9
            )
            // Keeps the identity opacity tier identical to a legitimate neutral identity color.
            XCTAssertEqual(palette.primary.opacity, neutralIdentityPalette.primary.opacity, accuracy: 1e-12)
            XCTAssertEqual(palette.secondary.opacity, neutralIdentityPalette.secondary.opacity, accuracy: 1e-12)
            XCTAssertEqual(palette.tertiary.opacity, neutralIdentityPalette.tertiary.opacity, accuracy: 1e-12)
        }
    }

    func test_softMistPalette_validChromaticAndNilIdentityRegressions() {
        let valid = IdentityColor(lightness: 0.64, chroma: 0.18, hue: 145.0)
        let chromatic = SoftMistPalette.resolve(
            identityColor: valid,
            isHovering: true,
            surface: .wheel,
            isDark: true
        )
        XCTAssertFalse(chromatic.isNeutralIdle)
        XCTAssertEqual(chromatic.primary.color.hue, 145.0, accuracy: 1e-9)
        XCTAssertEqual(chromatic.secondary.color.hue, 169.0, accuracy: 1e-9)
        XCTAssertEqual(chromatic.tertiary.color.hue, 123.0, accuracy: 1e-9)
        XCTAssertEqual(chromatic.primary.color.chroma, 0.18, accuracy: 1e-9)
        XCTAssertEqual(chromatic.primary.opacity, 0.26, accuracy: 1e-12)

        let neutralIdentity = SoftMistPalette.resolve(
            identityColor: IdentityColor(lightness: 0.65, chroma: 0.0, hue: 0.0),
            isHovering: true,
            surface: .wheel,
            isDark: true
        )
        let nilIdle = SoftMistPalette.resolve(
            identityColor: nil,
            isHovering: true,
            surface: .wheel,
            isDark: true
        )

        XCTAssertFalse(neutralIdentity.isNeutralIdle)
        XCTAssertEqual(neutralIdentity.primary.opacity, 0.26, accuracy: 1e-12)

        XCTAssertTrue(nilIdle.isNeutralIdle)
        XCTAssertEqual(nilIdle.primary.color.hue, SoftMistPalette.neutralMistHue, accuracy: 1e-9)
        XCTAssertEqual(nilIdle.primary.color.chroma, SoftMistPalette.neutralMistChroma, accuracy: 1e-9)
        XCTAssertEqual(nilIdle.primary.opacity, 0.10, accuracy: 1e-12)
        XCTAssertGreaterThan(neutralIdentity.primary.opacity, nilIdle.primary.opacity)
    }

    // MARK: - NSWorkspaceRuntime.launchBundleURL & Blank Short-Circuit

    func test_launchBundleURL_blankAndWhitespaceShortCircuitWithoutWorkspaceCall() {
        for blank in ["", "   ", "\t", "\n", " \t\r\n "] {
            var invocations = 0
            let url = NSWorkspaceRuntime.launchBundleURL(for: blank) { _ in
                invocations += 1
                return URL(fileURLWithPath: "/Applications/ShouldNotBeCalled.app")
            }
            XCTAssertNil(url, "Expected nil for blank input \(blank.debugDescription)")
            XCTAssertEqual(invocations, 0, "Workspace lookup must not run for blank input \(blank.debugDescription)")
        }
    }

    func test_launchBundleURL_trimsValidBundleIDAndForwardsToWorkspaceLookup() {
        let expectedURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        var receivedBundleIDs: [String] = []

        let resolved = NSWorkspaceRuntime.launchBundleURL(for: "  \tcom.apple.Finder\n  ") { id in
            receivedBundleIDs.append(id)
            return expectedURL
        }

        XCTAssertEqual(resolved, expectedURL)
        XCTAssertEqual(receivedBundleIDs, ["com.apple.Finder"])
    }

    func test_launchBundleURL_passesThroughUnpaddedBundleIDAndPropagatesNilLookup() {
        let expectedURL = URL(fileURLWithPath: "/Applications/Safari.app")
        var seen: [String] = []

        let hit = NSWorkspaceRuntime.launchBundleURL(for: "com.apple.Safari") { id in
            seen.append(id)
            return expectedURL
        }
        XCTAssertEqual(hit, expectedURL)

        let miss = NSWorkspaceRuntime.launchBundleURL(for: " com.halo.nonexistent ") { id in
            seen.append(id)
            return nil
        }
        XCTAssertNil(miss)
        XCTAssertEqual(seen, ["com.apple.Safari", "com.halo.nonexistent"])
    }

    func test_runtimeLaunchAndLaunchAsync_shortCircuitBlankBundleIDsToFalse() async {
        let runtime = NSWorkspaceRuntime()

        XCTAssertFalse(runtime.launch(bundleID: ""))
        XCTAssertFalse(runtime.launch(bundleID: "   "))
        XCTAssertFalse(runtime.launch(bundleID: "\n\t"))

        let asyncBlank = await runtime.launchAsync(bundleID: "\n\t")
        let asyncSpaces = await runtime.launchAsync(bundleID: "   ")
        let asyncEmpty = await runtime.launchAsync(bundleID: "")
        XCTAssertFalse(asyncBlank)
        XCTAssertFalse(asyncSpaces)
        XCTAssertFalse(asyncEmpty)
    }
}
