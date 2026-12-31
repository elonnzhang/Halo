import XCTest
import HaloCore

final class Wave192ThemeForgeSanitizationTests: XCTestCase {
    func test_forgePreserving_sanitizesNonFiniteFieldsAcrossAllMoodsAndBackdrops() throws {
        let defaults = StudioTheme()
        let pictureID = UUID()
        let textureID = UUID()

        let backdropCases: [(StudioTheme.Backdrop, UUID?, Bool)] = [
            (.pond, nil, false),
            (.image, nil, false),
            (.image, pictureID, true),
        ]

        for nonFinite in [Double.nan, .infinity, -.infinity] {
            for (backdrop, picture, expectsImageBackdrop) in backdropCases {
                var dirty = StudioTheme()
                dirty.shape = .petal
                dirty.color = "not-a-hex"
                dirty.backgroundColor = "#ZZZZZZ"
                dirty.scale = nonFinite
                dirty.opacity = nonFinite
                dirty.curve = nonFinite
                dirty.shoulder = nonFinite
                dirty.dim = nonFinite
                dirty.backdrop = backdrop
                dirty.picture = picture
                dirty.texture = textureID
                dirty.cropX = nonFinite
                dirty.cropY = nonFinite
                dirty.clock = StudioTheme.Widget(x: nonFinite, y: nonFinite)
                dirty.clock.visible = true
                dirty.clock.scale = nonFinite
                dirty.agents = StudioTheme.Widget(x: nonFinite, y: nonFinite)
                dirty.agents.visible = true
                dirty.agents.scale = nonFinite
                dirty.waitingOnly = true
                dirty.ripple = false

                for mood in StudioForgeMood.allCases {
                    let forged = try StudioThemeForge.forge(
                        hueDegrees: 145,
                        mood: mood,
                        preserving: dirty
                    ).validated()

                    XCTAssertEqual(forged.shape, .petal)
                    XCTAssertEqual(forged.scale, defaults.scale)
                    XCTAssertEqual(forged.curve, defaults.curve)
                    XCTAssertEqual(forged.shoulder, defaults.shoulder)
                    XCTAssertEqual(forged.cropX, defaults.cropX)
                    XCTAssertEqual(forged.cropY, defaults.cropY)
                    XCTAssertEqual(forged.texture, textureID)
                    XCTAssertEqual(forged.picture, picture)
                    XCTAssertEqual(forged.waitingOnly, true)
                    XCTAssertEqual(forged.ripple, false)

                    XCTAssertTrue(forged.clock.visible)
                    XCTAssertEqual(forged.clock.x, defaults.clock.x)
                    XCTAssertEqual(forged.clock.y, defaults.clock.y)
                    XCTAssertEqual(forged.clock.scale, defaults.clock.scale)

                    XCTAssertTrue(forged.agents.visible)
                    XCTAssertEqual(forged.agents.x, defaults.agents.x)
                    XCTAssertEqual(forged.agents.y, defaults.agents.y)
                    XCTAssertEqual(forged.agents.scale, defaults.agents.scale)

                    if expectsImageBackdrop {
                        XCTAssertEqual(forged.backdrop, .image)
                    } else {
                        XCTAssertNotEqual(forged.backdrop, .image)
                    }
                }
            }
        }
    }

    func test_forgePreserving_clampsOutOfRangeFiniteFieldsAcrossAllMoods() throws {
        var low = StudioTheme()
        low.shape = .leaf
        low.backdrop = .image
        low.picture = UUID()
        low.scale = -2.0
        low.opacity = -0.5
        low.curve = -1.0
        low.shoulder = -0.25
        low.dim = -3.0
        low.cropX = -0.5
        low.cropY = -10.0
        low.clock = StudioTheme.Widget(x: -0.4, y: -0.2)
        low.clock.scale = 0.1
        low.agents = StudioTheme.Widget(x: -1.0, y: -2.0)
        low.agents.scale = -0.5

        var high = StudioTheme()
        high.shape = .bubble
        high.backdrop = .image
        high.picture = nil
        high.scale = 5.0
        high.opacity = 9.0
        high.curve = 2.5
        high.shoulder = 4.0
        high.dim = 2.0
        high.cropX = 1.5
        high.cropY = 9.0
        high.clock = StudioTheme.Widget(x: 1.5, y: 2.0)
        high.clock.scale = 8.0
        high.agents = StudioTheme.Widget(x: 3.0, y: 4.0)
        high.agents.scale = 3.2

        for mood in StudioForgeMood.allCases {
            let forgedLow = try StudioThemeForge.forge(hueDegrees: 42, mood: mood, preserving: low).validated()
            XCTAssertEqual(forgedLow.backdrop, .image)
            XCTAssertEqual(forgedLow.scale, 0.75)
            XCTAssertEqual(forgedLow.curve, 0.0)
            XCTAssertEqual(forgedLow.shoulder, 0.0)
            XCTAssertEqual(forgedLow.cropX, 0.0)
            XCTAssertEqual(forgedLow.cropY, 0.0)
            XCTAssertEqual(forgedLow.clock.x, 0.0)
            XCTAssertEqual(forgedLow.clock.y, 0.0)
            XCTAssertEqual(forgedLow.clock.scale, 0.6)
            XCTAssertEqual(forgedLow.agents.x, 0.0)
            XCTAssertEqual(forgedLow.agents.y, 0.0)
            XCTAssertEqual(forgedLow.agents.scale, 0.6)

            let forgedHigh = try StudioThemeForge.forge(hueDegrees: 222, mood: mood, preserving: high).validated()
            XCTAssertNotEqual(forgedHigh.backdrop, .image)
            XCTAssertEqual(forgedHigh.scale, 1.25)
            XCTAssertEqual(forgedHigh.curve, 1.0)
            XCTAssertEqual(forgedHigh.shoulder, 1.0)
            XCTAssertEqual(forgedHigh.cropX, 1.0)
            XCTAssertEqual(forgedHigh.cropY, 1.0)
            XCTAssertEqual(forgedHigh.clock.x, 1.0)
            XCTAssertEqual(forgedHigh.clock.y, 1.0)
            XCTAssertEqual(forgedHigh.clock.scale, 1.6)
            XCTAssertEqual(forgedHigh.agents.x, 1.0)
            XCTAssertEqual(forgedHigh.agents.y, 1.0)
            XCTAssertEqual(forgedHigh.agents.scale, 1.6)
        }
    }

    func test_forgePreserving_sanitizesDirtyPetalsKeysValuesDuplicatesAndDefaults() throws {
        var dirty = StudioTheme()

        var badColorOnly = StudioTheme.Petal()
        badColorOnly.color = "not-hex"
        dirty.petals["com.example.badColorOnly"] = badColorOnly

        var badColorWithMount = StudioTheme.Petal()
        badColorWithMount.color = "#12345"
        badColorWithMount.length = 0.2
        badColorWithMount.iconScale = 5.0
        badColorWithMount.mount = .tile
        dirty.petals["  com.example.padded  "] = badColorWithMount

        var nonFinitePetal = StudioTheme.Petal()
        nonFinitePetal.color = "#AA33CC"
        nonFinitePetal.length = .nan
        nonFinitePetal.iconScale = .infinity
        nonFinitePetal.mount = .drop
        dirty.petals["com.example.nonFinite"] = nonFinitePetal

        // Case-variant duplicates: canonical key must win deterministically.
        var upperSafari = StudioTheme.Petal()
        upperSafari.color = "#112233"
        upperSafari.length = 2.0
        var lowerSafari = StudioTheme.Petal()
        lowerSafari.color = "#445566"
        lowerSafari.mount = .tile
        var paddedSafari = StudioTheme.Petal()
        paddedSafari.color = "#778899"
        dirty.petals["com.apple.Safari"] = upperSafari
        dirty.petals["com.apple.safari"] = lowerSafari
        dirty.petals[" COM.APPLE.SAFARI "] = paddedSafari

        // Default entry, blank keys, and oversized (> 255 UTF-8 byte) keys must be dropped.
        dirty.petals["com.example.default"] = StudioTheme.Petal()
        dirty.petals[""] = upperSafari
        dirty.petals["   \t\n  "] = upperSafari
        dirty.petals[String(repeating: "a", count: 256)] = upperSafari
        dirty.petals[String(repeating: "中", count: 86)] = upperSafari // 258 UTF-8 bytes

        for mood in StudioForgeMood.allCases {
            let forged = try StudioThemeForge.forge(hueDegrees: 80, mood: mood, preserving: dirty).validated()

            XCTAssertEqual(
                Set(forged.petals.keys),
                ["com.apple.Safari", "com.example.nonFinite", "com.example.padded"]
            )

            let padded = try XCTUnwrap(forged.petals["com.example.padded"])
            XCTAssertNil(padded.color)
            XCTAssertEqual(padded.length, 0.84)
            XCTAssertEqual(padded.iconScale, 1.10)
            XCTAssertEqual(padded.mount, .tile)

            let nonFinite = try XCTUnwrap(forged.petals["com.example.nonFinite"])
            XCTAssertEqual(nonFinite.color, "#AA33CC")
            XCTAssertEqual(nonFinite.length, 1.0)
            XCTAssertEqual(nonFinite.iconScale, 1.0)
            XCTAssertEqual(nonFinite.mount, .drop)

            let safari = try XCTUnwrap(forged.petals["com.apple.Safari"])
            XCTAssertEqual(safari.color, "#112233")
            XCTAssertEqual(safari.length, 1.02)
            XCTAssertEqual(safari.iconScale, 1.0)
        }
    }

    func test_forgePreserving_capsPetalsDeterministicallyAt512InSortedKeyOrder() throws {
        var dirty = StudioTheme()
        var customPetal = StudioTheme.Petal()
        customPetal.mount = .drop

        var expectedKeys: [String] = []
        for idx in 0..<560 {
            let key = String(format: "com.example.app%04d", idx)
            expectedKeys.append(key)
            // Mix padded and canonical keys across the range to verify final cap
            // sorts by normalized key order rather than raw/hash order.
            let rawKey = idx % 17 == 0 ? "  \(key)  " : key
            dirty.petals[rawKey] = customPetal
        }
        // Add invalid/default entries that must not consume the 512 quota.
        dirty.petals["   "] = customPetal
        dirty.petals[String(repeating: "x", count: 260)] = customPetal
        dirty.petals["com.example.app0000.default"] = StudioTheme.Petal()

        let expectedKept = Set(expectedKeys.sorted().prefix(512))

        for mood in StudioForgeMood.allCases {
            let forged = try StudioThemeForge.forge(hueDegrees: 310, mood: mood, preserving: dirty).validated()
            XCTAssertEqual(forged.petals.count, 512)
            XCTAssertEqual(Set(forged.petals.keys), expectedKept)
            XCTAssertEqual(
                forged,
                StudioThemeForge.forge(hueDegrees: 310, mood: mood, preserving: dirty),
                "petal capping must be deterministic"
            )
        }
    }

    func test_forgePreserving_retainsValidExistingFieldsBitForBit() throws {
        var existing = StudioTheme()
        existing.shape = .glass
        existing.scale = 0.75
        existing.curve = 0.0
        existing.shoulder = 1.0
        existing.texture = UUID()
        existing.backdrop = .image
        existing.picture = UUID()
        existing.cropX = 0.125
        existing.cropY = 0.875
        existing.clock = StudioTheme.Widget(x: 0.0, y: 1.0)
        existing.clock.visible = true
        existing.clock.scale = 0.6
        existing.agents = StudioTheme.Widget(x: 1.0, y: 0.0)
        existing.agents.visible = false
        existing.agents.scale = 1.6
        existing.waitingOnly = true
        existing.ripple = false

        var p1 = StudioTheme.Petal()
        p1.color = "#A1B2C3"
        p1.length = 0.84
        p1.iconScale = 0.74
        p1.mount = .drop
        var p2 = StudioTheme.Petal()
        p2.color = "#00FF88"
        p2.length = 1.02
        p2.iconScale = 1.10
        p2.mount = .tile
        existing.petals = [
            "com.example.one": p1,
            "com.example.two": p2,
        ]

        _ = try existing.validated()

        for mood in StudioForgeMood.allCases {
            let forged = try StudioThemeForge.forge(hueDegrees: 195, mood: mood, preserving: existing).validated()
            XCTAssertEqual(forged.shape, existing.shape)
            XCTAssertEqual(forged.scale.bitPattern, existing.scale.bitPattern)
            XCTAssertEqual(forged.curve.bitPattern, existing.curve.bitPattern)
            XCTAssertEqual(forged.shoulder.bitPattern, existing.shoulder.bitPattern)
            XCTAssertEqual(forged.texture, existing.texture)
            XCTAssertEqual(forged.backdrop, .image)
            XCTAssertEqual(forged.picture, existing.picture)
            XCTAssertEqual(forged.cropX.bitPattern, existing.cropX.bitPattern)
            XCTAssertEqual(forged.cropY.bitPattern, existing.cropY.bitPattern)
            XCTAssertEqual(forged.clock, existing.clock)
            XCTAssertEqual(forged.agents, existing.agents)
            XCTAssertEqual(forged.waitingOnly, existing.waitingOnly)
            XCTAssertEqual(forged.ripple, existing.ripple)
            XCTAssertEqual(forged.petals, existing.petals)
        }
    }
}
