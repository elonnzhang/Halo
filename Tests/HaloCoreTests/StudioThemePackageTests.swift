import Darwin
import Foundation
import XCTest
import HaloCore

final class StudioThemePackageTests: XCTestCase {
    // MARK: - Helpers

    private func makeRichTheme(picture: UUID? = UUID(), texture: UUID? = UUID()) -> StudioTheme {
        var theme = StudioTheme()
        theme.shape = .leaf
        theme.color = "#4A90E2"
        theme.scale = 1.08
        theme.opacity = 0.88
        theme.curve = 0.62
        theme.shoulder = 0.71
        theme.backdrop = picture != nil ? .image : .pond
        theme.backgroundColor = "#1C2E40"
        theme.dim = 0.35
        theme.picture = picture
        theme.texture = texture
        theme.cropX = 0.25
        theme.cropY = 0.75
        theme.clock = StudioTheme.Widget(x: 0.12, y: 0.18)
        theme.clock.visible = true
        theme.clock.scale = 1.2
        theme.agents = StudioTheme.Widget(x: 0.85, y: 0.22)
        theme.agents.visible = true
        theme.agents.scale = 0.9
        theme.waitingOnly = true
        theme.ripple = false

        var safariPetal = StudioTheme.Petal()
        safariPetal.color = "#EFC154"
        safariPetal.length = 0.96
        safariPetal.iconScale = 1.04
        safariPetal.mount = .drop
        theme.petals["com.apple.Safari"] = safariPetal

        var notesPetal = StudioTheme.Petal()
        notesPetal.color = "#50C878"
        notesPetal.length = 0.90
        notesPetal.iconScale = 0.85
        notesPetal.mount = .tile
        theme.petals["com.apple.Notes"] = notesPetal

        var hiddenPetal = StudioTheme.Petal()
        hiddenPetal.color = "#FF6B6B"
        theme.petals["org.example.Unmapped"] = hiddenPetal

        return theme
    }

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap(object as? [String: Any])
    }

    private func mutateJSON(_ data: Data, mutate: (inout [String: Any]) -> Void) throws -> Data {
        var root = try jsonObject(data)
        mutate(&root)
        return try JSONSerialization.data(withJSONObject: root)
    }

    private func assertThrowsStudioError(
        _ expected: StudioError,
        _ expression: @autoclosure () throws -> some Any,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), message, file: file, line: line) { error in
            XCTAssertEqual(error as? StudioError, expected, message, file: file, line: line)
        }
    }

    // MARK: - Saved Theme Persistence Envelope

    func testSavedThemeEncodeDecodeRoundTripPreservesAssetsAndUsesSortedKeys() throws {
        let picID = UUID()
        let texID = UUID()
        let original = makeRichTheme(picture: picID, texture: texID)

        let data = try StudioThemePackage.encodeSavedTheme(original)
        let jsonString = try XCTUnwrap(String(data: data, encoding: .utf8))

        // Top-level keys are sorted: "theme" precedes "version", and "images" is absent.
        let themeRange = try XCTUnwrap(jsonString.range(of: "\"theme\""))
        let versionRange = try XCTUnwrap(jsonString.range(of: "\"version\":1"))
        XCTAssertLessThan(themeRange.lowerBound, versionRange.lowerBound)
        XCTAssertFalse(jsonString.contains("\"images\""))
        XCTAssertTrue(jsonString.contains(picID.uuidString))
        XCTAssertTrue(jsonString.contains(texID.uuidString))

        let decoded = try StudioThemePackage.decodeSavedTheme(data)
        XCTAssertEqual(decoded, original)
    }

    func testEncodeSavedThemeRejectsInvalidTheme() {
        var missingPicture = StudioTheme()
        missingPicture.backdrop = .image
        missingPicture.picture = nil
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.encodeSavedTheme(missingPicture))

        var badColor = StudioTheme()
        badColor.color = "not-a-color"
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.encodeSavedTheme(badColor))
    }

    func testDecodeSavedThemeRejectsImagesKeyAndOutOfRangeValues() throws {
        let validData = try StudioThemePackage.encodeSavedTheme(StudioTheme())

        let withImages = try mutateJSON(validData) { root in
            root["images"] = ["picture": Data([1, 2, 3]).base64EncodedString()]
        }
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(withImages))

        let outOfRangeScale = try mutateJSON(validData) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            theme["scale"] = 2.5
            root["theme"] = theme
        }
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(outOfRangeScale))

        let imageBackdropWithoutPicture = try mutateJSON(validData) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            theme["backdrop"] = "image"
            root["theme"] = theme
        }
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(imageBackdropWithoutPicture))
    }

    // MARK: - Export & Import Round-Trips

    func testStyleOnlyExportImportAnonymizesRemapsDowngradesBackdropAndIgnoresOutOfRangeSlots() throws {
        let picID = UUID()
        let texID = UUID()
        let sourceTheme = makeRichTheme(picture: picID, texture: texID)
        let sourceApps: [String?] = [nil, "com.apple.Safari", "", "com.apple.Notes"]

        // Even if base64 strings are passed, includeImages: false omits images and downgrades .image -> .gradient.
        let exported = try StudioThemePackage.encodeExportPackage(
            theme: sourceTheme,
            apps: sourceApps,
            pictureBase64: Data("fake-pic".utf8).base64EncodedString(),
            textureBase64: Data("fake-tex".utf8).base64EncodedString(),
            includeImages: false
        )

        let rawJSON = try XCTUnwrap(String(data: exported, encoding: .utf8))
        // No bundle IDs or internal asset UUIDs leak into the exported package.
        XCTAssertFalse(rawJSON.contains("com.apple.Safari"))
        XCTAssertFalse(rawJSON.contains("com.apple.Notes"))
        XCTAssertFalse(rawJSON.contains("org.example.Unmapped"))
        XCTAssertFalse(rawJSON.contains(picID.uuidString))
        XCTAssertFalse(rawJSON.contains(texID.uuidString))
        XCTAssertFalse(rawJSON.contains("\"images\""))

        let root = try jsonObject(exported)
        let exportedTheme = try XCTUnwrap(root["theme"] as? [String: Any])
        XCTAssertNil(exportedTheme["picture"])
        XCTAssertNil(exportedTheme["texture"])
        XCTAssertEqual(exportedTheme["backdrop"] as? String, "gradient")
        let exportedPetals = try XCTUnwrap(exportedTheme["petals"] as? [String: Any])
        XCTAssertEqual(Set(exportedPetals.keys), ["slot-1", "slot-3"])

        // Add an out-of-range slot-99 petal to verify it is silently dropped during import.
        let withExtraSlot = try mutateJSON(exported) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            var petals = theme["petals"] as? [String: Any] ?? [:]
            petals["slot-99"] = ["color": "#ABCDEF", "length": 1.0, "iconScale": 1.0, "mount": "none"]
            theme["petals"] = petals
            root["theme"] = theme
        }

        let targetApps: [String?] = ["org.target.Zero", "org.target.Browser", nil, "org.target.Editor"]
        let parsed = try StudioThemePackage.parseImportPackage(withExtraSlot, apps: targetApps)
        XCTAssertTrue(parsed.rawImages.isEmpty)
        XCTAssertNil(parsed.theme.picture)
        XCTAssertNil(parsed.theme.texture)
        XCTAssertEqual(parsed.theme.backdrop, .gradient)
        XCTAssertEqual(Set(parsed.theme.petals.keys), ["org.target.Browser", "org.target.Editor"])
        XCTAssertEqual(parsed.theme.petals["org.target.Browser"], sourceTheme.petals["com.apple.Safari"])
        XCTAssertEqual(parsed.theme.petals["org.target.Editor"], sourceTheme.petals["com.apple.Notes"])

        let finalized = try StudioThemePackage.finalizeImportedTheme(parsed.theme, pictureID: nil, textureID: nil)
        XCTAssertEqual(finalized.shape, sourceTheme.shape)
        XCTAssertEqual(finalized.color, sourceTheme.color)
        XCTAssertEqual(finalized.backdrop, .gradient)
        XCTAssertEqual(finalized.clock, sourceTheme.clock)
        XCTAssertEqual(finalized.agents, sourceTheme.agents)
        XCTAssertEqual(finalized.waitingOnly, sourceTheme.waitingOnly)
        XCTAssertEqual(finalized.ripple, sourceTheme.ripple)
        XCTAssertEqual(finalized.petals, parsed.theme.petals)
    }

    func testImportDropsPetalsMappedToNilOrEmptyLocalSlots() throws {
        var theme = StudioTheme()
        var petal = StudioTheme.Petal()
        petal.color = "#112233"
        theme.petals["com.source.A"] = petal
        theme.petals["com.source.B"] = petal

        let exported = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: ["com.source.A", "com.source.B"],
            includeImages: false
        )

        let parsed = try StudioThemePackage.parseImportPackage(exported, apps: [nil, ""])
        XCTAssertTrue(parsed.theme.petals.isEmpty)
    }

    func testWithImagesExportImportStripsUUIDsDecodesPayloadsAndFinalizes() throws {
        let originalPicID = UUID()
        let originalTexID = UUID()
        let sourceTheme = makeRichTheme(picture: originalPicID, texture: originalTexID)
        let picBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02])
        let texBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x03, 0x04])

        let exported = try StudioThemePackage.encodeExportPackage(
            theme: sourceTheme,
            apps: ["com.apple.Safari"],
            pictureBase64: picBytes.base64EncodedString(),
            textureBase64: texBytes.base64EncodedString(),
            includeImages: true
        )

        let rawJSON = try XCTUnwrap(String(data: exported, encoding: .utf8))
        XCTAssertFalse(rawJSON.contains(originalPicID.uuidString))
        XCTAssertFalse(rawJSON.contains(originalTexID.uuidString))

        let root = try jsonObject(exported)
        let exportedTheme = try XCTUnwrap(root["theme"] as? [String: Any])
        XCTAssertNil(exportedTheme["picture"])
        XCTAssertNil(exportedTheme["texture"])
        XCTAssertEqual(exportedTheme["backdrop"] as? String, "image")

        let parsed = try StudioThemePackage.parseImportPackage(exported, apps: ["com.target.Browser"])
        XCTAssertNil(parsed.theme.picture)
        XCTAssertNil(parsed.theme.texture)
        XCTAssertEqual(parsed.theme.backdrop, .image)
        XCTAssertEqual(parsed.rawImages, ["picture": picBytes, "texture": texBytes])

        // Finalizing an .image backdrop without a pictureID must fail validation.
        assertThrowsStudioError(
            .invalidTheme,
            try StudioThemePackage.finalizeImportedTheme(parsed.theme, pictureID: nil, textureID: nil)
        )

        let newPicID = UUID()
        let newTexID = UUID()
        let finalized = try StudioThemePackage.finalizeImportedTheme(
            parsed.theme,
            pictureID: newPicID,
            textureID: newTexID
        )
        XCTAssertEqual(finalized.picture, newPicID)
        XCTAssertEqual(finalized.texture, newTexID)
        XCTAssertEqual(finalized.backdrop, .image)
        XCTAssertEqual(finalized.petals["com.target.Browser"], sourceTheme.petals["com.apple.Safari"])
    }

    func testIncludeImagesTrueWithoutPayloadsOmitsImagesKey() throws {
        var theme = StudioTheme()
        theme.backdrop = .pond

        let exported = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: [],
            pictureBase64: nil,
            textureBase64: nil,
            includeImages: true
        )

        let root = try jsonObject(exported)
        XCTAssertNil(root["images"])
        let parsed = try StudioThemePackage.parseImportPackage(exported, apps: [])
        XCTAssertTrue(parsed.rawImages.isEmpty)
    }

    // MARK: - Unknown Keys & Structural Validation

    func testRejectsUnknownRootThemeWidgetPetalAndImageKeys() throws {
        let saved = try StudioThemePackage.encodeSavedTheme(makeRichTheme(picture: nil, texture: nil))
        let pkg = try StudioThemePackage.encodeExportPackage(
            theme: makeRichTheme(picture: nil, texture: nil),
            apps: ["com.apple.Safari"],
            includeImages: false
        )

        // Unknown root key
        let badRootSaved = try mutateJSON(saved) { $0["extra"] = 1 }
        let badRootPkg = try mutateJSON(pkg) { $0["extra"] = 1 }
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(badRootSaved))
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(badRootPkg, apps: []))

        // Unknown theme key
        let badThemeSaved = try mutateJSON(saved) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            theme["injected"] = "evil"
            root["theme"] = theme
        }
        let badThemePkg = try mutateJSON(pkg) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            theme["injected"] = "evil"
            root["theme"] = theme
        }
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(badThemeSaved))
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(badThemePkg, apps: []))

        // Unknown widget keys (clock and agents)
        for widgetKey in ["clock", "agents"] {
            let badWidgetSaved = try mutateJSON(saved) { root in
                var theme = root["theme"] as? [String: Any] ?? [:]
                var widget = theme[widgetKey] as? [String: Any] ?? [:]
                widget["command"] = "/bin/sh"
                theme[widgetKey] = widget
                root["theme"] = theme
            }
            let badWidgetPkg = try mutateJSON(pkg) { root in
                var theme = root["theme"] as? [String: Any] ?? [:]
                var widget = theme[widgetKey] as? [String: Any] ?? [:]
                widget["command"] = "/bin/sh"
                theme[widgetKey] = widget
                root["theme"] = theme
            }
            assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(badWidgetSaved), widgetKey)
            assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(badWidgetPkg, apps: []), widgetKey)
        }

        // Unknown petal key
        let badPetalSaved = try mutateJSON(saved) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            var petals = theme["petals"] as? [String: Any] ?? [:]
            var petal = petals["com.apple.Safari"] as? [String: Any] ?? [:]
            petal["extra"] = true
            petals["com.apple.Safari"] = petal
            theme["petals"] = petals
            root["theme"] = theme
        }
        let badPetalPkg = try mutateJSON(pkg) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            var petals = theme["petals"] as? [String: Any] ?? [:]
            var petal = petals["slot-0"] as? [String: Any] ?? [:]
            petal["extra"] = true
            petals["slot-0"] = petal
            theme["petals"] = petals
            root["theme"] = theme
        }
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(badPetalSaved))
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(badPetalPkg, apps: ["com.target.App"]))

        // Unknown image key
        let badImageKeyPkg = try mutateJSON(pkg) { root in
            root["images"] = ["thumbnail": Data([1, 2, 3]).base64EncodedString()]
        }
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(badImageKeyPkg, apps: []))

        // Non-dictionary images value
        let nullImagesPkg = try mutateJSON(pkg) { root in
            root["images"] = NSNull()
        }
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(nullImagesPkg, apps: []))

        // Missing or non-dictionary theme
        let missingThemePkg = Data(#"{"version":1}"#.utf8)
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(missingThemePkg))
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(missingThemePkg, apps: []))

        // Non-object root JSON
        let arrayRoot = Data(#"[1,2,3]"#.utf8)
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(arrayRoot))
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(arrayRoot, apps: []))
    }

    // MARK: - Version Validation

    func testRejectsInvalidVersionsIncludingBooleansFloatsAndMissing() throws {
        let baseTheme = try XCTUnwrap(
            jsonObject(try StudioThemePackage.encodeSavedTheme(StudioTheme()))["theme"]
        )
        let themeJSON = try XCTUnwrap(
            String(data: try JSONSerialization.data(withJSONObject: baseTheme), encoding: .utf8)
        )

        let badEnvelopes: [(label: String, json: String)] = [
            ("version 2", #"{"version":2,"theme":\#(themeJSON)}"#),
            ("version 0", #"{"version":0,"theme":\#(themeJSON)}"#),
            ("version -1", #"{"version":-1,"theme":\#(themeJSON)}"#),
            ("version 1.5", #"{"version":1.5,"theme":\#(themeJSON)}"#),
            ("version true", #"{"version":true,"theme":\#(themeJSON)}"#),
            ("version false", #"{"version":false,"theme":\#(themeJSON)}"#),
            ("version string", #"{"version":"1","theme":\#(themeJSON)}"#),
            ("version null", #"{"version":null,"theme":\#(themeJSON)}"#),
            ("missing version", #"{"theme":\#(themeJSON)}"#),
        ]

        for (label, json) in badEnvelopes {
            let data = Data(json.utf8)
            assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(data), "saved: \(label)")
            assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(data, apps: []), "pkg: \(label)")
        }
    }

    // MARK: - Asset Reference Smuggling & Base64 Errors

    func testImportRejectsSmuggledAssetUUIDsInsideThemeObject() throws {
        let pkg = try StudioThemePackage.encodeExportPackage(
            theme: StudioTheme(),
            apps: [],
            includeImages: false
        )

        for key in ["picture", "texture"] {
            let smuggledUUID = try mutateJSON(pkg) { root in
                var theme = root["theme"] as? [String: Any] ?? [:]
                theme[key] = UUID().uuidString
                root["theme"] = theme
            }
            assertThrowsStudioError(
                .invalidTheme,
                try StudioThemePackage.parseImportPackage(smuggledUUID, apps: []),
                "smuggled \(key) UUID"
            )

            let smuggledNull = try mutateJSON(pkg) { root in
                var theme = root["theme"] as? [String: Any] ?? [:]
                theme[key] = NSNull()
                root["theme"] = theme
            }
            assertThrowsStudioError(
                .invalidTheme,
                try StudioThemePackage.parseImportPackage(smuggledNull, apps: []),
                "smuggled \(key) null"
            )
        }
    }

    func testImportRejectsInvalidBase64ImagesWithInvalidImageError() throws {
        let pkg = try StudioThemePackage.encodeExportPackage(
            theme: StudioTheme(),
            apps: [],
            includeImages: false
        )

        let badBase64 = try mutateJSON(pkg) { root in
            root["images"] = ["picture": "!!!not-valid-base64!!!"]
        }
        assertThrowsStudioError(.invalidImage, try StudioThemePackage.parseImportPackage(badBase64, apps: []))

        let nonStringPayload = try mutateJSON(pkg) { root in
            root["images"] = ["texture": 12345]
        }
        assertThrowsStudioError(.invalidImage, try StudioThemePackage.parseImportPackage(nonStringPayload, apps: []))
    }

    // MARK: - Slot Key Validation

    func testImportRejectsMalformedSlotKeys() throws {
        let pkg = try StudioThemePackage.encodeExportPackage(
            theme: StudioTheme(),
            apps: [],
            includeImages: false
        )

        let badKeys = [
            "slot-",
            "slot-01",
            "slot-00",
            "slot--1",
            "slot-abc",
            "com.apple.Safari",
            "slot-\u{0660}",
            "SLOT-0",
        ]

        for badKey in badKeys {
            let mutated = try mutateJSON(pkg) { root in
                var theme = root["theme"] as? [String: Any] ?? [:]
                theme["petals"] = [
                    badKey: ["color": "#FFFFFF", "length": 1.0, "iconScale": 1.0, "mount": "none"]
                ]
                root["theme"] = theme
            }
            assertThrowsStudioError(
                .invalidTheme,
                try StudioThemePackage.parseImportPackage(mutated, apps: ["com.target.App"]),
                badKey
            )
        }
    }

    func testParseSlotIndexEdgeCases() {
        XCTAssertEqual(StudioThemePackage.parseSlotIndex("slot-0"), 0)
        XCTAssertEqual(StudioThemePackage.parseSlotIndex("slot-1"), 1)
        XCTAssertEqual(StudioThemePackage.parseSlotIndex("slot-12"), 12)
        XCTAssertEqual(StudioThemePackage.parseSlotIndex("slot-100"), 100)

        let invalidKeys = [
            "",
            "slot",
            "slot-",
            "slot-00",
            "slot-01",
            "slot-007",
            "slot--1",
            "slot-+1",
            "slot-abc",
            "slot-1a",
            "slot- 1",
            "slot-1 ",
            "SLOT-0",
            "com.apple.Safari",
            "slot-\u{0660}", // Arabic-Indic digit zero
            "slot-\u{0661}", // Arabic-Indic digit one
            "slot-\u{FF11}", // Fullwidth digit one
            "slot-99999999999999999999999999",
        ]
        for key in invalidKeys {
            XCTAssertNil(StudioThemePackage.parseSlotIndex(key), "Expected nil for \(key)")
        }
    }

    // MARK: - Size Bounds

    func testRejectsEmptyAndOversizedData() {
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(Data()))
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(Data(), apps: []))

        let oversizedSaved = Data(repeating: 0x20, count: StudioThemePackage.maxStoredThemeBytes + 1)
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.decodeSavedTheme(oversizedSaved))

        let oversizedPackage = Data(repeating: 0x20, count: StudioThemePackage.maxPackageBytes + 1)
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(oversizedPackage, apps: []))
    }

    func testRejectsEmptyBase64ImageMissingPicturePayloadAndNonDictionaryPetals() throws {
        // Empty base64 string must be rejected by HaloCore parser directly.
        let basePkg = try StudioThemePackage.encodeExportPackage(
            theme: StudioTheme(),
            apps: [],
            includeImages: false
        )
        let emptyImagePkg = try mutateJSON(basePkg) { root in
            root["images"] = ["picture": ""]
        }
        assertThrowsStudioError(.invalidImage, try StudioThemePackage.parseImportPackage(emptyImagePkg, apps: []))

        // Image backdrop with includeImages == true requires pictureBase64.
        var imageTheme = StudioTheme()
        imageTheme.backdrop = .image
        imageTheme.picture = UUID()
        assertThrowsStudioError(
            .missingAsset,
            try StudioThemePackage.encodeExportPackage(
                theme: imageTheme,
                apps: [],
                pictureBase64: nil,
                includeImages: true
            )
        )

        // Non-dictionary petal value must be rejected.
        let badPetalValuePkg = try mutateJSON(basePkg) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            theme["petals"] = ["slot-0": "not-a-dict"]
            root["theme"] = theme
        }
        assertThrowsStudioError(.invalidTheme, try StudioThemePackage.parseImportPackage(badPetalValuePkg, apps: ["com.a"]))

        // Duplicate target bundleID in local apps resolves deterministically by ascending slot index.
        var multiSlotTheme = StudioTheme()
        var petalA = StudioTheme.Petal()
        petalA.color = "#112233"
        var petalB = StudioTheme.Petal()
        petalB.color = "#445566"
        multiSlotTheme.petals["com.source.A"] = petalA
        multiSlotTheme.petals["com.source.B"] = petalB
        let multiPkg = try StudioThemePackage.encodeExportPackage(
            theme: multiSlotTheme,
            apps: ["com.source.A", "com.source.B"],
            includeImages: false
        )
        let parsed = try StudioThemePackage.parseImportPackage(multiPkg, apps: ["com.target.Dup", "com.target.Dup"])
        XCTAssertEqual(parsed.theme.petals["com.target.Dup"]?.color, "#445566")
    }

    func testImportRejectsInvalidPetalHiddenInOutOfRangeOrNilSlot() throws {
        let basePkg = try StudioThemePackage.encodeExportPackage(
            theme: StudioTheme(),
            apps: [],
            includeImages: false
        )

        let invalidPetals: [(label: String, payload: [String: Any])] = [
            ("invalid color", ["color": "not-a-color", "length": 1.0, "iconScale": 1.0, "mount": "none"]),
            ("out-of-range length", ["color": "#ABCDEF", "length": 1.5, "iconScale": 1.0, "mount": "none"]),
            ("out-of-range iconScale", ["color": "#ABCDEF", "length": 1.0, "iconScale": 0.5, "mount": "none"]),
        ]

        for (label, payload) in invalidPetals {
            let outOfRangePkg = try mutateJSON(basePkg) { root in
                var theme = root["theme"] as? [String: Any] ?? [:]
                theme["petals"] = ["slot-99": payload]
                root["theme"] = theme
            }
            assertThrowsStudioError(
                .invalidTheme,
                try StudioThemePackage.parseImportPackage(outOfRangePkg, apps: ["com.target.OnlyOne"]),
                "out-of-range slot-99 (\(label))"
            )

            let nilSlotPkg = try mutateJSON(basePkg) { root in
                var theme = root["theme"] as? [String: Any] ?? [:]
                theme["petals"] = ["slot-0": payload]
                root["theme"] = theme
            }
            assertThrowsStudioError(
                .invalidTheme,
                try StudioThemePackage.parseImportPackage(nilSlotPkg, apps: [nil]),
                "nil slot-0 (\(label))"
            )
        }
    }

    func testImportRejectsMoreThan512PetalsBeforeRemapping() throws {
        let basePkg = try StudioThemePackage.encodeExportPackage(
            theme: StudioTheme(),
            apps: [],
            includeImages: false
        )

        let validPetal: [String: Any] = ["color": "#112233", "length": 1.0, "iconScale": 1.0, "mount": "none"]

        let maxAllowedPkg = try mutateJSON(basePkg) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            var petals: [String: Any] = [:]
            for idx in 0..<512 {
                petals["slot-\(idx)"] = validPetal
            }
            theme["petals"] = petals
            root["theme"] = theme
        }
        let parsedMax = try StudioThemePackage.parseImportPackage(maxAllowedPkg, apps: ["com.target.App"])
        XCTAssertEqual(parsedMax.theme.petals.count, 1)

        let oversizedPkg = try mutateJSON(basePkg) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            var petals: [String: Any] = [:]
            for idx in 0..<513 {
                petals["slot-\(idx)"] = validPetal
            }
            theme["petals"] = petals
            root["theme"] = theme
        }
        assertThrowsStudioError(
            .invalidTheme,
            try StudioThemePackage.parseImportPackage(oversizedPkg, apps: ["com.target.App"])
        )
    }

    func testExportRejectsEmptyBase64StringsWhenIncludeImagesIsTrue() throws {
        var pondTheme = StudioTheme()
        pondTheme.backdrop = .pond

        // On non-.image backdrops, pictureBase64 is ignored (even if empty) so
        // unused background photo payloads can neither leak nor fail export.
        let pondExport = try StudioThemePackage.encodeExportPackage(
            theme: pondTheme,
            apps: [],
            pictureBase64: "",
            textureBase64: nil,
            includeImages: true
        )
        let pondRoot = try jsonObject(pondExport)
        XCTAssertNil(pondRoot["images"])

        assertThrowsStudioError(
            .invalidImage,
            try StudioThemePackage.encodeExportPackage(
                theme: pondTheme,
                apps: [],
                pictureBase64: nil,
                textureBase64: "",
                includeImages: true
            ),
            "empty textureBase64"
        )

        var imageTheme = StudioTheme()
        imageTheme.backdrop = .image
        imageTheme.picture = UUID()
        let validB64 = Data([1, 2, 3]).base64EncodedString()

        assertThrowsStudioError(
            .invalidImage,
            try StudioThemePackage.encodeExportPackage(
                theme: imageTheme,
                apps: [],
                pictureBase64: "",
                textureBase64: validB64,
                includeImages: true
            ),
            "empty pictureBase64 on .image backdrop"
        )

        assertThrowsStudioError(
            .invalidImage,
            try StudioThemePackage.encodeExportPackage(
                theme: imageTheme,
                apps: [],
                pictureBase64: validB64,
                textureBase64: "",
                includeImages: true
            ),
            "empty textureBase64 on .image backdrop"
        )

        assertThrowsStudioError(
            .missingAsset,
            try StudioThemePackage.encodeExportPackage(
                theme: imageTheme,
                apps: [],
                pictureBase64: nil,
                textureBase64: nil,
                includeImages: true
            ),
            "nil pictureBase64 on .image backdrop still throws .missingAsset"
        )
    }

    func testExportAndImportTrimBundleIDsAndSkipBlankSlots() throws {
        var theme = StudioTheme()
        var petal = StudioTheme.Petal()
        petal.color = "#4A90E2"
        theme.petals["com.apple.Safari"] = petal

        let exported = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: ["   ", "  com.apple.Safari\n", "\t"],
            includeImages: false
        )

        let root = try jsonObject(exported)
        let exportedTheme = try XCTUnwrap(root["theme"] as? [String: Any])
        let exportedPetals = try XCTUnwrap(exportedTheme["petals"] as? [String: Any])
        XCTAssertEqual(Set(exportedPetals.keys), ["slot-1"])

        let parsed = try StudioThemePackage.parseImportPackage(
            exported,
            apps: ["   ", "  com.target.Browser  "]
        )
        XCTAssertEqual(parsed.theme.petals.keys.sorted(), ["com.target.Browser"])
        XCTAssertEqual(parsed.theme.petals["com.target.Browser"], petal)

        let finalized = try StudioThemePackage.finalizeImportedTheme(parsed.theme, pictureID: nil, textureID: nil)
        XCTAssertEqual(finalized.petals["com.target.Browser"], petal)

        // Blank local slot drops the petal instead of creating an invalid blank key.
        let blankSlotParsed = try StudioThemePackage.parseImportPackage(
            exported,
            apps: [nil, "   \n\t "]
        )
        XCTAssertTrue(blankSlotParsed.theme.petals.isEmpty)
        XCTAssertNoThrow(try StudioThemePackage.finalizeImportedTheme(blankSlotParsed.theme, pictureID: nil, textureID: nil))
    }

    // MARK: - Wave-34: Non-image backdrop never leaks or requires hidden picture

    func testExportNonImageBackdropWithLingeringPictureOmitsPictureAndPreservesTexture() throws {
        let unusedPictureID = UUID()
        let textureID = UUID()
        var theme = StudioTheme()
        theme.backdrop = .pond
        theme.picture = unusedPictureID
        theme.texture = textureID

        let secretPicBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02, 0x03])
        let texBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x04, 0x05, 0x06])

        // Even if a caller passes pictureBase64 alongside a non-.image backdrop,
        // the hidden photo is never embedded while custom texture is preserved.
        let exportedWithPassedPic = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: [],
            pictureBase64: secretPicBytes.base64EncodedString(),
            textureBase64: texBytes.base64EncodedString(),
            includeImages: true
        )
        let rawWithPassedPic = try XCTUnwrap(String(data: exportedWithPassedPic, encoding: .utf8))
        XCTAssertFalse(rawWithPassedPic.contains(unusedPictureID.uuidString))
        XCTAssertFalse(rawWithPassedPic.contains(secretPicBytes.base64EncodedString()))
        let parsedWithPassedPic = try StudioThemePackage.parseImportPackage(exportedWithPassedPic, apps: [])
        XCTAssertEqual(parsedWithPassedPic.theme.backdrop, .pond)
        XCTAssertNil(parsedWithPassedPic.theme.picture)
        XCTAssertEqual(parsedWithPassedPic.rawImages, ["texture": texBytes])

        // When pictureBase64 is nil (e.g. lingering picture asset missing on disk),
        // export succeeds cleanly without throwing .missingAsset and still embeds texture.
        let exportedWithoutPic = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: [],
            pictureBase64: nil,
            textureBase64: texBytes.base64EncodedString(),
            includeImages: true
        )
        let parsedWithoutPic = try StudioThemePackage.parseImportPackage(exportedWithoutPic, apps: [])
        XCTAssertEqual(parsedWithoutPic.theme.backdrop, .pond)
        XCTAssertNil(parsedWithoutPic.theme.picture)
        XCTAssertEqual(parsedWithoutPic.rawImages, ["texture": texBytes])

        // Without texture either, the images dictionary is omitted entirely.
        theme.texture = nil
        let exportedNoAssets = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: [],
            pictureBase64: nil,
            textureBase64: nil,
            includeImages: true
        )
        let noAssetsRoot = try jsonObject(exportedNoAssets)
        XCTAssertNil(noAssetsRoot["images"])
    }

    func testExportImageBackdropWithIncludeImagesStillEmbedsPictureNormally() throws {
        let picID = UUID()
        let texID = UUID()
        var theme = StudioTheme()
        theme.backdrop = .image
        theme.picture = picID
        theme.texture = texID

        let picBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x10, 0x20, 0x30])
        let texBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x40, 0x50, 0x60])

        let exported = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: [],
            pictureBase64: picBytes.base64EncodedString(),
            textureBase64: texBytes.base64EncodedString(),
            includeImages: true
        )
        let parsed = try StudioThemePackage.parseImportPackage(exported, apps: [])
        XCTAssertEqual(parsed.theme.backdrop, .image)
        XCTAssertEqual(parsed.rawImages, ["picture": picBytes, "texture": texBytes])
    }

    func testExportAndImportStripDefaultPetalsWhilePreservingCustomPetals() throws {
        var theme = StudioTheme()
        var custom = StudioTheme.Petal()
        custom.color = "#EFC154"
        custom.mount = .drop
        theme.petals["com.apple.Safari"] = custom
        theme.petals["com.apple.Notes"] = StudioTheme.Petal() // all-default entry

        let exported = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: ["com.apple.Safari", "com.apple.Notes"],
            includeImages: false
        )
        let root = try jsonObject(exported)
        let exportedTheme = try XCTUnwrap(root["theme"] as? [String: Any])
        let exportedPetals = try XCTUnwrap(exportedTheme["petals"] as? [String: Any])
        XCTAssertEqual(Set(exportedPetals.keys), ["slot-0"])

        // Simulate an older .halotheme file that still contains a pure default petal at slot-1.
        let legacyWithDefaultPetal = try mutateJSON(exported) { root in
            var themeObj = root["theme"] as? [String: Any] ?? [:]
            var petalsObj = themeObj["petals"] as? [String: Any] ?? [:]
            petalsObj["slot-1"] = ["length": 1.0, "iconScale": 1.0, "mount": "none"]
            themeObj["petals"] = petalsObj
            root["theme"] = themeObj
        }

        let parsed = try StudioThemePackage.parseImportPackage(
            legacyWithDefaultPetal,
            apps: ["org.target.Browser", "org.target.Notes"]
        )
        XCTAssertEqual(Set(parsed.theme.petals.keys), ["org.target.Browser"])
        XCTAssertEqual(parsed.theme.petals["org.target.Browser"], custom)
        XCTAssertNil(parsed.theme.petals["org.target.Notes"])
    }

    // MARK: - Pre-Decode Theme Validation, Image Cap & Required Picture

    func testImportValidatesThemeFieldsBeforeDecodingImages() throws {
        let basePkg = try StudioThemePackage.encodeExportPackage(
            theme: StudioTheme(),
            apps: [],
            includeImages: false
        )

        // Pair each invalid theme mutation with corrupt Base64 in `images`.
        // Because theme validation must run BEFORE image decoding, each case
        // must fail with `.invalidTheme` rather than `.invalidImage`.
        let mutations: [(label: String, mutate: (inout [String: Any]) -> Void)] = [
            ("bad wheel color", { $0["color"] = "not-hex" }),
            ("bad backgroundColor", { $0["backgroundColor"] = "#12345" }),
            ("out-of-range scale", { $0["scale"] = 2.0 }),
            ("out-of-range opacity", { $0["opacity"] = 0.05 }),
            ("out-of-range curve", { $0["curve"] = 1.5 }),
            ("out-of-range shoulder", { $0["shoulder"] = -0.1 }),
            ("out-of-range dim", { $0["dim"] = 0.95 }),
            ("out-of-range cropX", { $0["cropX"] = 1.2 }),
            ("out-of-range cropY", { $0["cropY"] = -0.2 }),
            ("invalid clock widget", {
                var w = $0["clock"] as? [String: Any] ?? [:]
                w["x"] = 1.5
                $0["clock"] = w
            }),
            ("invalid agents widget", {
                var w = $0["agents"] as? [String: Any] ?? [:]
                w["scale"] = 3.0
                $0["agents"] = w
            }),
            ("malformed slot key", {
                $0["petals"] = ["bad-slot": ["color": "#ABCDEF", "length": 1.0, "iconScale": 1.0, "mount": "none"]]
            }),
        ]

        for (label, mutateTheme) in mutations {
            let pkg = try mutateJSON(basePkg) { root in
                var theme = root["theme"] as? [String: Any] ?? [:]
                mutateTheme(&theme)
                root["theme"] = theme
                root["images"] = ["texture": "!!!corrupt-base64!!!"]
            }
            assertThrowsStudioError(
                .invalidTheme,
                try StudioThemePackage.parseImportPackage(pkg, apps: []),
                "expected .invalidTheme before image decode for \(label)"
            )
        }
    }

    func testImportRejectsImageBackdropMissingPicturePayload() throws {
        let basePkg = try StudioThemePackage.encodeExportPackage(
            theme: StudioTheme(),
            apps: [],
            includeImages: false
        )

        // backdrop == .image with no "images" key at all.
        let missingImagesKey = try mutateJSON(basePkg) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            theme["backdrop"] = "image"
            root["theme"] = theme
            root.removeValue(forKey: "images")
        }
        assertThrowsStudioError(
            .invalidTheme,
            try StudioThemePackage.parseImportPackage(missingImagesKey, apps: []),
            "image backdrop without images map"
        )

        // backdrop == .image with only "texture" present in "images".
        let textureOnly = try mutateJSON(basePkg) { root in
            var theme = root["theme"] as? [String: Any] ?? [:]
            theme["backdrop"] = "image"
            root["theme"] = theme
            root["images"] = ["texture": Data([1, 2, 3]).base64EncodedString()]
        }
        assertThrowsStudioError(
            .invalidTheme,
            try StudioThemePackage.parseImportPackage(textureOnly, apps: []),
            "image backdrop with texture only"
        )
    }

    func testImportRejectsImageExceedingMaxImageBytes() throws {
        let basePkg = try StudioThemePackage.encodeExportPackage(
            theme: StudioTheme(),
            apps: [],
            includeImages: false
        )

        // Exact boundary + 1 byte (20 MiB + 1) must fail with .invalidImage.
        let oversizedRaw = Data(repeating: 0xAB, count: StudioThemePackage.maxImageBytes + 1)
        let oversizedPkg = try mutateJSON(basePkg) { root in
            root["images"] = ["texture": oversizedRaw.base64EncodedString()]
        }
        XCTAssertLessThanOrEqual(oversizedPkg.count, StudioThemePackage.maxPackageBytes)
        assertThrowsStudioError(
            .invalidImage,
            try StudioThemePackage.parseImportPackage(oversizedPkg, apps: []),
            "decoded image exceeding maxImageBytes"
        )

        // Absurdly large string (still under maxPackageBytes) fails pre-decode guard with .invalidImage.
        let hugeBase64 = String(repeating: "A", count: 32 * 1024 * 1024)
        let hugePkg = try mutateJSON(basePkg) { root in
            root["images"] = ["texture": hugeBase64]
        }
        XCTAssertLessThanOrEqual(hugePkg.count, StudioThemePackage.maxPackageBytes)
        assertThrowsStudioError(
            .invalidImage,
            try StudioThemePackage.parseImportPackage(hugePkg, apps: []),
            "absurdly large base64 string rejected pre-decode"
        )
    }

    // MARK: - Batch 207 / Wave-89: Ignore extraneous picture on non-.image imports

    func testImportNonImageBackdropStripsExtraneousPictureWhileStillValidatingBase64AndKeepingTexture() throws {
        let picBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02, 0x03, 0x04])
        let texBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x05, 0x06, 0x07, 0x08])

        for backdrop in StudioTheme.Backdrop.allCases where backdrop != .image {
            var theme = StudioTheme()
            theme.backdrop = backdrop
            let basePkg = try StudioThemePackage.encodeExportPackage(
                theme: theme,
                apps: [],
                includeImages: false
            )

            // Valid extraneous "picture" alongside "texture": strips "picture", keeps "texture".
            let withPictureAndTexture = try mutateJSON(basePkg) { root in
                root["images"] = [
                    "picture": picBytes.base64EncodedString(),
                    "texture": texBytes.base64EncodedString(),
                ]
            }
            let parsedWithTex = try StudioThemePackage.parseImportPackage(withPictureAndTexture, apps: [])
            XCTAssertEqual(parsedWithTex.theme.backdrop, backdrop)
            XCTAssertNil(parsedWithTex.theme.picture)
            XCTAssertEqual(parsedWithTex.rawImages, ["texture": texBytes], "backdrop \(backdrop.rawValue)")

            // Valid extraneous "picture" alone: rawImages becomes empty.
            let withPictureOnly = try mutateJSON(basePkg) { root in
                root["images"] = ["picture": picBytes.base64EncodedString()]
            }
            let parsedPicOnly = try StudioThemePackage.parseImportPackage(withPictureOnly, apps: [])
            XCTAssertTrue(parsedPicOnly.rawImages.isEmpty, "backdrop \(backdrop.rawValue)")

            // Malformed or empty "picture" Base64 still fails validation with .invalidImage.
            let badPic = try mutateJSON(basePkg) { root in
                root["images"] = ["picture": "!!!not-valid-base64!!!"]
            }
            assertThrowsStudioError(
                .invalidImage,
                try StudioThemePackage.parseImportPackage(badPic, apps: []),
                "malformed picture on \(backdrop.rawValue)"
            )

            let emptyPic = try mutateJSON(basePkg) { root in
                root["images"] = ["picture": ""]
            }
            assertThrowsStudioError(
                .invalidImage,
                try StudioThemePackage.parseImportPackage(emptyPic, apps: []),
                "empty picture on \(backdrop.rawValue)"
            )
        }
    }

    func testFinalizeImportedThemeDropsPictureIDForNonImageBackdropAndPreservesForImageBackdrop() throws {
        let picID = UUID()
        let texID = UUID()

        for backdrop in StudioTheme.Backdrop.allCases where backdrop != .image {
            var draft = StudioTheme()
            draft.backdrop = backdrop
            let finalized = try StudioThemePackage.finalizeImportedTheme(
                draft,
                pictureID: picID,
                textureID: texID
            )
            XCTAssertEqual(finalized.backdrop, backdrop)
            XCTAssertNil(finalized.picture, "non-.image backdrop \(backdrop.rawValue) must drop pictureID")
            XCTAssertEqual(finalized.texture, texID)
        }

        var imageDraft = StudioTheme()
        imageDraft.backdrop = .image
        let finalizedImage = try StudioThemePackage.finalizeImportedTheme(
            imageDraft,
            pictureID: picID,
            textureID: texID
        )
        XCTAssertEqual(finalizedImage.backdrop, .image)
        XCTAssertEqual(finalizedImage.picture, picID)
        XCTAssertEqual(finalizedImage.texture, texID)
    }

    // MARK: - Batch 257 / Wave-114: RFC 2045 ASCII-whitespace-wrapped Base64

    func testImportAcceptsRFC2045WrappedAndASCIIWhitespacePaddedBase64PictureAndTexture() throws {
        var theme = StudioTheme()
        theme.backdrop = .image
        theme.picture = UUID()
        theme.texture = UUID()

        // Generate payloads long enough to wrap across multiple 64-col and 76-col lines.
        let picBytes = Data((0..<256).map { UInt8($0 & 0xFF) })
        let texBytes = Data((0..<300).map { UInt8((255 - $0) & 0xFF) })

        let basePkg = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: [],
            pictureBase64: picBytes.base64EncodedString(),
            textureBase64: texBytes.base64EncodedString(),
            includeImages: true
        )

        // 1. Standard 64-column LF (`\n`) wrapping (e.g. macOS `base64`, OpenSSL).
        let pic64LF = picBytes.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed]) + "\n"
        let tex64LF = texBytes.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed]) + "\n"
        XCTAssertTrue(pic64LF.contains("\n"))
        XCTAssertTrue(tex64LF.contains("\n"))
        let pkg64LF = try mutateJSON(basePkg) { root in
            root["images"] = ["picture": pic64LF, "texture": tex64LF]
        }
        let parsed64LF = try StudioThemePackage.parseImportPackage(pkg64LF, apps: [])
        XCTAssertEqual(parsed64LF.rawImages, ["picture": picBytes, "texture": texBytes])

        // 2. Standard 76-column CRLF (`\r\n`) wrapping (RFC 2045 / MIME).
        let pic76CRLF = picBytes.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]) + "\r\n"
        let tex76CRLF = texBytes.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]) + "\r\n"
        XCTAssertTrue(pic76CRLF.contains("\r\n"))
        XCTAssertTrue(tex76CRLF.contains("\r\n"))
        let pkg76CRLF = try mutateJSON(basePkg) { root in
            root["images"] = ["picture": pic76CRLF, "texture": tex76CRLF]
        }
        let parsed76CRLF = try StudioThemePackage.parseImportPackage(pkg76CRLF, apps: [])
        XCTAssertEqual(parsed76CRLF.rawImages, ["picture": picBytes, "texture": texBytes])

        // 3. Leading, trailing, and interleaved ASCII spaces and tabs (`0x20`, `0x09`).
        let picPadded = " \t\n  " + pic64LF.replacingOccurrences(of: "\n", with: " \t\n ") + "\t \r\n"
        let texPadded = "\t " + tex76CRLF.replacingOccurrences(of: "\r\n", with: "\t\r\n  ") + "  "
        let pkgPadded = try mutateJSON(basePkg) { root in
            root["images"] = ["picture": picPadded, "texture": texPadded]
        }
        let parsedPadded = try StudioThemePackage.parseImportPackage(pkgPadded, apps: [])
        XCTAssertEqual(parsedPadded.rawImages, ["picture": picBytes, "texture": texBytes])
    }

    func testImportRejectsWhitespaceOnlyInvalidCharsAndNonASCIIWhitespaceInWrappedBase64() throws {
        var theme = StudioTheme()
        theme.backdrop = .image
        theme.picture = UUID()

        let validBytes = Data((0..<96).map { UInt8($0) })
        let validWrapped = validBytes.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        let basePkg = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: [],
            pictureBase64: validBytes.base64EncodedString(),
            includeImages: true
        )

        let badPayloads: [(label: String, payload: String)] = [
            ("whitespace only", "  \n\t\r\n  "),
            ("single newline", "\n"),
            ("embedded bangs in wrapped", "!!!\n" + validWrapped),
            ("embedded dollar in wrapped", validWrapped + "\n$"),
            ("embedded at-sign in wrapped", "@" + "\r\n" + validWrapped),
            ("non-ASCII NBSP without ASCII whitespace", validBytes.base64EncodedString() + "\u{00A0}"),
            ("non-ASCII NBSP inside wrapped", validWrapped + "\n\u{00A0}"),
            ("non-ASCII ideographic space inside wrapped", "\u{3000}\n" + validWrapped),
            ("ASCII vertical tab inside wrapped", validWrapped + "\u{000B}\n"),
            ("ASCII form feed inside wrapped", validWrapped + "\u{000C}\n"),
        ]

        for (label, badPayload) in badPayloads {
            let badPicturePkg = try mutateJSON(basePkg) { root in
                root["images"] = ["picture": badPayload]
            }
            assertThrowsStudioError(
                .invalidImage,
                try StudioThemePackage.parseImportPackage(badPicturePkg, apps: []),
                "picture: \(label)"
            )

            let badTexturePkg = try mutateJSON(basePkg) { root in
                root["images"] = [
                    "picture": validWrapped,
                    "texture": badPayload,
                ]
            }
            assertThrowsStudioError(
                .invalidImage,
                try StudioThemePackage.parseImportPackage(badTexturePkg, apps: []),
                "texture: \(label)"
            )
        }
    }

    func testImportRejectsOversizedWhitespacePaddedBase64BeforeDecoding() throws {
        let basePkg = try StudioThemePackage.encodeExportPackage(
            theme: StudioTheme(),
            apps: [],
            includeImages: false
        )

        // Exact pre-decode UTF-8 ceiling + 1 byte, where almost all bytes are ASCII
        // whitespace wrapping a tiny 3-byte valid Base64 payload ("QUJD").
        // Must still be rejected by the pre-decode UTF-8 ceiling before stripping/decoding.
        let ceiling = ((StudioThemePackage.maxImageBytes + 2) / 3) * 4 + (StudioThemePackage.maxImageBytes / 16)
        let validTiny = Data([0x01, 0x02, 0x03]).base64EncodedString() // 4 bytes
        let oversizedPadded = validTiny + String(repeating: " ", count: ceiling - validTiny.utf8.count + 1)
        XCTAssertEqual(oversizedPadded.utf8.count, ceiling + 1)

        let oversizedPkg = try mutateJSON(basePkg) { root in
            root["images"] = ["texture": oversizedPadded]
        }
        XCTAssertLessThanOrEqual(oversizedPkg.count, StudioThemePackage.maxPackageBytes)
        assertThrowsStudioError(
            .invalidImage,
            try StudioThemePackage.parseImportPackage(oversizedPkg, apps: []),
            "oversized whitespace-padded base64 must be rejected before decoding"
        )
    }

    // MARK: - Batch 285 / Wave-128: Export URL Validation & Bounded Import File Reader

    private func assertThrowsImportFileError(
        _ expected: StudioThemePackage.ImportFileError,
        _ expression: @autoclosure () throws -> some Any,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), message, file: file, line: line) { error in
            XCTAssertEqual(error as? StudioThemePackage.ImportFileError, expected, message, file: file, line: line)
        }
    }

    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-studio-pkg-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testValidatedLocalExportURLAcceptsValidFilesAndRejectsUnsafeURLs() throws {
        let validFile = URL(fileURLWithPath: "/tmp/example-theme.halotheme", isDirectory: false)
        XCTAssertEqual(StudioThemePackage.validatedLocalExportURL(validFile), validFile)

        // Directory URLs (hasDirectoryPath == true)
        let dirWithFlag = URL(fileURLWithPath: "/tmp/some-dir", isDirectory: true)
        XCTAssertNil(StudioThemePackage.validatedLocalExportURL(dirWithFlag))
        let dirWithTrailingSlash = try XCTUnwrap(URL(string: "file:///tmp/some-dir/"))
        XCTAssertNil(StudioThemePackage.validatedLocalExportURL(dirWithTrailingSlash))

        // Non-file URL
        let httpsURL = try XCTUnwrap(URL(string: "https://example.com/theme.halotheme"))
        XCTAssertNil(StudioThemePackage.validatedLocalExportURL(httpsURL))

        // Embedded NUL via percent-encoding (%00) and literal \0
        let percentEncodedNul = try XCTUnwrap(URL(string: "file:///tmp/evil%00.halotheme"))
        XCTAssertNil(StudioThemePackage.validatedLocalExportURL(percentEncodedNul))
        let literalNul = URL(fileURLWithPath: "/tmp/evil\0.halotheme", isDirectory: false)
        XCTAssertNil(StudioThemePackage.validatedLocalExportURL(literalNul))

        // Empty file:// URL
        let emptyFileURL = try XCTUnwrap(URL(string: "file://"))
        XCTAssertNil(StudioThemePackage.validatedLocalExportURL(emptyFileURL))
    }

    func testReadBoundedImportFileRegularMultiChunkSymlinkAndBoundaries() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Small regular file
        let smallFile = dir.appendingPathComponent("small.halotheme", isDirectory: false)
        let smallPayload = Data("hello studio theme".utf8)
        try smallPayload.write(to: smallFile)
        XCTAssertEqual(
            try StudioThemePackage.readBoundedImportFile(at: smallFile, maxBytes: 1024),
            smallPayload
        )

        // 2. Multi-chunk (>64 KiB) regular file
        let multiChunkFile = dir.appendingPathComponent("large.bin", isDirectory: false)
        let multiChunkPayload = Data((0..<(160 * 1024 + 37)).map { UInt8($0 & 0xFF) })
        try multiChunkPayload.write(to: multiChunkFile)
        XCTAssertEqual(
            try StudioThemePackage.readBoundedImportFile(at: multiChunkFile, maxBytes: multiChunkPayload.count),
            multiChunkPayload
        )

        // 3. Symlinked regular file
        let symlinkURL = dir.appendingPathComponent("link.halotheme", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: smallFile)
        XCTAssertEqual(
            try StudioThemePackage.readBoundedImportFile(at: symlinkURL, maxBytes: smallPayload.count),
            smallPayload
        )

        // 4. Exact maxBytes boundary & oversize
        XCTAssertEqual(
            try StudioThemePackage.readBoundedImportFile(at: smallFile, maxBytes: smallPayload.count),
            smallPayload
        )
        assertThrowsImportFileError(
            .fileTooLarge(maxBytes: smallPayload.count - 1),
            try StudioThemePackage.readBoundedImportFile(at: smallFile, maxBytes: smallPayload.count - 1),
            "oversize regular file"
        )

        // 5. maxBytes == 0 boundary
        let emptyFile = dir.appendingPathComponent("empty.bin", isDirectory: false)
        try Data().write(to: emptyFile)
        XCTAssertEqual(
            try StudioThemePackage.readBoundedImportFile(at: emptyFile, maxBytes: 0),
            Data()
        )
        let oneByteFile = dir.appendingPathComponent("one.bin", isDirectory: false)
        try Data([0x42]).write(to: oneByteFile)
        assertThrowsImportFileError(
            .fileTooLarge(maxBytes: 0),
            try StudioThemePackage.readBoundedImportFile(at: oneByteFile, maxBytes: 0),
            "1-byte file with maxBytes == 0"
        )
    }

    func testReadBoundedImportFileRejectsNonRegularInvalidURLsMissingFileAndCancellation() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Directory opened with isDirectory: false -> .nonRegularFile
        let subDir = dir.appendingPathComponent("subdir", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        let dirAsFileURL = URL(fileURLWithPath: subDir.path, isDirectory: false)
        assertThrowsImportFileError(
            .nonRegularFile,
            try StudioThemePackage.readBoundedImportFile(at: dirAsFileURL, maxBytes: 1024),
            "directory path must fail with .nonRegularFile"
        )

        // 2. Non-blocking FIFO -> .nonRegularFile (must not hang)
        let fifoURL = dir.appendingPathComponent("named.fifo", isDirectory: false)
        XCTAssertEqual(fifoURL.path.withCString { Darwin.mkfifo($0, 0o600) }, 0)
        assertThrowsImportFileError(
            .nonRegularFile,
            try StudioThemePackage.readBoundedImportFile(at: fifoURL, maxBytes: 1024),
            "FIFO must fail immediately with .nonRegularFile"
        )

        // 3. Invalid URLs & negative maxBytes -> .invalidURL
        let validFile = dir.appendingPathComponent("valid.bin", isDirectory: false)
        try Data([1, 2, 3]).write(to: validFile)
        assertThrowsImportFileError(
            .invalidURL,
            try StudioThemePackage.readBoundedImportFile(at: validFile, maxBytes: -1),
            "negative maxBytes"
        )
        assertThrowsImportFileError(
            .invalidURL,
            try StudioThemePackage.readBoundedImportFile(at: subDir, maxBytes: 1024),
            "directory URL with hasDirectoryPath"
        )
        assertThrowsImportFileError(
            .invalidURL,
            try StudioThemePackage.readBoundedImportFile(
                at: try XCTUnwrap(URL(string: "https://example.com/a.halotheme")),
                maxBytes: 1024
            ),
            "non-file URL"
        )
        assertThrowsImportFileError(
            .invalidURL,
            try StudioThemePackage.readBoundedImportFile(
                at: try XCTUnwrap(URL(string: "file:///tmp/evil%00.halotheme")),
                maxBytes: 1024
            ),
            "percent-encoded NUL URL"
        )
        assertThrowsImportFileError(
            .invalidURL,
            try StudioThemePackage.readBoundedImportFile(
                at: URL(fileURLWithPath: "/tmp/evil\0.halotheme", isDirectory: false),
                maxBytes: 1024
            ),
            "literal NUL URL"
        )
        assertThrowsImportFileError(
            .invalidURL,
            try StudioThemePackage.readBoundedImportFile(
                at: try XCTUnwrap(URL(string: "file://")),
                maxBytes: 1024
            ),
            "empty file:// URL"
        )

        // 4. Missing file -> .readFailed(ENOENT)
        let missingURL = dir.appendingPathComponent("does-not-exist.halotheme", isDirectory: false)
        assertThrowsImportFileError(
            .readFailed(ENOENT),
            try StudioThemePackage.readBoundedImportFile(at: missingURL, maxBytes: 1024),
            "missing file must fail with ENOENT"
        )

        // 5. Pre-cancelled throws CancellationError immediately
        XCTAssertThrowsError(
            try StudioThemePackage.readBoundedImportFile(
                at: missingURL,
                maxBytes: 1024,
                isCancelled: { true }
            )
        ) { error in
            XCTAssertTrue(error is CancellationError, "Expected CancellationError, got \(error)")
        }

        // 6. Cancellation right before fstat (after open succeeds) throws CancellationError
        var fstatChecks = 0
        XCTAssertThrowsError(
            try StudioThemePackage.readBoundedImportFile(
                at: validFile,
                maxBytes: 1024,
                isCancelled: {
                    fstatChecks += 1
                    // 1: entry, 2: open, 3: fstat -> cancel
                    return fstatChecks >= 3
                }
            )
        ) { error in
            XCTAssertTrue(error is CancellationError, "Expected pre-fstat CancellationError, got \(error)")
        }
        XCTAssertEqual(fstatChecks, 3)

        // 7. Mid-loop cancellation on a multi-chunk (>128 KiB) file throws CancellationError
        let multiChunkFile = dir.appendingPathComponent("cancel-mid-read.bin", isDirectory: false)
        let payload = Data(repeating: 0x5A, count: 192 * 1024)
        try payload.write(to: multiChunkFile)
        var checks = 0
        XCTAssertThrowsError(
            try StudioThemePackage.readBoundedImportFile(
                at: multiChunkFile,
                maxBytes: payload.count,
                isCancelled: {
                    checks += 1
                    // Allow entry check (1), pre-open check (2), pre-fstat check (3),
                    // and first 64 KiB chunk (4), then cancel on the second read chunk iteration (5).
                    return checks >= 5
                }
            )
        ) { error in
            XCTAssertTrue(error is CancellationError, "Expected mid-loop CancellationError, got \(error)")
        }
        XCTAssertEqual(checks, 5)
    }

    // MARK: - Batch 363 / Wave-167: Normalized Petal Keys in Export & Import

    func testParseImportPackageSkipsOversizedASCIIAndMultiByteBundleIDsAndFinalizes() throws {
        var sourceTheme = StudioTheme()
        var petal0 = StudioTheme.Petal()
        petal0.color = "#112233"
        var petal1 = StudioTheme.Petal()
        petal1.color = "#445566"
        var petal2 = StudioTheme.Petal()
        petal2.color = "#778899"
        var petal3 = StudioTheme.Petal()
        petal3.color = "#AABBCC"
        var petal4 = StudioTheme.Petal()
        petal4.color = "#DDEEFF"

        sourceTheme.setPetal(petal0, for: "com.source.Zero")
        sourceTheme.setPetal(petal1, for: "com.source.One")
        sourceTheme.setPetal(petal2, for: "com.source.Two")
        sourceTheme.setPetal(petal3, for: "com.source.Three")
        sourceTheme.setPetal(petal4, for: "com.source.Four")

        let exported = try StudioThemePackage.encodeExportPackage(
            theme: sourceTheme,
            apps: [
                "com.source.Zero",
                "com.source.One",
                "com.source.Two",
                "com.source.Three",
                "com.source.Four",
            ],
            includeImages: false
        )

        let oversizedASCII = String(repeating: "a", count: 256)
        let oversizedMultiByte = String(repeating: "花", count: 86) // .count == 86 <= 255, .utf8.count == 258 > 255
        let exact255MultiByte = String(repeating: "花", count: 85) // .count == 85, .utf8.count == 255
        XCTAssertLessThanOrEqual(oversizedMultiByte.count, 255)
        XCTAssertGreaterThan(oversizedMultiByte.utf8.count, 255)
        XCTAssertEqual(exact255MultiByte.utf8.count, 255)

        let parsed = try StudioThemePackage.parseImportPackage(
            exported,
            apps: [
                "  com.target.ValidA  ",
                oversizedASCII,
                oversizedMultiByte,
                "com.target.ValidB",
                exact255MultiByte,
            ]
        )

        XCTAssertEqual(
            Set(parsed.theme.petals.keys),
            ["com.target.ValidA", "com.target.ValidB", exact255MultiByte]
        )
        XCTAssertEqual(parsed.theme.petals["com.target.ValidA"], petal0)
        XCTAssertEqual(parsed.theme.petals["com.target.ValidB"], petal3)
        XCTAssertEqual(parsed.theme.petals[exact255MultiByte], petal4)
        XCTAssertNil(parsed.theme.petals[oversizedASCII])
        XCTAssertNil(parsed.theme.petals[oversizedMultiByte])

        let finalized = try StudioThemePackage.finalizeImportedTheme(
            parsed.theme,
            pictureID: nil,
            textureID: nil
        )
        XCTAssertEqual(finalized.petals, parsed.theme.petals)
        XCTAssertNoThrow(try finalized.validated())
    }

    func testEncodeExportPackageSkipsBlankAndOversizedBundleIDsWhilePreservingValidSlots() throws {
        var theme = StudioTheme()
        var safariPetal = StudioTheme.Petal()
        safariPetal.color = "#4A90E2"
        safariPetal.mount = .tile
        var notesPetal = StudioTheme.Petal()
        notesPetal.color = "#50C878"
        notesPetal.mount = .drop
        theme.setPetal(safariPetal, for: "com.apple.Safari")
        theme.setPetal(notesPetal, for: "com.apple.Notes")

        let oversizedASCII = String(repeating: "x", count: 256)
        let oversizedMultiByte = String(repeating: "花", count: 86) // .count == 86 <= 255, .utf8.count == 258 > 255

        let exported = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: [
                "",
                "   \t\n ",
                oversizedASCII,
                oversizedMultiByte,
                "  com.apple.Safari\n",
                nil,
                "com.apple.Notes",
            ],
            includeImages: false
        )

        let root = try jsonObject(exported)
        let exportedTheme = try XCTUnwrap(root["theme"] as? [String: Any])
        let exportedPetals = try XCTUnwrap(exportedTheme["petals"] as? [String: Any])
        XCTAssertEqual(Set(exportedPetals.keys), ["slot-4", "slot-6"])

        let parsed = try StudioThemePackage.parseImportPackage(
            exported,
            apps: [nil, nil, nil, nil, "com.target.Safari", nil, "com.target.Notes"]
        )
        XCTAssertEqual(parsed.theme.petals["com.target.Safari"], safariPetal)
        XCTAssertEqual(parsed.theme.petals["com.target.Notes"], notesPetal)
        XCTAssertEqual(parsed.theme.petals.count, 2)
    }

    // MARK: - Batch 398 / Wave-184: Fail-closed missing texture asset on export with images

    func testExportWithImagesThrowsMissingAssetWhenTexturePayloadMissing() {
        var pondTheme = StudioTheme()
        pondTheme.backdrop = .pond
        pondTheme.texture = UUID()

        assertThrowsStudioError(
            .missingAsset,
            try StudioThemePackage.encodeExportPackage(
                theme: pondTheme,
                apps: [],
                pictureBase64: nil,
                textureBase64: nil,
                includeImages: true
            ),
            ".pond backdrop with configured texture and nil textureBase64"
        )

        var imageTheme = StudioTheme()
        imageTheme.backdrop = .image
        imageTheme.picture = UUID()
        imageTheme.texture = UUID()
        let validPictureB64 = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02]).base64EncodedString()

        assertThrowsStudioError(
            .missingAsset,
            try StudioThemePackage.encodeExportPackage(
                theme: imageTheme,
                apps: [],
                pictureBase64: validPictureB64,
                textureBase64: nil,
                includeImages: true
            ),
            ".image backdrop with valid pictureBase64, configured texture, and nil textureBase64"
        )
    }

    func testExportWithoutImagesSucceedsWhenTextureConfiguredAndBase64Nil() throws {
        var pondTheme = StudioTheme()
        pondTheme.backdrop = .pond
        pondTheme.texture = UUID()

        let pondExport = try StudioThemePackage.encodeExportPackage(
            theme: pondTheme,
            apps: [],
            pictureBase64: nil,
            textureBase64: nil,
            includeImages: false
        )
        let pondRoot = try jsonObject(pondExport)
        XCTAssertNil(pondRoot["images"])
        let parsedPond = try StudioThemePackage.parseImportPackage(pondExport, apps: [])
        XCTAssertEqual(parsedPond.theme.backdrop, .pond)
        XCTAssertNil(parsedPond.theme.texture)
        XCTAssertTrue(parsedPond.rawImages.isEmpty)

        var imageTheme = StudioTheme()
        imageTheme.backdrop = .image
        imageTheme.picture = UUID()
        imageTheme.texture = UUID()

        let imageExport = try StudioThemePackage.encodeExportPackage(
            theme: imageTheme,
            apps: [],
            pictureBase64: nil,
            textureBase64: nil,
            includeImages: false
        )
        let imageRoot = try jsonObject(imageExport)
        XCTAssertNil(imageRoot["images"])
        let parsedImage = try StudioThemePackage.parseImportPackage(imageExport, apps: [])
        XCTAssertEqual(parsedImage.theme.backdrop, .gradient)
        XCTAssertNil(parsedImage.theme.picture)
        XCTAssertNil(parsedImage.theme.texture)
        XCTAssertTrue(parsedImage.rawImages.isEmpty)
    }

    func testExportWithImagesAndValidTextureBase64RoundTrips() throws {
        var theme = StudioTheme()
        theme.backdrop = .pond
        theme.texture = UUID()
        let texBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0A, 0x0B, 0x0C])
        let texB64 = texBytes.base64EncodedString()

        let exported = try StudioThemePackage.encodeExportPackage(
            theme: theme,
            apps: [],
            pictureBase64: nil,
            textureBase64: texB64,
            includeImages: true
        )

        let root = try jsonObject(exported)
        let images = try XCTUnwrap(root["images"] as? [String: String])
        XCTAssertEqual(images, ["texture": texB64])

        let parsed = try StudioThemePackage.parseImportPackage(exported, apps: [])
        XCTAssertEqual(parsed.theme.backdrop, .pond)
        XCTAssertNil(parsed.theme.texture)
        XCTAssertEqual(parsed.rawImages, ["texture": texBytes])

        let restoredTextureID = UUID()
        let finalized = try StudioThemePackage.finalizeImportedTheme(
            parsed.theme,
            pictureID: nil,
            textureID: restoredTextureID
        )
        XCTAssertEqual(finalized.texture, restoredTextureID)
    }
}
