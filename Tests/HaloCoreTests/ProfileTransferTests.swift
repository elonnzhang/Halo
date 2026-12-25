import XCTest
@testable import HaloCore

final class ProfileTransferTests: XCTestCase {
    // MARK: - Round-trip encode / decode

    func test_roundTrip_singleProfile_preservesAllExportedFields() throws {
        let tint = IdentityColor(lightness: 0.68, chroma: 0.16, hue: 210)
        let overrideColor = IdentityColor(lightness: 0.72, chroma: 0.18, hue: 140)
        let original = BindingProfile(
            name: "Coding",
            pinnedBundleIDs: [
                "com.apple.dt.Xcode",
                nil,
                "com.apple.Terminal",
                "com.microsoft.VSCode",
                nil,
                "com.apple.Safari",
            ],
            overflowPinnedBundleIDs: ["com.figma.Desktop"],
            identityOverrides: ["com.apple.Terminal": overrideColor],
            slotCount: 6,
            tint: tint,
            frequencyProfile: .mfuOnly
        )

        let fixedDate = Date(timeIntervalSince1970: 1_750_000_000)
        let data = try ProfileTransfer.encode(profiles: [original], exportedAt: fixedDate)
        let decoded = try ProfileTransfer.decode(data)

        XCTAssertEqual(decoded.schemaVersion, ProfileTransferDocument.currentSchemaVersion)
        XCTAssertEqual(decoded.exportedAt, fixedDate)
        XCTAssertEqual(decoded.profiles.count, 1)

        let exported = decoded.profiles[0]
        XCTAssertEqual(exported.name, "Coding")
        XCTAssertEqual(exported.slotCount, 6)
        XCTAssertEqual(exported.ambientTint, tint)
        XCTAssertEqual(exported.frequencyProfile, .mfuOnly)
        XCTAssertEqual(exported.pinnedBundleIDs, original.pinnedBundleIDs)
        XCTAssertEqual(exported.overflowPins, ["com.figma.Desktop"])
        XCTAssertEqual(exported.identityOverrides, ["com.apple.Terminal": overrideColor])

        // Privacy check: no local paths or usage keys leak into JSON.
        let jsonText = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(jsonText.contains("/Users/"))
        XCTAssertFalse(jsonText.contains("timestamps"))
        XCTAssertFalse(jsonText.contains("activations"))
    }

    func test_roundTrip_multipleProfiles_preservesOrderAndFields() throws {
        let work = BindingProfile(
            name: "Work",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            slotCount: 4,
            frequencyProfile: .balanced
        )
        let design = BindingProfile(
            name: "Design",
            pinnedBundleIDs: Array(repeating: nil, count: 10),
            overflowPinnedBundleIDs: ["com.figma.Desktop"],
            slotCount: 10,
            tint: IdentityColor(lightness: 0.65, chroma: 0.19, hue: 320),
            frequencyProfile: .mruOnly
        )

        let data = try ProfileTransfer.encode(profiles: [work, design], exportedAt: nil)
        let decoded = try ProfileTransfer.decode(data)

        XCTAssertEqual(decoded.profiles.map(\.name), ["Work", "Design"])
        XCTAssertEqual(decoded.profiles.map(\.slotCount), [4, 10])
        XCTAssertEqual(decoded.profiles.map(\.frequencyProfile), [.balanced, .mruOnly])
        XCTAssertNil(decoded.exportedAt)
    }

    // MARK: - Error handling & validation

    func test_decode_corruptJSON_throwsInvalidJSON() {
        let badData = Data("{ not valid json".utf8)
        XCTAssertThrowsError(try ProfileTransfer.decode(badData)) { error in
            guard case ProfileTransferError.invalidJSON = error else {
                return XCTFail("Expected .invalidJSON, got \(error)")
            }
        }
    }

    func test_decode_emptyData_throwsInvalidJSON() {
        XCTAssertThrowsError(try ProfileTransfer.decode(Data())) { error in
            guard case ProfileTransferError.invalidJSON = error else {
                return XCTFail("Expected .invalidJSON, got \(error)")
            }
        }
    }

    func test_decode_unsupportedSchemaVersion_throwsTypedError() {
        // Even with unknown future profile structure, schema version is checked first.
        let futureJSON = """
        {
          "schemaVersion": 99,
          "profiles": [{ "futureField": true }]
        }
        """
        XCTAssertThrowsError(try ProfileTransfer.decode(Data(futureJSON.utf8))) { error in
            XCTAssertEqual(error as? ProfileTransferError, .unsupportedSchemaVersion(99))
        }

        let zeroJSON = """
        { "schemaVersion": 0, "profiles": [] }
        """
        XCTAssertThrowsError(try ProfileTransfer.decode(Data(zeroJSON.utf8))) { error in
            XCTAssertEqual(error as? ProfileTransferError, .unsupportedSchemaVersion(0))
        }
    }

    func test_decode_emptyProfiles_throwsEmptyProfiles() {
        let json = """
        {
          "schemaVersion": 1,
          "profiles": []
        }
        """
        XCTAssertThrowsError(try ProfileTransfer.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error as? ProfileTransferError, .emptyProfiles)
        }
    }

    func test_encode_emptyProfiles_throwsEmptyProfiles() {
        XCTAssertThrowsError(try ProfileTransfer.encode(profiles: [])) { error in
            XCTAssertEqual(error as? ProfileTransferError, .emptyProfiles)
        }
    }

    // MARK: - Slot count clamping & alignment

    func test_decode_slotCountTooSmall_clampsTo4AndPadsPins() throws {
        let json = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Tiny",
              "slotCount": 2,
              "pinnedBundleIDs": ["com.apple.Safari", null]
            }
          ]
        }
        """
        let doc = try ProfileTransfer.decode(Data(json.utf8))
        let profile = try XCTUnwrap(doc.profiles.first)
        XCTAssertEqual(profile.slotCount, 4)
        XCTAssertEqual(profile.pinnedBundleIDs, ["com.apple.Safari", nil, nil, nil])
        XCTAssertEqual(profile.frequencyProfile, .balanced)
    }

    func test_decode_slotCountTooLarge_clampsTo12AndSpillsExcessPinsToOverflow() throws {
        let pins = (0..<15).map { "com.example.App\($0)" }
        let pinsJSON = pins.map { "\"\($0)\"" }.joined(separator: ",")
        let json = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Huge",
              "slotCount": 15,
              "pinnedBundleIDs": [\(pinsJSON)],
              "overflowPins": ["com.example.ExistingOverflow"]
            }
          ]
        }
        """
        let doc = try ProfileTransfer.decode(Data(json.utf8))
        let profile = try XCTUnwrap(doc.profiles.first)
        XCTAssertEqual(profile.slotCount, 12)
        XCTAssertEqual(profile.pinnedBundleIDs.count, 12)
        XCTAssertEqual(profile.pinnedBundleIDs[0], "com.example.App0")
        XCTAssertEqual(profile.pinnedBundleIDs[11], "com.example.App11")
        XCTAssertEqual(
            profile.overflowPins,
            [
                "com.example.ExistingOverflow",
                "com.example.App12",
                "com.example.App13",
                "com.example.App14",
            ]
        )
    }

    // MARK: - Unique profile naming

    func test_uniqueProfileName_handlesCollisionsAndEdgeCases() {
        XCTAssertEqual(
            ProfileTransfer.uniqueProfileName(base: "Coding", existingNames: ["Default", "Work"]),
            "Coding"
        )
        XCTAssertEqual(
            ProfileTransfer.uniqueProfileName(base: "Work", existingNames: ["Default", "Work"]),
            "Work (2)"
        )
        XCTAssertEqual(
            ProfileTransfer.uniqueProfileName(base: "Work", existingNames: ["Default", "Work", "Work (2)"]),
            "Work (3)"
        )
        XCTAssertEqual(
            ProfileTransfer.uniqueProfileName(base: "work", existingNames: ["Work"]),
            "work (2)"
        )
        XCTAssertEqual(
            ProfileTransfer.uniqueProfileName(base: "   ", existingNames: ["Default"]),
            "Imported Profile"
        )
    }

    // MARK: - Import preview

    func test_importPreview_reportsInstalledVsMissingPerProfile_andResolvesCollisions() {
        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Work",
                slotCount: 6,
                pinnedBundleIDs: ["com.apple.Safari", "com.missing.One", "com.apple.Safari", nil, nil, nil],
                overflowPins: ["com.missing.Two", "com.apple.Notes"]
            ),
            ExportedProfile(
                name: "Work",
                slotCount: 4,
                pinnedBundleIDs: ["com.missing.Two", nil, nil, nil]
            ),
        ])

        let installed: Set<String> = ["com.apple.Safari", "com.apple.Notes"]
        let preview = ProfileTransfer.preview(
            doc,
            existingProfileNames: ["Default", "Work"],
            isAppInstalled: { installed.contains($0) }
        )

        XCTAssertEqual(preview.profiles.count, 2)

        let first = preview.profiles[0]
        XCTAssertEqual(first.originalName, "Work")
        XCTAssertEqual(first.resolvedName, "Work (2)")
        XCTAssertEqual(first.slotCount, 6)
        XCTAssertEqual(first.installedBundleIDs, ["com.apple.Safari", "com.apple.Notes"])
        XCTAssertEqual(first.missingBundleIDs, ["com.missing.One", "com.missing.Two"])

        let second = preview.profiles[1]
        XCTAssertEqual(second.originalName, "Work")
        XCTAssertEqual(second.resolvedName, "Work (3)")
        XCTAssertEqual(second.installedBundleIDs, [])
        XCTAssertEqual(second.missingBundleIDs, ["com.missing.Two"])

        XCTAssertEqual(preview.totalInstalledCount, 2)
        XCTAssertEqual(preview.totalMissingCount, 3)
        XCTAssertEqual(preview.allMissingBundleIDs, ["com.missing.One", "com.missing.Two"])
        XCTAssertTrue(preview.hasMissingApps)
    }

    // MARK: - AppPreferences import integration

    @MainActor
    func test_importProfiles_insertsWithUniqueNames_switchesToFirst_andPersists() throws {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        prefs.setPinnedBundleID("com.apple.Finder", at: 0)

        let tint = IdentityColor(lightness: 0.64, chroma: 0.17, hue: 260)
        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Default",
                slotCount: 10,
                ambientTint: tint,
                frequencyProfile: .mruOnly,
                pinnedBundleIDs: ["com.apple.Safari", "com.missing.App"] + Array(repeating: nil, count: 8),
                overflowPins: ["com.apple.Notes"]
            ),
            ExportedProfile(
                name: "Focus",
                slotCount: 5,
                frequencyProfile: .mfuOnly,
                pinnedBundleIDs: ["com.apple.Terminal", nil, nil, nil, nil]
            ),
        ])

        let imported = prefs.importProfiles(from: doc)

        XCTAssertEqual(imported.count, 2)
        XCTAssertEqual(imported[0].name, "Default (2)")
        XCTAssertEqual(imported[1].name, "Focus")

        // Switches to the first imported profile and updates projections.
        XCTAssertEqual(prefs.activeProfileID, imported[0].id)
        XCTAssertEqual(prefs.activeProfile.name, "Default (2)")
        XCTAssertEqual(prefs.slotCount, 10)
        XCTAssertEqual(prefs.frequencyProfile, .mruOnly)
        XCTAssertEqual(prefs.activeProfile.tint, tint)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.apple.Safari")
        XCTAssertEqual(prefs.pinnedBundleIDs[1], "com.missing.App")
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.apple.Notes"])

        // Existing Default profile stays untouched.
        XCTAssertEqual(prefs.profiles.count, 3)
        XCTAssertEqual(prefs.profiles[0].name, "Default")
        XCTAssertEqual(prefs.profiles[0].pinnedBundleIDs[0], "com.apple.Finder")

        // Persists across AppPreferences re-instantiation.
        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.profiles.map(\.name), ["Default", "Default (2)", "Focus"])
        XCTAssertEqual(reloaded.activeProfile.name, "Default (2)")
        XCTAssertEqual(reloaded.slotCount, 10)
    }

    @MainActor
    func test_importProfiles_skipMissingApps_dropsUninstalledPinsOnly() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Imported",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Safari", "com.missing.Ghost", nil, "com.apple.Notes"],
                overflowPins: ["com.missing.Old", "com.apple.Terminal"]
            ),
        ])

        let installed: Set<String> = ["com.apple.Safari", "com.apple.Notes", "com.apple.Terminal"]
        let created = prefs.importProfiles(from: doc, skipMissingApps: { installed.contains($0) })

        XCTAssertEqual(created.count, 1)
        XCTAssertEqual(prefs.pinnedBundleIDs, ["com.apple.Safari", nil, nil, "com.apple.Notes"])
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, ["com.apple.Terminal"])
    }

    // MARK: - Display trigger export / import

    func test_roundTrip_preservesDisplayTrigger_andOmitsAny() throws {
        let desk = BindingProfile(
            name: "Desk",
            pinnedBundleIDs: ["com.apple.dt.Xcode", nil, nil, nil],
            slotCount: 4,
            displayTrigger: .externalDisplay
        )
        let mobile = BindingProfile(
            name: "Mobile",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            slotCount: 4,
            displayTrigger: .builtInOnly
        )
        let general = BindingProfile(
            name: "General",
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            slotCount: 4,
            displayTrigger: .any
        )

        let data = try ProfileTransfer.encode(profiles: [desk, mobile, general], exportedAt: nil)
        let decoded = try ProfileTransfer.decode(data)

        XCTAssertEqual(decoded.profiles.count, 3)
        XCTAssertEqual(decoded.profiles[0].displayTrigger, .externalDisplay)
        XCTAssertEqual(decoded.profiles[1].displayTrigger, .builtInOnly)
        XCTAssertNil(decoded.profiles[2].displayTrigger)

        XCTAssertEqual(decoded.profiles[0].makeBindingProfile(name: "Desk").displayTrigger, .externalDisplay)
        XCTAssertEqual(decoded.profiles[1].makeBindingProfile(name: "Mobile").displayTrigger, .builtInOnly)
        XCTAssertEqual(decoded.profiles[2].makeBindingProfile(name: "General").displayTrigger, .any)
    }

    func test_decode_legacyHaloProfileWithoutDisplayTrigger_defaultsToAny() throws {
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Legacy Scene",
              "slotCount": 4,
              "pinnedBundleIDs": ["com.apple.Safari", null, null, null]
            }
          ]
        }
        """
        let doc = try ProfileTransfer.decode(Data(legacyJSON.utf8))
        let exported = try XCTUnwrap(doc.profiles.first)
        XCTAssertNil(exported.displayTrigger)
        let materialized = exported.makeBindingProfile(name: exported.name)
        XCTAssertEqual(materialized.displayTrigger, .any)
    }
}
