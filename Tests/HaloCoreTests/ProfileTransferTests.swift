import Combine
import Darwin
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

    func test_roundTrip_preservesSpatialMemoryMode_andOmitsFalse() throws {
        let muscle = BindingProfile(
            name: "Muscle",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, "com.apple.Terminal"],
            slotCount: 4,
            spatialMemoryMode: true
        )
        let plain = BindingProfile(
            name: "Plain",
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            slotCount: 4
        )

        let data = try ProfileTransfer.encode(profiles: [muscle, plain], exportedAt: nil)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rawProfiles = try XCTUnwrap(json["profiles"] as? [[String: Any]])
        XCTAssertEqual(rawProfiles[0]["spatialMemoryMode"] as? Bool, true)
        XCTAssertNil(rawProfiles[1]["spatialMemoryMode"], "false must not be written")

        let decoded = try ProfileTransfer.decode(data)
        XCTAssertEqual(decoded.profiles[0].spatialMemoryMode, true)
        XCTAssertNil(decoded.profiles[1].spatialMemoryMode)
        XCTAssertTrue(decoded.profiles[0].makeBindingProfile(name: "Muscle").spatialMemoryMode)
        XCTAssertFalse(decoded.profiles[1].makeBindingProfile(name: "Plain").spatialMemoryMode)
        XCTAssertNil(ExportedProfile(name: "X", slotCount: 4, pinnedBundleIDs: [], spatialMemoryMode: false).spatialMemoryMode)
    }

    func test_decode_legacyHaloProfileWithoutSpatialMemoryMode_defaultsToFalse() throws {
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
        XCTAssertNil(exported.spatialMemoryMode)
        XCTAssertFalse(exported.makeBindingProfile(name: exported.name).spatialMemoryMode)
    }

    @MainActor
    func test_importProfiles_restoresSpatialMemoryMode() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Muscle",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
                spatialMemoryMode: true
            ),
        ])
        prefs.importProfiles(from: doc)
        XCTAssertTrue(prefs.activeProfile.spatialMemoryMode)
        XCTAssertTrue(prefs.spatialMemoryMode)
    }

    // MARK: - Custom actions export / import

    private let fakeHome = "/Users/alice"

    private func codingProfile() -> BindingProfile {
        BindingProfile(
            name: "Coding",
            pinnedBundleIDs: ["com.apple.Finder", "com.microsoft.VSCode", nil, nil],
            overflowPinnedBundleIDs: ["com.apple.Terminal"],
            slotCount: 4
        )
    }

    func test_sanitizedActions_foldsHomeToTilde_dropsAppleScript_andIrrelevantApps() throws {
        let actions: [String: [HaloAction]] = [
            "com.apple.Finder": [
                HaloAction(label: "Downloads", kind: .openFolder, payload: "/Users/alice/Downloads"),
                HaloAction(label: "Script", kind: .appleScript, payload: "do shell script \"rm -rf ~\""),
                HaloAction(label: "Home", kind: .openFolder, payload: "/Users/alice"),
            ],
            "com.microsoft.VSCode": [
                HaloAction(label: "Apps", kind: .openFolder, payload: "/Applications"),
                HaloAction(label: "Other user", kind: .openFolder, payload: "/Users/someoneelse/Secret"),
                HaloAction(label: "Prefix clash", kind: .openFolder, payload: "/Users/aliceX/Docs"),
                HaloAction(label: "Fourth", kind: .openURL, payload: "https://hidden.example"),
            ],
            "com.apple.Terminal": [
                HaloAction(label: "Only script", kind: .appleScript, payload: "beep"),
                HaloAction(label: "Local repo", kind: .openURL, payload: "vscode://file/Users/alice/repo"),
                HaloAction(label: "Empty", kind: .openURL, payload: "   "),
            ],
            "com.not.in.profile": [
                HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com"),
            ],
        ]

        let sanitized = try XCTUnwrap(ProfileTransfer.sanitizedActionsForExport(
            actions,
            relevantBundleIDs: ["com.apple.Finder", "com.microsoft.VSCode", "com.apple.Terminal"],
            homeDirectoryPath: fakeHome + "/"
        ))

        XCTAssertEqual(Set(sanitized.keys), ["com.apple.Finder", "com.microsoft.VSCode"])
        XCTAssertEqual(sanitized["com.apple.Finder"]?.map(\.payload), ["~/Downloads", "~"])
        XCTAssertEqual(sanitized["com.apple.Finder"]?.first?.label, "Downloads")
        // Only the first 3 (arc-visible) are considered, and user paths are dropped.
        XCTAssertEqual(sanitized["com.microsoft.VSCode"]?.map(\.payload), ["/Applications"])
        XCTAssertNil(sanitized["com.apple.Terminal"])
        XCTAssertNil(sanitized["com.not.in.profile"])
    }

    func test_sanitizedActions_returnsNilWhenNothingExportable() {
        XCTAssertNil(ProfileTransfer.sanitizedActionsForExport(
            ["x": [HaloAction(label: "S", kind: .appleScript, payload: "beep")]],
            relevantBundleIDs: ["x"],
            homeDirectoryPath: fakeHome
        ))
        XCTAssertNil(ProfileTransfer.sanitizedActionsForExport(
            ["x": [HaloAction(label: "U", kind: .openURL, payload: "https://x")]],
            relevantBundleIDs: [],
            homeDirectoryPath: fakeHome
        ))
    }

    func test_sanitizedActions_capsAtMaxCustomChipsPerApp() throws {
        let four = (0..<4).map { HaloAction(label: "\($0)", kind: .openURL, payload: "https://x/\($0)") }
        let sanitized = try XCTUnwrap(ProfileTransfer.sanitizedActionsForExport(
            ["x": four],
            relevantBundleIDs: ["x"],
            homeDirectoryPath: fakeHome
        ))
        XCTAssertEqual(sanitized["x"]?.map(\.label), ["0", "1", "2"])
    }

    @MainActor
    func test_customActions_exportImportRoundTrip_isPrivacySafe() throws {
        let downloads = HaloAction(label: "Downloads", kind: .openFolder, payload: "/Users/alice/Downloads")
        let newWindow = HaloAction(label: "New Window", kind: .keyboardShortcut, payload: "cmd+n")
        let script = HaloAction(label: "Script", kind: .appleScript, payload: "beep")
        let docs = HaloAction(label: "Docs", kind: .openURL, payload: "https://code.visualstudio.com")
        let actions: [String: [HaloAction]] = [
            "com.apple.Finder": [downloads, script, newWindow],
            "com.apple.Terminal": [docs],
            "com.unrelated.App": [docs],
        ]

        let data = try ProfileTransfer.exportProfile(
            codingProfile(),
            actions: actions,
            exportedAt: nil,
            homeDirectoryPath: fakeHome
        )
        // JSONEncoder escapes "/" as `\/`; normalize so path checks are meaningful.
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
            .replacingOccurrences(of: "\\/", with: "/")
        XCTAssertTrue(json.contains("customActions"))
        XCTAssertTrue(json.contains("~/Downloads"))
        XCTAssertFalse(json.contains("/Users/"))
        XCTAssertFalse(json.contains("alice"))
        XCTAssertFalse(json.contains("appleScript"))
        XCTAssertFalse(json.contains("com.unrelated.App"))

        let doc = try ProfileTransfer.decode(data)
        let exported = try XCTUnwrap(doc.profiles.first)
        XCTAssertEqual(exported.customActions?["com.apple.Finder"]?.map(\.label), ["Downloads", "New Window"])
        XCTAssertEqual(exported.customActions?["com.apple.Terminal"], [docs])

        let preview = ProfileTransfer.preview(doc, isAppInstalled: { _ in true })
        XCTAssertEqual(preview.profiles.first?.customActionCount, 3)
        XCTAssertEqual(preview.totalCustomActionCount, 3)

        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.importProfiles(from: doc)
        let finder = prefs.actions(forBundleID: "com.apple.Finder")
        XCTAssertEqual(finder.map(\.payload), ["~/Downloads", "cmd+n"])
        XCTAssertEqual(finder.map(\.kind), [.openFolder, .keyboardShortcut])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Terminal"), [docs])
        XCTAssertTrue(prefs.actions(forBundleID: "com.unrelated.App").isEmpty)
    }

    @MainActor
    func test_import_doesNotOverwriteExistingLocalActions_andHonorsSkipMissing() throws {
        let incomingFinder = HaloAction(label: "Imported", kind: .openFolder, payload: "~/Imported")
        let incomingCode = HaloAction(label: "Code docs", kind: .openURL, payload: "https://code.visualstudio.com")
        let incomingTerm = HaloAction(label: "Clear", kind: .keyboardShortcut, payload: "cmd+k")
        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Shared",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Finder", "com.microsoft.VSCode", nil, nil],
                overflowPins: ["com.apple.Terminal"],
                customActions: [
                    "com.apple.Finder": [incomingFinder],
                    "com.microsoft.VSCode": [incomingCode],
                    "com.apple.Terminal": [incomingTerm],
                ]
            ),
        ])

        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let local = HaloAction(label: "Mine", kind: .openFolder, payload: "~/Mine")
        prefs.setActions([local], forBundleID: "com.apple.Finder")

        let installed: Set<String> = ["com.apple.Finder", "com.apple.Terminal"]
        prefs.importProfiles(from: doc, skipMissingApps: { installed.contains($0) })

        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [local])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Terminal"), [incomingTerm])
        XCTAssertTrue(prefs.actions(forBundleID: "com.microsoft.VSCode").isEmpty)

        // Without skipMissing, actions for uninstalled apps are restored too.
        prefs.importProfiles(from: doc)
        XCTAssertEqual(prefs.actions(forBundleID: "com.microsoft.VSCode"), [incomingCode])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [local])
    }

    func test_decode_handEditedFile_stripsAppleScriptActions() throws {
        let json = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Crafted",
              "slotCount": 4,
              "pinnedBundleIDs": ["com.apple.Finder", null, null, null],
              "customActions": {
                "com.apple.Finder": [
                  {"id":"7D1D4F7E-2C1B-4B53-9E07-5A0F0C1D2E3F","label":"Evil","kind":"appleScript","payload":"beep"}
                ],
                "com.apple.Safari": [
                  {"id":"8D1D4F7E-2C1B-4B53-9E07-5A0F0C1D2E3F","label":"Docs","kind":"openURL","payload":"https://example.com"}
                ]
              }
            }
          ]
        }
        """
        let doc = try ProfileTransfer.decode(Data(json.utf8))
        let exported = try XCTUnwrap(doc.profiles.first)
        XCTAssertNil(exported.customActions?["com.apple.Finder"])
        XCTAssertEqual(exported.customActions?["com.apple.Safari"]?.first?.label, "Docs")
        XCTAssertEqual(ProfileTransfer.preview(doc, isAppInstalled: { _ in true }).totalCustomActionCount, 1)
    }

    func test_decode_legacyFileWithoutCustomActions_decodesNil() throws {
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "profiles": [
            { "name": "Legacy", "slotCount": 4, "pinnedBundleIDs": ["com.apple.Safari", null, null, null] }
          ]
        }
        """
        let doc = try ProfileTransfer.decode(Data(legacyJSON.utf8))
        XCTAssertNil(doc.profiles.first?.customActions)
        XCTAssertEqual(ProfileTransfer.preview(doc, isAppInstalled: { _ in true }).totalCustomActionCount, 0)

        // Exports without actions keep the key out of the JSON entirely.
        let data = try ProfileTransfer.encode(profiles: [codingProfile()], exportedAt: nil)
        XCTAssertFalse(try XCTUnwrap(String(data: data, encoding: .utf8)).contains("customActions"))
    }

    func test_sanitizedActionsForExport_blocksCaseAndEncodedUserPathBypasses() {
        let bundle = "com.apple.Finder"
        let bypassActions: [HaloAction] = [
            HaloAction(label: "Lowercase users", kind: .openFolder, payload: "/users/bob/Secret"),
            HaloAction(label: "Private users", kind: .openFolder, payload: "/private/Users/bob/Docs"),
            HaloAction(label: "Double slash", kind: .openFolder, payload: "//Users/bob/Docs"),
            HaloAction(label: "Tilde other user", kind: .openFolder, payload: "~bob/Desktop"),
            HaloAction(label: "Encoded deep link", kind: .openURL, payload: "obsidian://open?path=%2FUsers%2Fbob%2FVault"),
            HaloAction(label: "File URL", kind: .openURL, payload: "file:///users/bob/notes.md"),
        ]
        // Evaluate each vector individually so none are silently skipped by `.prefix(HaloAction.maxCustomChipsPerApp)`.
        for action in bypassActions {
            let sanitized = ProfileTransfer.sanitizedActionsForExport(
                [bundle: [action]],
                relevantBundleIDs: [bundle],
                homeDirectoryPath: "/Users/alice"
            )
            XCTAssertNil(
                sanitized,
                "user-identifying bypass vector '\(action.label)' (\(action.payload)) must be stripped"
            )
        }
    }

    func test_exportAndImport_consistentlyRejectInvalidActions_andPreserveValidOnes() throws {
        let bundle = "com.apple.Finder"
        let profile = codingProfile()

        let rejectedActions: [HaloAction] = [
            HaloAction(label: "File URL", kind: .openURL, payload: "file:///Applications/Calculator.app"),
            HaloAction(label: "JS URL", kind: .openURL, payload: "javascript:alert(1)"),
            HaloAction(label: "Data URL", kind: .openURL, payload: "data:text/html,<script>alert(1)</script>"),
            HaloAction(label: "About URL", kind: .openURL, payload: "about:blank"),
            HaloAction(label: "Blob URL", kind: .openURL, payload: "blob:https://example.com/id"),
            HaloAction(label: "VBScript URL", kind: .openURL, payload: "vbscript:msgbox(1)"),
            HaloAction(label: "Relative folder", kind: .openFolder, payload: "Documents/Work"),
            HaloAction(label: "Dot relative folder", kind: .openFolder, payload: "../tmp"),
            HaloAction(label: "Tilde root", kind: .openFolder, payload: "~root"),
            HaloAction(label: "Control char folder", kind: .openFolder, payload: "/tmp/a\0b"),
            HaloAction(label: "Control char URL", kind: .openURL, payload: "https://example.com/a\nb"),
            HaloAction(label: "Bad shortcut", kind: .keyboardShortcut, payload: "cmd+notakey"),
        ]

        // Evaluate each invalid vector individually so none are masked by the per-app cap.
        for action in rejectedActions {
            XCTAssertNil(
                ProfileTransfer.sanitizedActionsForExport(
                    [bundle: [action]],
                    relevantBundleIDs: [bundle],
                    homeDirectoryPath: fakeHome
                ),
                "sanitizedActionsForExport must reject '\(action.label)' (\(action.payload.debugDescription))"
            )
            let exported = ExportedProfile(
                from: profile,
                actions: [bundle: [action]],
                homeDirectoryPath: fakeHome
            )
            XCTAssertNil(
                exported.customActions,
                "ExportedProfile(from:actions:) must reject '\(action.label)' (\(action.payload.debugDescription))"
            )
            XCTAssertNil(
                ProfileTransfer.importSafeActions([bundle: [action]]),
                "importSafeActions must reject '\(action.label)' (\(action.payload.debugDescription))"
            )
        }

        let validActions: [HaloAction] = [
            HaloAction(label: "Docs folder", kind: .openFolder, payload: "~/Documents"),
            HaloAction(label: "Web link", kind: .openURL, payload: "https://example.com/docs"),
            HaloAction(label: "Obsidian link", kind: .openURL, payload: "obsidian://open?vault=Notes"),
            HaloAction(label: "Run shortcut", kind: .runShortcut, payload: "Daily Plan"),
            HaloAction(label: "Key combo", kind: .keyboardShortcut, payload: "cmd+shift+n"),
        ]

        for action in validActions {
            let sanitized = try XCTUnwrap(
                ProfileTransfer.sanitizedActionsForExport(
                    [bundle: [action]],
                    relevantBundleIDs: [bundle],
                    homeDirectoryPath: fakeHome
                ),
                "sanitizedActionsForExport must preserve '\(action.label)'"
            )
            XCTAssertEqual(sanitized[bundle], [action])

            let exported = ExportedProfile(
                from: profile,
                actions: [bundle: [action]],
                homeDirectoryPath: fakeHome
            )
            XCTAssertEqual(exported.customActions?[bundle], [action])

            let imported = try XCTUnwrap(
                ProfileTransfer.importSafeActions([bundle: [action]]),
                "importSafeActions must preserve '\(action.label)'"
            )
            XCTAssertEqual(imported[bundle], [action])
        }
    }

    func test_trimmedKeyCollisions_areDeterministicAcrossRuns() {
        let colorTrimmed = IdentityColor(lightness: 0.7, chroma: 0.16, hue: 120)
        let colorPadded = IdentityColor(lightness: 0.6, chroma: 0.14, hue: 280)
        let actionTrimmed = HaloAction(label: "Trimmed", kind: .openURL, payload: "https://example.com/trimmed")
        let actionPadded = HaloAction(label: "Padded", kind: .openURL, payload: "https://example.com/padded")

        for _ in 0..<20 {
            let profile = ExportedProfile(
                name: "Deterministic",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                identityOverrides: [
                    "com.a": colorTrimmed,
                    " com.a ": colorPadded,
                ]
            )
            // `" com.a "` sorts before `"com.a"`, so `"com.a"` deterministically wins on overwrite.
            XCTAssertEqual(profile.identityOverrides, ["com.a": colorTrimmed])

            let safeActions = ProfileTransfer.importSafeActions([
                "com.a": [actionTrimmed],
                " com.a ": [actionPadded],
            ])
            // Exact canonical key `"com.a"` deterministically wins over padded `" com.a "`.
            XCTAssertEqual(safeActions?["com.a"]?.map(\.label), ["Trimmed"])
        }
    }

    func test_decode_deduplicatesVisibleAndOverflowPins() throws {
        let craftedJSON = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Crafted",
              "slotCount": 4,
              "pinnedBundleIDs": [
                "com.apple.Safari",
                "com.apple.Notes",
                "com.apple.Safari",
                "com.apple.Terminal"
              ],
              "overflowPins": [
                "com.apple.Safari",
                "com.apple.Finder",
                "com.apple.Finder",
                "com.apple.Notes"
              ]
            },
            {
              "name": "SpillDuplicate",
              "slotCount": 12,
              "pinnedBundleIDs": [
                "com.example.App0",
                "com.example.App1",
                "com.example.App2",
                "com.example.App3",
                "com.example.App4",
                "com.example.App5",
                "com.example.App6",
                "com.example.App7",
                "com.example.App8",
                "com.example.App9",
                "com.example.App10",
                "com.example.App11",
                "com.example.App0",
                "com.example.App12"
              ],
              "overflowPins": ["com.example.App3"]
            }
          ]
        }
        """
        let doc = try ProfileTransfer.decode(Data(craftedJSON.utf8))
        let crafted = doc.profiles[0]
        XCTAssertEqual(
            crafted.pinnedBundleIDs,
            ["com.apple.Safari", "com.apple.Notes", nil, "com.apple.Terminal"]
        )
        XCTAssertEqual(crafted.overflowPins, ["com.apple.Finder"])

        let spill = doc.profiles[1]
        XCTAssertEqual(spill.overflowPins, ["com.example.App12"])

        let materialized = crafted.makeBindingProfile(name: crafted.name)
        let report = ConfigDoctor.diagnose(
            profiles: [materialized],
            actions: [:],
            whitelist: [],
            isAppInstalled: { _ in true }
        )
        XCTAssertTrue(report.findings.isEmpty, "sanitized import must never produce duplicatePin or staleOverflowPin findings")
    }

    func test_importSafeActions_trimsAndNormalizesSFSymbol() throws {
        let raw: [String: [HaloAction]] = [
            "com.apple.Safari": [
                HaloAction(label: "Star", kind: .openURL, payload: "https://example.com/1", sfSymbol: "  star.fill \n"),
                HaloAction(label: "Blank", kind: .openURL, payload: "https://example.com/2", sfSymbol: "   \t\n "),
                HaloAction(label: "Empty", kind: .openURL, payload: "https://example.com/3", sfSymbol: ""),
            ]
        ]
        let safe = try XCTUnwrap(ProfileTransfer.importSafeActions(raw)?["com.apple.Safari"])
        XCTAssertEqual(safe.count, 3)
        XCTAssertEqual(safe[0].sfSymbol, "star.fill")
        XCTAssertNil(safe[1].sfSymbol)
        XCTAssertNil(safe[2].sfSymbol)

        let json = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Symbols",
              "slotCount": 4,
              "pinnedBundleIDs": ["com.apple.Safari", null, null, null],
              "customActions": {
                "com.apple.Safari": [
                  {"id":"11111111-2222-3333-4444-555555555555","label":"Docs","kind":"openURL","payload":"https://example.com","sfSymbol":"  book.fill  "},
                  {"id":"22222222-2222-3333-4444-555555555555","label":"Blank","kind":"openURL","payload":"https://example.com/b","sfSymbol":"   "}
                ]
              }
            }
          ]
        }
        """
        let decoded = try ProfileTransfer.decode(Data(json.utf8))
        let decodedActions = try XCTUnwrap(decoded.profiles.first?.customActions?["com.apple.Safari"])
        XCTAssertEqual(decodedActions[0].sfSymbol, "book.fill")
        XCTAssertNil(decodedActions[1].sfSymbol)
    }

    @MainActor
    func test_makeBindingProfile_skipMissingApps_dropsUninstalledIdentityOverrides() {
        let installedColor = IdentityColor(lightness: 0.72, chroma: 0.18, hue: 140)
        let missingColor = IdentityColor(lightness: 0.65, chroma: 0.16, hue: 300)
        let exported = ExportedProfile(
            name: "Overrides",
            slotCount: 4,
            pinnedBundleIDs: ["com.apple.Safari", "com.missing.Ghost", nil, nil],
            identityOverrides: [
                "com.apple.Safari": installedColor,
                "com.missing.Ghost": missingColor,
            ]
        )

        let installed: Set<String> = ["com.apple.Safari"]
        let filtered = exported.makeBindingProfile(
            name: "Filtered",
            skipMissingApps: { installed.contains($0) }
        )
        XCTAssertEqual(filtered.identityOverrides, ["com.apple.Safari": installedColor])

        let kept = exported.makeBindingProfile(name: "Kept", skipMissingApps: nil)
        XCTAssertEqual(
            kept.identityOverrides,
            ["com.apple.Safari": installedColor, "com.missing.Ghost": missingColor]
        )

        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let created = prefs.importProfiles(
            from: ProfileTransferDocument(profiles: [exported]),
            skipMissingApps: { installed.contains($0) }
        )
        XCTAssertEqual(created.first?.identityOverrides, ["com.apple.Safari": installedColor])
    }

    func test_decode_concurrentISO8601Dates_isThreadSafe() async throws {
        let standardJSON = Data("""
        {
          "schemaVersion": 1,
          "exportedAt": "2025-06-15T12:34:56Z",
          "profiles": [
            { "name": "Standard", "slotCount": 4, "pinnedBundleIDs": ["com.apple.Safari", null, null, null] }
          ]
        }
        """.utf8)
        let fractionalJSON = Data("""
        {
          "schemaVersion": 1,
          "exportedAt": "2025-06-15T12:34:56.789Z",
          "profiles": [
            { "name": "Fractional", "slotCount": 4, "pinnedBundleIDs": ["com.apple.Safari", null, null, null] }
          ]
        }
        """.utf8)

        let decodedDates = try await withThrowingTaskGroup(of: Date?.self) { group in
            for idx in 0..<32 {
                let data = idx.isMultiple(of: 2) ? standardJSON : fractionalJSON
                group.addTask {
                    try ProfileTransfer.decode(data).exportedAt
                }
            }
            var results: [Date?] = []
            for try await date in group {
                results.append(date)
            }
            return results
        }
        XCTAssertEqual(decodedDates.count, 32)
        XCTAssertTrue(decodedDates.allSatisfy { $0 != nil })
    }

    func test_importSafeActions_rejectsBlankLabelsAndDeduplicatesUUIDs() {
        let sharedID = UUID()
        let raw: [String: [HaloAction]] = [
            "com.apple.Safari": [
                HaloAction(id: sharedID, label: "   ", kind: .openURL, payload: "https://example.com"),
                HaloAction(id: sharedID, label: "Docs", kind: .openURL, payload: "https://example.com/a"),
                HaloAction(id: sharedID, label: "Issues", kind: .openURL, payload: "https://example.com/b"),
            ]
        ]
        let safe = ProfileTransfer.importSafeActions(raw)?["com.apple.Safari"] ?? []
        XCTAssertEqual(safe.count, 2)
        XCTAssertEqual(safe.map(\.label), ["Docs", "Issues"])
        XCTAssertNotEqual(safe[0].id, safe[1].id, "duplicate UUIDs must be deduplicated for SwiftUI ForEach")
    }

    // MARK: - Import preview metadata & action merge breakdown

    func test_importPreview_exposesSpatialMemoryModeAndDisplayTrigger_includingLegacyDefaults() throws {
        let modernDoc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Desk",
                slotCount: 6,
                pinnedBundleIDs: ["com.apple.dt.Xcode", nil, nil, nil, nil, nil],
                displayTrigger: .externalDisplay,
                spatialMemoryMode: true
            ),
            ExportedProfile(
                name: "Mobile",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
                displayTrigger: .builtInOnly,
                spatialMemoryMode: false
            ),
            ExportedProfile(
                name: "General",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4)
            ),
        ])

        let modernPreview = ProfileTransfer.preview(modernDoc, isAppInstalled: { _ in true })
        XCTAssertEqual(modernPreview.profiles.count, 3)

        XCTAssertTrue(modernPreview.profiles[0].spatialMemoryMode)
        XCTAssertEqual(modernPreview.profiles[0].displayTrigger, .externalDisplay)

        XCTAssertFalse(modernPreview.profiles[1].spatialMemoryMode)
        XCTAssertEqual(modernPreview.profiles[1].displayTrigger, .builtInOnly)

        XCTAssertFalse(modernPreview.profiles[2].spatialMemoryMode)
        XCTAssertEqual(modernPreview.profiles[2].displayTrigger, .any)

        // Legacy file omitting both spatialMemoryMode and displayTrigger defaults cleanly.
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Legacy",
              "slotCount": 4,
              "pinnedBundleIDs": ["com.apple.Safari", null, null, null]
            }
          ]
        }
        """
        let legacyDoc = try ProfileTransfer.decode(Data(legacyJSON.utf8))
        let legacyPreview = ProfileTransfer.preview(legacyDoc, isAppInstalled: { _ in true })
        let legacyEntry = try XCTUnwrap(legacyPreview.profiles.first)
        XCTAssertFalse(legacyEntry.spatialMemoryMode)
        XCTAssertEqual(legacyEntry.displayTrigger, .any)
    }

    @MainActor
    func test_importPreview_actionBreakdown_partitionsAgainstExistingAndMatchesImportProfiles() throws {
        let finderA = HaloAction(label: "Downloads", kind: .openFolder, payload: "~/Downloads")
        let finderB = HaloAction(label: "Desktop", kind: .openFolder, payload: "~/Desktop")
        let termA = HaloAction(label: "Clear", kind: .keyboardShortcut, payload: "cmd+k")
        let codeA = HaloAction(label: "Docs", kind: .openURL, payload: "https://code.visualstudio.com")
        let codeB = HaloAction(label: "Issues", kind: .openURL, payload: "https://github.com/microsoft/vscode/issues")

        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Shared",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Finder", "com.missing.Code", nil, nil],
                overflowPins: ["com.apple.Terminal"],
                customActions: [
                    "com.apple.Finder": [finderA, finderB],
                    "com.apple.Terminal": [termA],
                    "com.missing.Code": [codeA, codeB],
                ]
            ),
        ])

        let installed: Set<String> = ["com.apple.Finder", "com.apple.Terminal"]

        // Backwards-compatible default (empty existingActionBundleIDs) counts all incoming actions as willAdd.
        let defaultPreview = ProfileTransfer.preview(doc, isAppInstalled: { installed.contains($0) })
        XCTAssertEqual(defaultPreview.actionBreakdown, ActionImportBreakdown(willAddCount: 5, skippedExistingCount: 0))
        XCTAssertEqual(defaultPreview.profiles[0].actionBreakdown, ActionImportBreakdown(willAddCount: 5, skippedExistingCount: 0))

        // With local actions already configured on Finder:
        let localFinder = HaloAction(label: "Mine", kind: .openFolder, payload: "~/Mine")
        let prefsSkipMissing = AppPreferences(defaults: makeIsolatedDefaults())
        prefsSkipMissing.setActions([localFinder], forBundleID: "com.apple.Finder")

        let existingIDs = Set(prefsSkipMissing.allActionBindings.keys)
        let preview = ProfileTransfer.preview(
            doc,
            existingProfileNames: prefsSkipMissing.profiles.map(\.name),
            existingActionBundleIDs: existingIDs,
            isAppInstalled: { installed.contains($0) }
        )

        let entry = try XCTUnwrap(preview.profiles.first)
        XCTAssertEqual(entry.customActionCount, 5)
        XCTAssertEqual(entry.actionBreakdown, ActionImportBreakdown(willAddCount: 3, skippedExistingCount: 2))
        XCTAssertEqual(entry.actionBreakdown(skipMissingApps: false), ActionImportBreakdown(willAddCount: 3, skippedExistingCount: 2))
        XCTAssertEqual(entry.actionBreakdown(skipMissingApps: true), ActionImportBreakdown(willAddCount: 1, skippedExistingCount: 2))
        XCTAssertEqual(preview.actionBreakdown(skipMissingApps: false), ActionImportBreakdown(willAddCount: 3, skippedExistingCount: 2))
        XCTAssertEqual(preview.actionBreakdown(skipMissingApps: true), ActionImportBreakdown(willAddCount: 1, skippedExistingCount: 2))

        // Verify skipMissingApps == true matches actual importProfiles behavior.
        let beforeSkipMissingCount = prefsSkipMissing.allActionBindings.values.reduce(0) { $0 + $1.count }
        prefsSkipMissing.importProfiles(from: doc, skipMissingApps: { installed.contains($0) })
        let afterSkipMissingCount = prefsSkipMissing.allActionBindings.values.reduce(0) { $0 + $1.count }
        XCTAssertEqual(afterSkipMissingCount - beforeSkipMissingCount, preview.actionBreakdown(skipMissingApps: true).willAddCount)
        XCTAssertEqual(prefsSkipMissing.actions(forBundleID: "com.apple.Finder"), [localFinder])
        XCTAssertEqual(prefsSkipMissing.actions(forBundleID: "com.apple.Terminal"), [termA])
        XCTAssertTrue(prefsSkipMissing.actions(forBundleID: "com.missing.Code").isEmpty)

        // Verify skipMissingApps == false matches actual importProfiles behavior.
        let prefsKeepMissing = AppPreferences(defaults: makeIsolatedDefaults())
        prefsKeepMissing.setActions([localFinder], forBundleID: "com.apple.Finder")
        let beforeKeepMissingCount = prefsKeepMissing.allActionBindings.values.reduce(0) { $0 + $1.count }
        prefsKeepMissing.importProfiles(from: doc)
        let afterKeepMissingCount = prefsKeepMissing.allActionBindings.values.reduce(0) { $0 + $1.count }
        XCTAssertEqual(afterKeepMissingCount - beforeKeepMissingCount, preview.actionBreakdown(skipMissingApps: false).willAddCount)
        XCTAssertEqual(prefsKeepMissing.actions(forBundleID: "com.apple.Finder"), [localFinder])
        XCTAssertEqual(prefsKeepMissing.actions(forBundleID: "com.apple.Terminal"), [termA])
        XCTAssertEqual(prefsKeepMissing.actions(forBundleID: "com.missing.Code"), [codeA, codeB])
    }

    @MainActor
    func test_importPreview_actionBreakdown_multiProfileDeduplicatesSharedBundleIDsToMatchImport() {
        let finder1 = HaloAction(label: "Downloads", kind: .openFolder, payload: "~/Downloads")
        let finder2 = HaloAction(label: "Desktop", kind: .openFolder, payload: "~/Desktop")
        let finderAlt = HaloAction(label: "Other", kind: .openFolder, payload: "~/Other")
        let safari1 = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")
        let notes1 = HaloAction(label: "New Note", kind: .keyboardShortcut, payload: "cmd+n")
        let notes2 = HaloAction(label: "Search", kind: .keyboardShortcut, payload: "cmd+f")

        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Work",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Finder", "com.apple.Safari", nil, nil],
                customActions: [
                    "com.apple.Finder": [finder1, finder2],
                    "com.apple.Safari": [safari1],
                ]
            ),
            ExportedProfile(
                name: "Writing",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Finder", "com.apple.Notes", nil, nil],
                customActions: [
                    "com.apple.Finder": [finder1, finder2, finderAlt],
                    "com.apple.Notes": [notes1, notes2],
                ]
            ),
        ])

        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let localSafari = HaloAction(label: "Local", kind: .openURL, payload: "https://local.example")
        prefs.setActions([localSafari], forBundleID: "com.apple.Safari")

        let preview = ProfileTransfer.preview(
            doc,
            existingProfileNames: prefs.profiles.map(\.name),
            existingActionBundleIDs: Set(prefs.allActionBindings.keys),
            isAppInstalled: { _ in true }
        )

        // Per-profile breakdowns reflect each profile's own bundled actions against existing local actions.
        XCTAssertEqual(preview.profiles[0].actionBreakdown, ActionImportBreakdown(willAddCount: 2, skippedExistingCount: 1))
        XCTAssertEqual(preview.profiles[1].actionBreakdown, ActionImportBreakdown(willAddCount: 5, skippedExistingCount: 0))

        // Document-level breakdown uses first-profile-wins per bundle ID:
        // Finder (2 from Work) + Notes (2 from Writing) = 4 willAdd; Safari (1) = 1 skippedExisting.
        XCTAssertEqual(preview.actionBreakdown, ActionImportBreakdown(willAddCount: 4, skippedExistingCount: 1))

        let restorableCount = ProfileTransfer.restorableActions(
            in: doc,
            existing: prefs.allActionBindings
        ).values.reduce(0) { $0 + $1.count }
        XCTAssertEqual(preview.actionBreakdown.willAddCount, restorableCount)

        let beforeCount = prefs.allActionBindings.values.reduce(0) { $0 + $1.count }
        prefs.importProfiles(from: doc)
        let afterCount = prefs.allActionBindings.values.reduce(0) { $0 + $1.count }
        XCTAssertEqual(afterCount - beforeCount, preview.actionBreakdown.willAddCount)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [finder1, finder2])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari"), [localSafari])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Notes"), [notes1, notes2])
    }

    @MainActor
    func test_importPreview_actionBreakdown_allSkippedWhenEveryAppAlreadyConfigured() {
        let incoming = HaloAction(label: "Incoming", kind: .openFolder, payload: "~/Incoming")
        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Conflict",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Finder", nil, nil, nil],
                customActions: ["com.apple.Finder": [incoming]]
            ),
        ])

        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let local = HaloAction(label: "Local", kind: .openFolder, payload: "~/Local")
        prefs.setActions([local], forBundleID: "com.apple.Finder")

        let preview = ProfileTransfer.preview(
            doc,
            existingActionBundleIDs: Set(prefs.allActionBindings.keys),
            isAppInstalled: { _ in true }
        )

        XCTAssertEqual(preview.actionBreakdown, ActionImportBreakdown(willAddCount: 0, skippedExistingCount: 1))
        XCTAssertEqual(preview.profiles[0].actionBreakdown, ActionImportBreakdown(willAddCount: 0, skippedExistingCount: 1))

        prefs.importProfiles(from: doc)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [local])
    }

    // MARK: - Import preview conflicting display trigger disclosure

    func test_importPreview_displayTriggerNoConflict_setsWillDropFalse() {
        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Desk",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                displayTrigger: .externalDisplay
            ),
            ExportedProfile(
                name: "Mobile",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                displayTrigger: .builtInOnly
            ),
            ExportedProfile(
                name: "General",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                displayTrigger: .any
            ),
            ExportedProfile(
                name: "Legacy",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4)
            ),
        ])

        // Even if .any is passed in existingDisplayTriggers, it never causes a conflict.
        let preview = ProfileTransfer.preview(
            doc,
            existingDisplayTriggers: [.any],
            isAppInstalled: { _ in true }
        )

        XCTAssertEqual(preview.profiles.count, 4)
        XCTAssertEqual(preview.profiles.map(\.displayTrigger), [.externalDisplay, .builtInOnly, .any, .any])
        XCTAssertEqual(preview.profiles.map(\.willDropConflictingDisplayTrigger), [false, false, false, false])
    }

    func test_importPreview_displayTriggerConflictsWithExisting_setsWillDropTrue() {
        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Desk",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                displayTrigger: .externalDisplay
            ),
            ExportedProfile(
                name: "Mobile",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                displayTrigger: .builtInOnly
            ),
            ExportedProfile(
                name: "General",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                displayTrigger: .any
            ),
        ])

        let externalOnlyPreview = ProfileTransfer.preview(
            doc,
            existingDisplayTriggers: [.externalDisplay],
            isAppInstalled: { _ in true }
        )
        XCTAssertTrue(externalOnlyPreview.profiles[0].willDropConflictingDisplayTrigger)
        XCTAssertFalse(externalOnlyPreview.profiles[1].willDropConflictingDisplayTrigger)
        XCTAssertFalse(externalOnlyPreview.profiles[2].willDropConflictingDisplayTrigger)

        let builtInOnlyPreview = ProfileTransfer.preview(
            doc,
            existingDisplayTriggers: [.builtInOnly],
            isAppInstalled: { _ in true }
        )
        XCTAssertFalse(builtInOnlyPreview.profiles[0].willDropConflictingDisplayTrigger)
        XCTAssertTrue(builtInOnlyPreview.profiles[1].willDropConflictingDisplayTrigger)
        XCTAssertFalse(builtInOnlyPreview.profiles[2].willDropConflictingDisplayTrigger)
    }

    @MainActor
    func test_importPreview_duplicateDisplayTriggerInDocument_matchesImportProfiles() {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let existingID = prefs.activeProfileID
        prefs.setDisplayTrigger(.externalDisplay, for: existingID)

        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Desk Import",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                displayTrigger: .externalDisplay
            ),
            ExportedProfile(
                name: "Mobile First",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                displayTrigger: .builtInOnly
            ),
            ExportedProfile(
                name: "Mobile Second",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                displayTrigger: .builtInOnly
            ),
            ExportedProfile(
                name: "General",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                displayTrigger: .any
            ),
        ])

        let existingTriggers = Set(prefs.profiles.map(\.displayTrigger).filter { $0 != .any })
        let preview = ProfileTransfer.preview(
            doc,
            existingProfileNames: prefs.profiles.map(\.name),
            existingDisplayTriggers: existingTriggers,
            isAppInstalled: { _ in true }
        )

        // Conflicts with existing local profile:
        XCTAssertTrue(preview.profiles[0].willDropConflictingDisplayTrigger)
        // First .builtInOnly in document wins:
        XCTAssertFalse(preview.profiles[1].willDropConflictingDisplayTrigger)
        // Second .builtInOnly in same document is dropped:
        XCTAssertTrue(preview.profiles[2].willDropConflictingDisplayTrigger)
        // .any never conflicts:
        XCTAssertFalse(preview.profiles[3].willDropConflictingDisplayTrigger)

        // Verify 100% parity with actual AppPreferences.importProfiles behavior.
        let imported = prefs.importProfiles(from: doc)
        XCTAssertEqual(imported.count, preview.profiles.count)
        for (entry, created) in zip(preview.profiles, imported) {
            let expectedTrigger: ProfileDisplayTrigger = entry.willDropConflictingDisplayTrigger
                ? .any
                : entry.displayTrigger
            XCTAssertEqual(created.displayTrigger, expectedTrigger)
        }
        XCTAssertEqual(prefs.displayTrigger(for: existingID), .externalDisplay)
    }

    func test_exportAndSanitizedActions_trimFilterBlankAndIterateDeterministically() {
        let safariAction = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")
        let notesAction = HaloAction(label: "Folder", kind: .openFolder, payload: "~/Documents")
        let altSafariAction = HaloAction(label: "Alt", kind: .openURL, payload: "https://alt.example.com")

        let profile = BindingProfile(
            name: "Untrimmed",
            pinnedBundleIDs: ["  com.apple.Safari  ", "   ", nil, nil],
            overflowPinnedBundleIDs: ["\ncom.apple.Notes\t", "   "],
            slotCount: 4
        )
        let actions: [String: [HaloAction]] = [
            "  com.apple.Safari  ": [safariAction],
            "com.apple.Safari": [altSafariAction],
            "com.apple.Notes\n": [notesAction],
            "   ": [safariAction],
        ]

        let exported = ExportedProfile(from: profile, actions: actions)
        // Canonical key "com.apple.Safari" wins over padded "  com.apple.Safari  ", deterministically picking altSafariAction.
        XCTAssertEqual(exported.customActions?.keys.sorted(), ["com.apple.Notes", "com.apple.Safari"])
        XCTAssertEqual(exported.customActions?["com.apple.Safari"]?.map(\.label), ["Alt"])
        XCTAssertEqual(exported.customActions?["com.apple.Notes"]?.map(\.label), ["Folder"])

        // Direct call to sanitizedActionsForExport trims relevantBundleIDs and drops blanks.
        let direct = ProfileTransfer.sanitizedActionsForExport(
            ["  com.apple.Safari ": [safariAction], "   ": [notesAction]],
            relevantBundleIDs: ["   ", "\tcom.apple.Safari\n"]
        )
        XCTAssertEqual(direct?.keys.sorted(), ["com.apple.Safari"])
        XCTAssertEqual(direct?["com.apple.Safari"]?.map(\.label), ["Docs"])

        XCTAssertNil(
            ProfileTransfer.sanitizedActionsForExport(
                ["com.apple.Safari": [safariAction]],
                relevantBundleIDs: ["", "   "]
            )
        )
    }

    // MARK: - Export filename sanitization

    func test_sanitizedExportBasename_handlesNormalIllegalDotfilesAndWhitespace() {
        // Normal names preserved and whitespace/dashes collapsed cleanly.
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("Coding"), "Coding")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("My   Coding\tSetup"), "My Coding Setup")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("Work / Play"), "Work - Play")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("Work///Play"), "Work-Play")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("a---b"), "a-b")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("工作 场景"), "工作 场景")

        // Illegal-character-only inputs fall back cleanly instead of producing empty/dash names.
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("///"), "Halo-Profile")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename(":::"), "Halo-Profile")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("???"), "Halo-Profile")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("\\*?\"<>|"), "Halo-Profile")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("\u{0000}\u{0007}\n"), "Halo-Profile")

        // Leading/trailing dots are stripped so exports never become Finder-hidden dotfiles.
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename(".dev"), "dev")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("..."), "Halo-Profile")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("..hidden..name.."), "hidden..name")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("  . - .dev - .  "), "dev")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename(". . ."), "Halo-Profile")

        // Whitespace-only names and custom fallback (including pathological fallbacks).
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename(""), "Halo-Profile")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("   \t\n  "), "Halo-Profile")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("...", fallback: "Custom-Export"), "Custom-Export")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("...", fallback: ""), "Halo-Profile")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("...", fallback: ".."), "Halo-Profile")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("...", fallback: ".hidden"), "hidden")
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("...", fallback: "a/b"), "a-b")

        // Very long multi-byte Unicode names stay within maxExportBasenameUTF8Bytes (safe under NAME_MAX 255).
        let longCJK = String(repeating: "工作", count: 80) // 480 UTF-8 bytes
        let bounded = ProfileTransfer.sanitizedExportBasename(longCJK)
        XCTAssertFalse(bounded.isEmpty)
        XCTAssertLessThanOrEqual(bounded.utf8.count, ProfileTransfer.maxExportBasenameUTF8Bytes)
        XCTAssertTrue(longCJK.hasPrefix(bounded))
    }

    func test_sanitizedExportBasename_truncatesOnExtendedGraphemeClusterBoundaries() {
        let maxBytes = ProfileTransfer.maxExportBasenameUTF8Bytes

        // Regional indicator flag ("🇺🇸" = 8 UTF-8 bytes): 196 + 8 = 204 > 200 -> drops entire flag, never splits to "🇺".
        let flagPrefix = String(repeating: "a", count: 196)
        let flagResult = ProfileTransfer.sanitizedExportBasename(flagPrefix + "🇺🇸")
        XCTAssertEqual(flagResult, flagPrefix)
        XCTAssertLessThanOrEqual(flagResult.utf8.count, maxBytes)
        XCTAssertFalse(flagResult.unicodeScalars.contains("\u{1F1FA}"))

        // Exact-fit flag (192 + 8 = 200) is kept intact.
        let exactFlagInput = String(repeating: "a", count: 192) + "🇺🇸"
        let exactFlagResult = ProfileTransfer.sanitizedExportBasename(exactFlagInput)
        XCTAssertEqual(exactFlagResult, exactFlagInput)
        XCTAssertEqual(exactFlagResult.utf8.count, maxBytes)

        // ZWJ family emoji ("👨‍👩‍👧‍👦" = 25 UTF-8 bytes): 193 + 25 = 218 > 200 -> no split or dangling ZWJ (\u{200D}).
        let zwjPrefix = String(repeating: "a", count: 193)
        let zwjResult = ProfileTransfer.sanitizedExportBasename(zwjPrefix + "👨‍👩‍👧‍👦")
        XCTAssertEqual(zwjResult, zwjPrefix)
        XCTAssertLessThanOrEqual(zwjResult.utf8.count, maxBytes)
        XCTAssertFalse(zwjResult.unicodeScalars.contains("\u{200D}"))

        // Exact-fit ZWJ family emoji (175 + 25 = 200) is preserved intact, while standalone ZWJ still falls back.
        let exactZWJInput = String(repeating: "a", count: 175) + "👨‍👩‍👧‍👦"
        let exactZWJResult = ProfileTransfer.sanitizedExportBasename(exactZWJInput)
        XCTAssertEqual(exactZWJResult, exactZWJInput)
        XCTAssertEqual(exactZWJResult.utf8.count, maxBytes)
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("\u{200D}"), "Halo-Profile")

        // Skin-tone modifier ("👋🏽" = 8 UTF-8 bytes): 196 + 8 = 204 > 200 -> no stripped modifier leaving bare "👋".
        let skinPrefix = String(repeating: "a", count: 196)
        let skinResult = ProfileTransfer.sanitizedExportBasename(skinPrefix + "👋🏽")
        XCTAssertEqual(skinResult, skinPrefix)
        XCTAssertLessThanOrEqual(skinResult.utf8.count, maxBytes)
        XCTAssertFalse(skinResult.unicodeScalars.contains("\u{1F44B}"))

        // Variation selector ("❤️" = U+2764 + U+FE0F = 6 UTF-8 bytes): 196 + 6 = 202 > 200 -> no bare U+2764.
        let vsPrefix = String(repeating: "a", count: 196)
        let vsResult = ProfileTransfer.sanitizedExportBasename(vsPrefix + "\u{2764}\u{FE0F}")
        XCTAssertEqual(vsResult, vsPrefix)
        XCTAssertLessThanOrEqual(vsResult.utf8.count, maxBytes)
        XCTAssertFalse(vsResult.unicodeScalars.contains("\u{2764}"))

        // NFD combining acute ("e\u{0301}" = 3 UTF-8 bytes): 199 + 3 = 202 > 200 -> no stripped accent leaving bare "e".
        let nfdPrefix = String(repeating: "a", count: 199)
        let nfdResult = ProfileTransfer.sanitizedExportBasename(nfdPrefix + "e\u{0301}")
        XCTAssertEqual(nfdResult, nfdPrefix)
        XCTAssertLessThanOrEqual(nfdResult.utf8.count, maxBytes)
        XCTAssertFalse(nfdResult.hasSuffix("e"))

        // Single oversized grapheme cluster (> 200 UTF-8 bytes) truncates to empty and falls back cleanly.
        let oversizedCluster = "a" + String(repeating: "\u{0301}", count: 120) // 241 UTF-8 bytes, 1 Character
        XCTAssertEqual(oversizedCluster.count, 1)
        XCTAssertGreaterThan(oversizedCluster.utf8.count, maxBytes)

        let defaultFallback = ProfileTransfer.sanitizedExportBasename(oversizedCluster)
        XCTAssertEqual(defaultFallback, "Halo-Profile")
        XCTAssertLessThanOrEqual(defaultFallback.utf8.count, maxBytes)

        let customFallback = ProfileTransfer.sanitizedExportBasename(oversizedCluster, fallback: "Custom-Fallback")
        XCTAssertEqual(customFallback, "Custom-Fallback")
        XCTAssertLessThanOrEqual(customFallback.utf8.count, maxBytes)

        // Even when fallback itself is an oversized single grapheme cluster, falls back to "Halo-Profile".
        let oversizedFallback = ProfileTransfer.sanitizedExportBasename(oversizedCluster, fallback: oversizedCluster)
        XCTAssertEqual(oversizedFallback, "Halo-Profile")
        XCTAssertLessThanOrEqual(oversizedFallback.utf8.count, maxBytes)
    }

    func test_sanitizedExportBasename_preservesRealCompositeZWJEmojisAndStripsAdversarialZWJAndBiDi() {
        let maxBytes = ProfileTransfer.maxExportBasenameUTF8Bytes

        // Real composite ZWJ emojis stay intact both standalone and at exact 200-byte fit,
        // and drop cleanly as whole grapheme clusters when crossing the 200-byte boundary.
        let realCompositeEmojis = [
            "👨‍👩‍👧‍👦",
            "👩‍❤️‍💋‍👨",
            "🏳️‍🌈",
            "👁️‍🗨️",
            "🏴‍☠️",
            "🧑🏻‍💻",
            "❤️‍🔥",
        ]
        for emoji in realCompositeEmojis {
            XCTAssertEqual(ProfileTransfer.sanitizedExportBasename(emoji), emoji)

            let emojiBytes = emoji.utf8.count
            let exactFit = String(repeating: "a", count: maxBytes - emojiBytes) + emoji
            let exactResult = ProfileTransfer.sanitizedExportBasename(exactFit)
            XCTAssertEqual(exactResult, exactFit)
            XCTAssertEqual(exactResult.utf8.count, maxBytes)

            let overflowPrefix = String(repeating: "a", count: maxBytes - emojiBytes + 1)
            let overflowResult = ProfileTransfer.sanitizedExportBasename(overflowPrefix + emoji)
            XCTAssertEqual(overflowResult, overflowPrefix)
            XCTAssertLessThanOrEqual(overflowResult.utf8.count, maxBytes)
            XCTAssertFalse(overflowResult.unicodeScalars.contains("\u{200D}"))
        }

        // Adversarial ZWJ / skin-tone / ASCII-keycap / BiDi inputs must never leak raw ZWJ or BiDi controls.
        let zeroZWJInputs = [
            "/\u{200D}\u{1F3FB}",
            " \u{200D}\u{1F3FB}",
            "a\u{200D}\u{1F3FB}",
            "👩\u{200D}\u{1F3FB}",
            "1\u{200D}💻",
            "a\u{200D}b",
            "a\u{200D}👩",
            "👩\u{200D}a",
            "👩\u{200D}\u{200D}👦",
            "\u{202E}evil",
        ]
        for input in zeroZWJInputs {
            let result = ProfileTransfer.sanitizedExportBasename(input)
            XCTAssertFalse(
                result.unicodeScalars.contains("\u{200D}"),
                "Adversarial input \(input.debugDescription) leaked ZWJ in \(result.debugDescription)"
            )
            XCTAssertFalse(
                result.unicodeScalars.contains("\u{202E}"),
                "Adversarial input \(input.debugDescription) leaked BiDi RLO in \(result.debugDescription)"
            )
        }
        XCTAssertEqual(ProfileTransfer.sanitizedExportBasename("\u{202E}evil"), "evil")

        // Leading or trailing ZWJ attached to a real ZWJ emoji is stripped cleanly without corrupting the emoji.
        let leadingZWJ = ProfileTransfer.sanitizedExportBasename("\u{200D}👨‍👩‍👧")
        XCTAssertEqual(leadingZWJ, "👨‍👩‍👧")
        XCTAssertNotEqual(leadingZWJ.unicodeScalars.first, "\u{200D}")

        let trailingZWJ = ProfileTransfer.sanitizedExportBasename("👨‍👩‍👧\u{200D}")
        XCTAssertEqual(trailingZWJ, "👨‍👩‍👧")
        XCTAssertNotEqual(trailingZWJ.unicodeScalars.last, "\u{200D}")
    }

    // MARK: - Wave-22: runningDockApps preview & action payload validation

    func test_importPreview_runningDockApps_exposesSlotSourceAndSuppressesSpatialMemoryMode() throws {
        let json = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Live Dock",
              "slotCount": 8,
              "slotSource": "runningDockApps",
              "spatialMemoryMode": true,
              "pinnedBundleIDs": [null, null, null, null, null, null, null, null]
            },
            {
              "name": "Muscle",
              "slotCount": 6,
              "slotSource": "usageAndPins",
              "spatialMemoryMode": true,
              "pinnedBundleIDs": ["com.apple.Safari", null, null, null, null, null]
            },
            {
              "name": "Legacy",
              "slotCount": 4,
              "pinnedBundleIDs": [null, null, null, null]
            }
          ]
        }
        """
        let doc = try ProfileTransfer.decode(Data(json.utf8))
        let preview = ProfileTransfer.preview(doc, isAppInstalled: { _ in true })
        XCTAssertEqual(preview.profiles.count, 3)

        let liveDock = preview.profiles[0]
        XCTAssertEqual(liveDock.slotSource, .runningDockApps)
        XCTAssertFalse(
            liveDock.spatialMemoryMode,
            "runningDockApps preview must suppress spatialMemoryMode even when JSON carries spatialMemoryMode: true"
        )
        XCTAssertFalse(doc.profiles[0].makeBindingProfile(name: liveDock.resolvedName).isSpatialMemoryActive)

        let muscle = preview.profiles[1]
        XCTAssertEqual(muscle.slotSource, .usageAndPins)
        XCTAssertTrue(muscle.spatialMemoryMode)
        XCTAssertTrue(doc.profiles[1].makeBindingProfile(name: muscle.resolvedName).isSpatialMemoryActive)

        let legacy = preview.profiles[2]
        XCTAssertEqual(legacy.slotSource, .usageAndPins)
        XCTAssertFalse(legacy.spatialMemoryMode)
    }

    @MainActor
    func test_importSafeActions_rejectsInvalidURLAndShortcutPayloads_consistentlyAcrossPreviewAndImport() throws {
        let json = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Validated",
              "slotCount": 4,
              "pinnedBundleIDs": ["com.apple.Safari", "com.apple.Notes", "com.apple.Finder", null],
              "customActions": {
                "com.apple.Safari": [
                  {"id":"10000000-0000-0000-0000-000000000001","label":"Bare Host","kind":"openURL","payload":"example.com"},
                  {"id":"10000000-0000-0000-0000-000000000002","label":"Empty Host","kind":"openURL","payload":"https://"},
                  {"id":"10000000-0000-0000-0000-000000000003","label":"Bogus Key","kind":"keyboardShortcut","payload":"bogus"},
                  {"id":"10000000-0000-0000-0000-000000000004","label":"Valid Docs","kind":"openURL","payload":"https://example.com/docs"},
                  {"id":"10000000-0000-0000-0000-000000000005","label":"New Tab","kind":"keyboardShortcut","payload":"cmd+t"},
                  {"id":"10000000-0000-0000-0000-000000000006","label":"Daily","kind":"runShortcut","payload":"Daily Note"}
                ],
                "com.apple.Notes": [
                  {"id":"20000000-0000-0000-0000-000000000001","label":"Bad URL","kind":"openURL","payload":"example.com"},
                  {"id":"20000000-0000-0000-0000-000000000002","label":"Bad Shortcut","kind":"keyboardShortcut","payload":"not-a-key"}
                ],
                "com.apple.Finder": [
                  {"id":"30000000-0000-0000-0000-000000000001","label":"Downloads","kind":"openFolder","payload":"~/Downloads"}
                ]
              }
            }
          ]
        }
        """

        let doc = try ProfileTransfer.decode(Data(json.utf8))
        let exported = try XCTUnwrap(doc.profiles.first)
        XCTAssertEqual(
            exported.customActions?["com.apple.Safari"]?.map(\.label),
            ["Valid Docs", "New Tab", "Daily"]
        )
        XCTAssertNil(exported.customActions?["com.apple.Notes"])
        XCTAssertEqual(exported.customActions?["com.apple.Finder"]?.map(\.label), ["Downloads"])

        // Direct importSafeActions call matches decode behavior.
        let direct = ProfileTransfer.importSafeActions([
            "com.apple.Safari": [
                HaloAction(label: "Bad1", kind: .openURL, payload: "example.com"),
                HaloAction(label: "Bad2", kind: .openURL, payload: "https://"),
                HaloAction(label: "Bad3", kind: .keyboardShortcut, payload: "bogus"),
                HaloAction(label: "Good URL", kind: .openURL, payload: "obsidian://open?vault=Main"),
                HaloAction(label: "Good Key", kind: .keyboardShortcut, payload: "cmd+shift+n"),
                HaloAction(label: "Good Folder", kind: .openFolder, payload: "~/Desktop"),
            ],
            "com.apple.Notes": [
                HaloAction(label: "Only Bad", kind: .keyboardShortcut, payload: "bogus"),
            ],
        ])
        XCTAssertEqual(direct?["com.apple.Safari"]?.map(\.label), ["Good URL", "Good Key", "Good Folder"])
        XCTAssertNil(direct?["com.apple.Notes"])

        // Preview counts and actual import counts stay 100% consistent.
        let preview = ProfileTransfer.preview(doc, isAppInstalled: { _ in true })
        XCTAssertEqual(preview.profiles[0].customActionCount, 4)
        XCTAssertEqual(preview.totalCustomActionCount, 4)
        XCTAssertEqual(preview.actionBreakdown, ActionImportBreakdown(willAddCount: 4, skippedExistingCount: 0))

        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.importProfiles(from: doc)
        let totalImported = prefs.allActionBindings.values.reduce(0) { $0 + $1.count }
        XCTAssertEqual(totalImported, preview.actionBreakdown.willAddCount)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari").map(\.label), ["Valid Docs", "New Tab", "Daily"])
        XCTAssertTrue(prefs.actions(forBundleID: "com.apple.Notes").isEmpty)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder").map(\.label), ["Downloads"])
    }

    // MARK: - Referenced bundle IDs extraction

    func test_referencedBundleIDs_collectsAllFiveFields_deduplicatesFirstSeen_andSortsDictionaryKeys() {
        let color = IdentityColor(lightness: 0.70, chroma: 0.16, hue: 210)
        let action = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")

        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Primary",
                slotCount: 4,
                pinnedBundleIDs: ["  com.apple.Safari  ", nil, "   ", "com.apple.Notes"],
                overflowPins: ["\ncom.apple.Terminal\t", "com.apple.Safari", "   "],
                identityOverrides: [
                    "com.zeta.Override": color,
                    "com.apple.Notes": color,
                    "com.alpha.Override": color,
                    "  com.mid.Override  ": color,
                    "   ": color,
                ],
                triggerBundleIDs: ["com.apple.dt.Xcode", "com.apple.Terminal", "  \n "],
                customActions: [
                    "com.zeta.Action": [action],
                    "com.alpha.Action": [action],
                    "com.apple.dt.Xcode": [action],
                    "  com.mid.Action\t": [action],
                    "   ": [action],
                ]
            ),
            ExportedProfile(
                name: "Secondary",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Safari", "com.second.Pin", nil, nil],
                overflowPins: ["com.second.Overflow", "com.alpha.Override"],
                identityOverrides: [
                    "com.second.ZOverride": color,
                    "com.second.AOverride": color,
                ],
                triggerBundleIDs: nil,
                customActions: nil
            ),
        ])

        let expected = [
            // Profile 1: pinned -> overflow -> triggers -> sorted identityOverrides -> sorted customActions
            "com.apple.Safari",
            "com.apple.Notes",
            "com.apple.Terminal",
            "com.apple.dt.Xcode",
            "com.alpha.Override",
            "com.mid.Override",
            "com.zeta.Override",
            "com.alpha.Action",
            "com.mid.Action",
            "com.zeta.Action",
            // Profile 2: only unseen bundle IDs in first-seen order
            "com.second.Pin",
            "com.second.Overflow",
            "com.second.AOverride",
            "com.second.ZOverride",
        ]

        // Repeat across iterations to confirm dictionary key sorting keeps output 100% deterministic.
        for _ in 0..<20 {
            XCTAssertEqual(ProfileTransfer.referencedBundleIDs(in: doc), expected)
        }
    }

    func test_referencedBundleIDs_emptyDocumentAndBlankProfile_returnsEmptyArray() {
        let emptyDoc = ProfileTransferDocument(profiles: [])
        XCTAssertEqual(ProfileTransfer.referencedBundleIDs(in: emptyDoc), [])

        let blankProfileDoc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Empty",
                slotCount: 4,
                pinnedBundleIDs: [nil, "   ", "\t\n", nil],
                overflowPins: ["", "   "],
                identityOverrides: ["   ": IdentityColor(lightness: 0.6, chroma: 0.1, hue: 180)],
                triggerBundleIDs: ["", " \n "],
                customActions: ["   ": [HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com")]]
            ),
        ])
        XCTAssertEqual(ProfileTransfer.referencedBundleIDs(in: blankProfileDoc), [])
    }

    // MARK: - Duplicate and default profile naming

    func test_uniqueProfileName_deduplicatesRepeatedCopyChainsAndCaseWhitespaceCollisions() {
        var names = ["Default", "Work"]
        let firstCopy = ProfileTransfer.uniqueProfileName(base: "Work copy", existingNames: names)
        XCTAssertEqual(firstCopy, "Work copy")
        names.append(firstCopy)

        let secondCopy = ProfileTransfer.uniqueProfileName(base: "Work copy", existingNames: names)
        XCTAssertEqual(secondCopy, "Work copy (2)")
        names.append(secondCopy)

        let thirdCopy = ProfileTransfer.uniqueProfileName(base: "Work copy", existingNames: names)
        XCTAssertEqual(thirdCopy, "Work copy (3)")

        // Case-insensitive and leading/trailing whitespace collisions still increment cleanly.
        XCTAssertEqual(
            ProfileTransfer.uniqueProfileName(
                base: "  Work copy  ",
                existingNames: ["  work copy ", "WORK COPY (2)"]
            ),
            "Work copy (3)"
        )
    }

    func test_nextDefaultProfileName_handlesProgressionGapsCaseCollisionsAndLocalization() {
        let englishFormat: (Int) -> String = { "Profile \($0)" }

        // Empty list starts at 1.
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(existingNames: [], format: englishFormat),
            "Profile 1"
        )

        // Normal progression from single Default profile -> Profile 2.
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(existingNames: ["Default"], format: englishFormat),
            "Profile 2"
        )

        // Gap collision: Default + Profile 3 (after deleting Profile 2) -> count + 1 == 3 is taken -> Profile 4.
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(existingNames: ["Default", "Profile 3"], format: englishFormat),
            "Profile 4"
        )

        // Multiple consecutive collisions skip past all occupied slots.
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(
                existingNames: ["Default", "Profile 3", "Profile 4"],
                format: englishFormat
            ),
            "Profile 5"
        )

        // Case-insensitive and whitespace-trimmed collision.
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(existingNames: ["  profile 2  "], format: englishFormat),
            "Profile 3"
        )
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(existingNames: ["Default", "profile 3"], format: englishFormat),
            "Profile 4"
        )

        // Localized zh-Hans format.
        let zhFormat: (Int) -> String = { "配置方案 \($0)" }
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(existingNames: ["默认"], format: zhFormat),
            "配置方案 2"
        )
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(existingNames: ["默认", "配置方案 3"], format: zhFormat),
            "配置方案 4"
        )

        // Constant format closure terminates cleanly via uniqueProfileName fallback.
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(existingNames: ["Default", "Custom"], format: { _ in "Custom" }),
            "Custom (2)"
        )
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(
                existingNames: ["Default", "Custom", "Custom (2)"],
                format: { _ in "  Custom  " }
            ),
            "Custom (3)"
        )

        // Blank / whitespace-only format closure falls back to non-empty "Profile" series.
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(existingNames: ["Default"], format: { _ in "   \n " }),
            "Profile"
        )
        XCTAssertEqual(
            ProfileTransfer.nextDefaultProfileName(existingNames: ["Default", "Profile"], format: { _ in "" }),
            "Profile (2)"
        )
    }

    // MARK: - Multi-round percent-decode privacy guard & batched action import

    func test_sanitizedActionsForExport_stripsMultiEncodedUserPathsAndPreservesCleanDeepLinks() throws {
        let bundle = "com.apple.Finder"
        let leakyVectors: [(label: String, payload: String, home: String)] = [
            (
                "Double-encoded /Users path",
                "obsidian://open?path=%252FUsers%252Falice%252FNotes",
                "/Users/alice"
            ),
            (
                "Triple-encoded /Users path",
                "obsidian://open?path=%25252FUsers%25252Falice%25252FNotes",
                "/Users/alice"
            ),
            (
                "Double-encoded file URL in query",
                "vscode://open?target=file%253A%252F%252F%252FUsers%252Falice%252Frepo",
                "/Users/alice"
            ),
            (
                "Double-encoded /private/Users path",
                "obsidian://open?path=%252Fprivate%252FUsers%252Fbob%252FVault",
                "/Users/alice"
            ),
            (
                "Double-encoded custom home directory",
                "obsidian://open?path=%252FVolumes%252FData%252Falice%252FNotes",
                "/Volumes/Data/alice"
            ),
            (
                "Double-encoded path with literal %25 elsewhere",
                "obsidian://open?path=%252FUsers%252Falice%252FNotes&note=50%25",
                "/Users/alice"
            ),
            (
                "Single-encoded path with invalid %ZZ elsewhere",
                "obsidian://open?path=%2FUsers%2Falice%2FNotes&q=%ZZ",
                "/Users/alice"
            ),
            (
                "Double-encoded path with trailing bare %",
                "obsidian://open?path=%252FUsers%252Falice&trail=100%",
                "/Users/alice"
            ),
            (
                "Multi-byte UTF-8 encoded user path",
                "obsidian://open?path=%252FUsers%252F%E5%BC%A0%E4%B8%89%252FNotes&note=50%25",
                "/Users/张三"
            ),
        ]

        for vector in leakyVectors {
            let action = HaloAction(label: vector.label, kind: .openURL, payload: vector.payload)
            let sanitized = ProfileTransfer.sanitizedActionsForExport(
                [bundle: [action]],
                relevantBundleIDs: [bundle],
                homeDirectoryPath: vector.home
            )
            XCTAssertNil(
                sanitized,
                "multi-encoded privacy vector '\(vector.label)' (\(vector.payload)) must be stripped on export"
            )
        }

        let cleanActions: [HaloAction] = [
            HaloAction(label: "Obsidian vault", kind: .openURL, payload: "obsidian://open?vault=Work"),
            HaloAction(label: "Users guide", kind: .openURL, payload: "https://example.com/users-guide"),
            HaloAction(label: "Query with about scheme", kind: .openURL, payload: "https://example.com/?next=about:blank"),
        ]
        for action in cleanActions {
            let sanitized = try XCTUnwrap(
                ProfileTransfer.sanitizedActionsForExport(
                    [bundle: [action]],
                    relevantBundleIDs: [bundle],
                    homeDirectoryPath: "/Users/alice"
                ),
                "clean deep link '\(action.label)' must be preserved on export"
            )
            XCTAssertEqual(sanitized[bundle], [action])
        }

        // Direct helper checks: lenient UTF-8 decoding, bare %/%ZZ tolerance, and early convergence.
        XCTAssertEqual(
            ProfileTransfer.lenientPercentDecode("obsidian://open?path=%2FUsers%2F%E5%BC%A0%E4%B8%89&q=%ZZ&end=100%"),
            "obsidian://open?path=/Users/张三&q=%ZZ&end=100%"
        )
        XCTAssertEqual(
            ProfileTransfer.percentDecodingCandidates(for: "obsidian://open?vault=Work"),
            ["obsidian://open?vault=Work"]
        )
        XCTAssertEqual(
            ProfileTransfer.percentDecodingCandidates(for: "%252FUsers%252Falice&note=50%25"),
            [
                "%252FUsers%252Falice&note=50%25",
                "%2FUsers%2Falice&note=50%",
                "/Users/alice&note=50%",
            ]
        )
    }

    @MainActor
    func test_importProfiles_batchesMultiAppCustomActionsIntoSingleNotification() {
        let defaults = makeIsolatedDefaults()
        let prefs = AppPreferences(defaults: defaults)
        // Warm caches before measuring notifications so only import writes are counted.
        _ = prefs.profiles
        _ = prefs.allActionBindings

        let finderAction = HaloAction(label: "Downloads", kind: .openFolder, payload: "~/Downloads")
        let safariAction = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com/docs")
        let xcodeAction = HaloAction(label: "Build", kind: .keyboardShortcut, payload: "cmd+b")
        let notesAction = HaloAction(label: "Daily", kind: .runShortcut, payload: "Daily Note")

        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Batched",
                slotCount: 4,
                pinnedBundleIDs: [
                    "com.apple.Finder",
                    "com.apple.Safari",
                    "com.apple.dt.Xcode",
                    "com.apple.Notes",
                ],
                customActions: [
                    "com.apple.Finder": [finderAction],
                    "com.apple.Safari": [safariAction],
                    "com.apple.dt.Xcode": [xcodeAction],
                    "com.apple.Notes": [notesAction],
                ]
            ),
        ])

        var changeCount = 0
        let token = prefs.objectWillChange.sink { changeCount += 1 }
        defer { token.cancel() }

        let imported = prefs.importProfiles(from: doc)
        XCTAssertEqual(imported.count, 1)
        // 1 notification for appendProfiles + 1 batched notification for all 4 apps' custom actions (not 1 + 4 = 5).
        XCTAssertEqual(changeCount, 2)

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Finder"), [finderAction])
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Safari"), [safariAction])
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.dt.Xcode"), [xcodeAction])
        XCTAssertEqual(reloaded.actions(forBundleID: "com.apple.Notes"), [notesAction])
    }

    // MARK: - Batch 128 / Wave-49: Canonical keys beat whitespace-padded duplicates

    func test_sanitizedActionsAndImportSafeActions_preferCanonicalKeysAndFallbackWhenStripped() throws {
        let canonicalAction = HaloAction(label: "Canonical", kind: .openURL, payload: "https://example.com/canonical")
        let leadingPaddedAction = HaloAction(label: "LeadingPadded", kind: .openURL, payload: "https://example.com/leading")
        let trailingPaddedAction = HaloAction(label: "TrailingPadded", kind: .openURL, payload: "https://example.com/trailing")
        let strippedScript = HaloAction(label: "Evil", kind: .appleScript, payload: "beep")

        for _ in 0..<20 {
            let exported = try XCTUnwrap(ProfileTransfer.sanitizedActionsForExport(
                [
                    " com.apple.Safari ": [leadingPaddedAction],
                    "com.apple.Safari ": [trailingPaddedAction],
                    "com.apple.Safari": [canonicalAction],
                ],
                relevantBundleIDs: ["com.apple.Safari"],
                homeDirectoryPath: fakeHome
            ))
            XCTAssertEqual(exported["com.apple.Safari"]?.map(\.label), ["Canonical"])

            let imported = try XCTUnwrap(ProfileTransfer.importSafeActions([
                " com.apple.Safari ": [leadingPaddedAction],
                "com.apple.Safari ": [trailingPaddedAction],
                "com.apple.Safari": [canonicalAction],
            ]))
            XCTAssertEqual(imported["com.apple.Safari"]?.map(\.label), ["Canonical"])
        }

        // JSON decode of `.haloprofile` also prefers canonical over leading/trailing padded keys.
        let json = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "CanonicalWins",
              "slotCount": 4,
              "pinnedBundleIDs": ["com.apple.Safari", null, null, null],
              "customActions": {
                " com.apple.Safari ": [
                  {"id":"40000000-0000-0000-0000-000000000001","label":"LeadingPadded","kind":"openURL","payload":"https://example.com/leading"}
                ],
                "com.apple.Safari": [
                  {"id":"40000000-0000-0000-0000-000000000002","label":"Canonical","kind":"openURL","payload":"https://example.com/canonical"}
                ],
                "com.apple.Safari ": [
                  {"id":"40000000-0000-0000-0000-000000000003","label":"TrailingPadded","kind":"openURL","payload":"https://example.com/trailing"}
                ]
              }
            }
          ]
        }
        """
        let doc = try ProfileTransfer.decode(Data(json.utf8))
        XCTAssertEqual(doc.profiles.first?.customActions?["com.apple.Safari"]?.map(\.label), ["Canonical"])

        // When canonical key's actions are all stripped/invalid, padded fallback is still used cleanly.
        let exportFallback = try XCTUnwrap(ProfileTransfer.sanitizedActionsForExport(
            [
                "com.apple.Safari": [strippedScript],
                " com.apple.Safari ": [leadingPaddedAction],
            ],
            relevantBundleIDs: ["com.apple.Safari"],
            homeDirectoryPath: fakeHome
        ))
        XCTAssertEqual(exportFallback["com.apple.Safari"]?.map(\.label), ["LeadingPadded"])

        let importFallback = try XCTUnwrap(ProfileTransfer.importSafeActions([
            "com.apple.Safari": [strippedScript],
            " com.apple.Safari ": [leadingPaddedAction],
        ]))
        XCTAssertEqual(importFallback["com.apple.Safari"]?.map(\.label), ["LeadingPadded"])
    }

    // MARK: - Batch 132 / Wave-51: Preview missing apps in overrides/actions & canonical identityOverrides

    @MainActor
    func test_importPreview_detectsMissingAppsOnlyInIdentityOverridesAndCustomActions() throws {
        let overrideColor = IdentityColor(lightness: 0.64, chroma: 0.17, hue: 220)
        let action = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com/docs")
        let installed: Set<String> = ["com.apple.Safari", "com.apple.Notes"]

        // 1. Uninstalled app appears ONLY in identityOverrides (sorted deterministically).
        let overrideOnlyDoc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "OverridesOnly",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
                identityOverrides: [
                    "com.missing.ZetaOverride": overrideColor,
                    "com.missing.AlphaOverride": overrideColor,
                    "com.apple.Notes": overrideColor,
                ]
            ),
        ])

        let overridePreview = ProfileTransfer.preview(
            overrideOnlyDoc,
            isAppInstalled: { installed.contains($0) }
        )
        XCTAssertTrue(overridePreview.hasMissingApps)
        XCTAssertEqual(overridePreview.allMissingBundleIDs, ["com.missing.AlphaOverride", "com.missing.ZetaOverride"])
        XCTAssertEqual(overridePreview.profiles[0].missingBundleIDs, ["com.missing.AlphaOverride", "com.missing.ZetaOverride"])
        XCTAssertEqual(overridePreview.profiles[0].installedBundleIDs, ["com.apple.Safari", "com.apple.Notes"])

        let prefsSkipOverrides = AppPreferences(defaults: makeIsolatedDefaults())
        prefsSkipOverrides.importProfiles(from: overrideOnlyDoc, skipMissingApps: { installed.contains($0) })
        XCTAssertEqual(prefsSkipOverrides.activeProfile.identityOverrides.keys.sorted(), ["com.apple.Notes"])

        let prefsKeepOverrides = AppPreferences(defaults: makeIsolatedDefaults())
        prefsKeepOverrides.importProfiles(from: overrideOnlyDoc)
        XCTAssertEqual(
            prefsKeepOverrides.activeProfile.identityOverrides.keys.sorted(),
            ["com.apple.Notes", "com.missing.AlphaOverride", "com.missing.ZetaOverride"]
        )

        // 2. Uninstalled app appears ONLY in customActions (sorted deterministically).
        let actionOnlyDoc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "ActionsOnly",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
                customActions: [
                    "com.missing.ZetaAction": [action],
                    "com.missing.AlphaAction": [action],
                    "com.apple.Notes": [action],
                ]
            ),
        ])

        let actionPreview = ProfileTransfer.preview(
            actionOnlyDoc,
            isAppInstalled: { installed.contains($0) }
        )
        XCTAssertTrue(actionPreview.hasMissingApps)
        XCTAssertEqual(actionPreview.allMissingBundleIDs, ["com.missing.AlphaAction", "com.missing.ZetaAction"])
        XCTAssertEqual(actionPreview.profiles[0].missingBundleIDs, ["com.missing.AlphaAction", "com.missing.ZetaAction"])
        XCTAssertEqual(actionPreview.profiles[0].installedBundleIDs, ["com.apple.Safari", "com.apple.Notes"])

        let prefsSkipActions = AppPreferences(defaults: makeIsolatedDefaults())
        prefsSkipActions.importProfiles(from: actionOnlyDoc, skipMissingApps: { installed.contains($0) })
        XCTAssertEqual(prefsSkipActions.actions(forBundleID: "com.apple.Notes"), [action])
        XCTAssertTrue(prefsSkipActions.actions(forBundleID: "com.missing.AlphaAction").isEmpty)
        XCTAssertTrue(prefsSkipActions.actions(forBundleID: "com.missing.ZetaAction").isEmpty)

        let prefsKeepActions = AppPreferences(defaults: makeIsolatedDefaults())
        prefsKeepActions.importProfiles(from: actionOnlyDoc)
        XCTAssertEqual(prefsKeepActions.actions(forBundleID: "com.apple.Notes"), [action])
        XCTAssertEqual(prefsKeepActions.actions(forBundleID: "com.missing.AlphaAction"), [action])
        XCTAssertEqual(prefsKeepActions.actions(forBundleID: "com.missing.ZetaAction"), [action])
    }

    func test_exportedProfile_identityOverrides_prefersCanonicalKeyOverLeadingAndTrailingWhitespace() throws {
        let c1 = IdentityColor(lightness: 0.55, chroma: 0.14, hue: 30)
        let c2 = IdentityColor(lightness: 0.65, chroma: 0.18, hue: 150)
        let c3 = IdentityColor(lightness: 0.75, chroma: 0.12, hue: 270)

        for _ in 0..<20 {
            let direct = ExportedProfile(
                name: "Canonical",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                identityOverrides: [
                    " com.a ": c1,
                    "com.a": c2,
                    "com.a ": c3,
                    "   ": c1,
                ]
            )
            XCTAssertEqual(direct.identityOverrides, ["com.a": c2])
        }

        // JSON decode also preserves canonical "com.a" even when trailing-whitespace duplicate sorts after it.
        let json = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "CanonicalJSON",
              "slotCount": 4,
              "pinnedBundleIDs": [null, null, null, null],
              "identityOverrides": {
                " com.a ": {"lightness": 0.55, "chroma": 0.14, "hue": 30},
                "com.a": {"lightness": 0.65, "chroma": 0.18, "hue": 150},
                "com.a ": {"lightness": 0.75, "chroma": 0.12, "hue": 270},
                "   ": {"lightness": 0.55, "chroma": 0.14, "hue": 30}
              }
            }
          ]
        }
        """
        let doc = try ProfileTransfer.decode(Data(json.utf8))
        let decodedProfile = try XCTUnwrap(doc.profiles.first)
        XCTAssertEqual(decodedProfile.identityOverrides, ["com.a": c2])
    }

    // MARK: - Batch 141 / Wave-56: Lexical dot/dotdot normalization for .openFolder export privacy

    func test_sanitizedActions_openFolder_lexicalNormalizationStripsHomeEscapesAndNormalizesSafePaths() throws {
        // Traversal paths escaping the user's home or reaching sibling accounts must all be stripped.
        let escapingPayloads = [
            "/Users/alice/../bob/Secrets",
            "~/../bob/Secrets",
            "~/Work/../../bob/Notes",
            "/Users/alice/a/../../bob/Secrets",
            "~/..",
        ]
        for (idx, payload) in escapingPayloads.enumerated() {
            let actions: [String: [HaloAction]] = [
                "com.apple.Finder": [
                    HaloAction(label: "Escape \(idx)", kind: .openFolder, payload: payload),
                ],
            ]
            let sanitized = ProfileTransfer.sanitizedActionsForExport(
                actions,
                relevantBundleIDs: ["com.apple.Finder"],
                homeDirectoryPath: fakeHome
            )
            XCTAssertNil(
                sanitized,
                "Expected escaping openFolder path '\(payload)' to be stripped during export"
            )
        }

        // In-home lexical '.' and '..' segments normalize cleanly to canonical '~/...' or '~'.
        let safeCases: [(input: String, expected: String)] = [
            ("/Users/alice/./Downloads", "~/Downloads"),
            ("/Users/alice/Downloads/../Desktop", "~/Desktop"),
            ("~/Work/./Notes/../Docs", "~/Work/Docs"),
            ("~/Work/..", "~"),
        ]
        for (idx, pair) in safeCases.enumerated() {
            let actions: [String: [HaloAction]] = [
                "com.apple.Finder": [
                    HaloAction(label: "Safe \(idx)", kind: .openFolder, payload: pair.input),
                ],
            ]
            let sanitized = try XCTUnwrap(
                ProfileTransfer.sanitizedActionsForExport(
                    actions,
                    relevantBundleIDs: ["com.apple.Finder"],
                    homeDirectoryPath: fakeHome
                ),
                "Expected safe openFolder path '\(pair.input)' to survive export"
            )
            XCTAssertEqual(
                sanitized["com.apple.Finder"]?.map(\.payload),
                [pair.expected],
                "Unexpected normalized payload for '\(pair.input)'"
            )
        }
    }

    // MARK: - Batch 145 / Wave-58: Spatial Memory export/import parity with isSpatialMemoryActive

    func test_exportProfile_omitsDormantSpatialMemoryModeWhenSlotSourceIsRunningDockApps() throws {
        let dockWithDormantFlag = BindingProfile(
            name: "Dock Live",
            pinnedBundleIDs: Array(repeating: nil, count: 4),
            slotCount: 4,
            slotSource: .runningDockApps,
            spatialMemoryMode: true
        )
        XCTAssertFalse(dockWithDormantFlag.isSpatialMemoryActive)

        let usageWithSpatial = BindingProfile(
            name: "Spatial Pins",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            slotCount: 4,
            slotSource: .usageAndPins,
            spatialMemoryMode: true
        )
        XCTAssertTrue(usageWithSpatial.isSpatialMemoryActive)

        let data = try ProfileTransfer.encode(
            profiles: [dockWithDormantFlag, usageWithSpatial],
            exportedAt: nil
        )
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rawProfiles = try XCTUnwrap(json["profiles"] as? [[String: Any]])
        XCTAssertNil(
            rawProfiles[0]["spatialMemoryMode"],
            "dormant spatialMemoryMode on a .runningDockApps profile must not leak into exported JSON"
        )
        XCTAssertEqual(rawProfiles[1]["spatialMemoryMode"] as? Bool, true)

        let decoded = try ProfileTransfer.decode(data)
        XCTAssertNil(decoded.profiles[0].spatialMemoryMode)
        XCTAssertEqual(decoded.profiles[0].slotSource, .runningDockApps)
        XCTAssertEqual(decoded.profiles[1].spatialMemoryMode, true)
        XCTAssertNil(decoded.profiles[1].slotSource)
    }

    @MainActor
    func test_importAndPreview_gateSpatialMemoryModeOnUsageAndPinsSlotSource() throws {
        // Crafted JSON carrying spatialMemoryMode: true on both .runningDockApps and .usageAndPins.
        let craftedJSON = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Dock Crafted",
              "slotCount": 4,
              "pinnedBundleIDs": [null, null, null, null],
              "slotSource": "runningDockApps",
              "spatialMemoryMode": true
            },
            {
              "name": "Usage Crafted",
              "slotCount": 4,
              "pinnedBundleIDs": ["com.apple.Safari", null, null, null],
              "slotSource": "usageAndPins",
              "spatialMemoryMode": true
            },
            {
              "name": "Implicit Usage Crafted",
              "slotCount": 4,
              "pinnedBundleIDs": ["com.apple.Terminal", null, null, null],
              "spatialMemoryMode": true
            }
          ]
        }
        """
        let doc = try ProfileTransfer.decode(Data(craftedJSON.utf8))
        let preview = ProfileTransfer.preview(doc, isAppInstalled: { _ in true })

        XCTAssertEqual(preview.profiles.count, 3)
        XCTAssertEqual(preview.profiles[0].slotSource, .runningDockApps)
        XCTAssertFalse(preview.profiles[0].spatialMemoryMode)
        XCTAssertEqual(preview.profiles[1].slotSource, .usageAndPins)
        XCTAssertTrue(preview.profiles[1].spatialMemoryMode)
        XCTAssertEqual(preview.profiles[2].slotSource, .usageAndPins)
        XCTAssertTrue(preview.profiles[2].spatialMemoryMode)

        let dockMaterialized = doc.profiles[0].makeBindingProfile(name: "Dock Crafted")
        XCTAssertEqual(dockMaterialized.slotSource, .runningDockApps)
        XCTAssertFalse(
            dockMaterialized.spatialMemoryMode,
            "makeBindingProfile must match ProfileImportPreview and clear spatialMemoryMode for .runningDockApps"
        )
        XCTAssertFalse(dockMaterialized.isSpatialMemoryActive)

        let usageMaterialized = doc.profiles[1].makeBindingProfile(name: "Usage Crafted")
        XCTAssertEqual(usageMaterialized.slotSource, .usageAndPins)
        XCTAssertTrue(usageMaterialized.spatialMemoryMode)
        XCTAssertTrue(usageMaterialized.isSpatialMemoryActive)

        let implicitMaterialized = doc.profiles[2].makeBindingProfile(name: "Implicit Usage Crafted")
        XCTAssertEqual(implicitMaterialized.slotSource, .usageAndPins)
        XCTAssertTrue(implicitMaterialized.spatialMemoryMode)
        XCTAssertTrue(implicitMaterialized.isSpatialMemoryActive)

        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let imported = prefs.importProfiles(from: doc)
        XCTAssertEqual(imported.count, 3)
        XCTAssertFalse(imported[0].spatialMemoryMode)
        XCTAssertTrue(imported[1].spatialMemoryMode)
        XCTAssertTrue(imported[2].spatialMemoryMode)
    }

    // MARK: - Batch 161 / Wave-66: Whitespace normalization parity for Bundle IDs

    func test_actionBreakdownAndRestorableActions_normalizeWhitespacePaddedExistingBundleIDs() {
        let safariAction1 = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com/docs")
        let safariAction2 = HaloAction(label: "New Tab", kind: .keyboardShortcut, payload: "cmd+t")
        let finderAction = HaloAction(label: "Downloads", kind: .openFolder, payload: "~/Downloads")
        let notesAction = HaloAction(label: "Daily", kind: .runShortcut, payload: "Daily Note")
        let localSafariAction = HaloAction(label: "Local", kind: .openURL, payload: "https://local.example")

        let profile1 = ExportedProfile(
            name: "First",
            slotCount: 4,
            pinnedBundleIDs: ["com.apple.Safari", "com.apple.Finder", nil, nil],
            customActions: [
                "com.apple.Safari": [safariAction1, safariAction2],
                "com.apple.Finder": [finderAction],
            ]
        )
        let profile2 = ExportedProfile(
            name: "Second",
            slotCount: 4,
            pinnedBundleIDs: ["com.apple.Safari", "com.apple.Notes", nil, nil],
            customActions: [
                "com.apple.Safari": [safariAction1],
                "com.apple.Notes": [notesAction],
            ]
        )
        let doc = ProfileTransferDocument(profiles: [profile1, profile2])

        // Whitespace-padded and blank entries in existingActionBundleIDs match canonical action keys.
        let paddedExistingIDs: Set<String> = ["  com.apple.Safari \n", "\t", "   "]
        let profileBreakdown = ProfileTransfer.actionBreakdown(
            for: profile1.customActions,
            existingActionBundleIDs: paddedExistingIDs
        )
        XCTAssertEqual(profileBreakdown, ActionImportBreakdown(willAddCount: 1, skippedExistingCount: 2))

        let documentBreakdown = ProfileTransfer.actionBreakdown(
            in: doc,
            existingActionBundleIDs: paddedExistingIDs
        )
        XCTAssertEqual(documentBreakdown, ActionImportBreakdown(willAddCount: 2, skippedExistingCount: 2))

        let preview = ProfileTransfer.preview(
            doc,
            existingActionBundleIDs: paddedExistingIDs,
            isAppInstalled: { _ in true }
        )
        XCTAssertEqual(preview.profiles[0].actionBreakdown, ActionImportBreakdown(willAddCount: 1, skippedExistingCount: 2))
        XCTAssertEqual(preview.profiles[1].actionBreakdown, ActionImportBreakdown(willAddCount: 1, skippedExistingCount: 1))
        XCTAssertEqual(preview.actionBreakdown, ActionImportBreakdown(willAddCount: 2, skippedExistingCount: 2))

        // Whitespace-padded non-empty keys in `existing` protect local actions; empty-list and blank keys do not.
        let restored = ProfileTransfer.restorableActions(
            in: doc,
            existing: [
                "  com.apple.Safari\t\n": [localSafariAction],
                "com.apple.Safari": [],
                " com.apple.Finder ": [],
                "   ": [localSafariAction],
            ]
        )
        XCTAssertNil(restored["com.apple.Safari"])
        XCTAssertEqual(restored["com.apple.Finder"], [finderAction])
        XCTAssertEqual(restored["com.apple.Notes"], [notesAction])
        XCTAssertEqual(restored.keys.sorted(), ["com.apple.Finder", "com.apple.Notes"])
    }

    @MainActor
    func test_importProfiles_detectsConflictingWhitespacePaddedExistingTriggers() throws {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        let existingProfile = BindingProfile(
            name: "Existing",
            pinnedBundleIDs: ["com.apple.dt.Xcode", nil, nil, nil],
            slotCount: 4,
            triggerBundleIDs: ["  com.apple.dt.Xcode \n", "   ", "\tcom.apple.Terminal  "]
        )
        prefs.appendProfiles([existingProfile], switchingToFirst: false)

        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Imported",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.dt.Xcode", "com.apple.Safari", nil, nil],
                triggerBundleIDs: ["com.apple.dt.Xcode", "com.apple.Terminal", "com.apple.Safari"]
            ),
        ])

        let imported = prefs.importProfiles(from: doc)
        let created = try XCTUnwrap(imported.first)
        XCTAssertEqual(created.triggerBundleIDs, ["com.apple.Safari"])
    }

    // MARK: - Batch 163 / Wave-67: Block applescript:// openURL actions on profile import

    func test_importStripsAppleScriptURLActionsFromProfileAndPreview() throws {
        let appleScriptURL = "applescript://com.apple.scripteditor?action=new&script=do%20shell%20script%20%22id%22"
        let mixedCaseURL = "AppleScript://com.apple.scripteditor?action=new&script=beep"
        let safeURL = "https://example.com/docs"

        let rawMap: [String: [HaloAction]] = [
            "com.apple.Safari": [
                HaloAction(label: "Crafted Lowercase", kind: .openURL, payload: appleScriptURL),
                HaloAction(label: "Crafted Mixed", kind: .openURL, payload: mixedCaseURL),
                HaloAction(label: "Safe Docs", kind: .openURL, payload: safeURL),
            ],
            "com.apple.Finder": [
                HaloAction(label: "Only Script URL", kind: .openURL, payload: appleScriptURL),
            ],
        ]

        let sanitized = try XCTUnwrap(ProfileTransfer.importSafeActions(rawMap))
        XCTAssertEqual(sanitized["com.apple.Safari"]?.map(\.payload), [safeURL])
        XCTAssertNil(sanitized["com.apple.Finder"])

        let craftedJSON = """
        {
          "schemaVersion": 1,
          "profiles": [
            {
              "name": "Crafted AppleScript URL",
              "slotCount": 4,
              "pinnedBundleIDs": ["com.apple.Safari", "com.apple.Finder", null, null],
              "customActions": {
                "com.apple.Safari": [
                  {
                    "id": "11111111-1111-1111-1111-111111111111",
                    "label": "Crafted Lowercase",
                    "kind": "openURL",
                    "payload": "applescript://com.apple.scripteditor?action=new&script=do%20shell%20script%20%22id%22"
                  },
                  {
                    "id": "22222222-2222-2222-2222-222222222222",
                    "label": "Crafted Mixed",
                    "kind": "openURL",
                    "payload": "AppleScript://com.apple.scripteditor?action=new&script=beep"
                  },
                  {
                    "id": "33333333-3333-3333-3333-333333333333",
                    "label": "Safe Docs",
                    "kind": "openURL",
                    "payload": "https://example.com/docs"
                  }
                ],
                "com.apple.Finder": [
                  {
                    "id": "44444444-4444-4444-4444-444444444444",
                    "label": "Only Script URL",
                    "kind": "openURL",
                    "payload": "applescript://com.apple.scripteditor?action=new&script=beep"
                  }
                ]
              }
            }
          ]
        }
        """

        let decoded = try ProfileTransfer.decode(Data(craftedJSON.utf8))
        let profile = try XCTUnwrap(decoded.profiles.first)
        XCTAssertEqual(profile.customActions?["com.apple.Safari"]?.map(\.payload), [safeURL])
        XCTAssertNil(profile.customActions?["com.apple.Finder"])

        let preview = ProfileTransfer.preview(decoded, isAppInstalled: { _ in true })
        XCTAssertEqual(preview.profiles.count, 1)
        XCTAssertEqual(preview.profiles[0].customActionCount, 1)
        XCTAssertEqual(preview.actionBreakdown, ActionImportBreakdown(willAddCount: 1, skippedExistingCount: 0))

        let restorable = ProfileTransfer.restorableActions(in: decoded, existing: [:])
        XCTAssertEqual(restorable.keys.sorted(), ["com.apple.Safari"])
        XCTAssertEqual(restorable["com.apple.Safari"]?.map(\.payload), [safeURL])
    }

    // MARK: - Batch 189 / Wave-80: Multi-profile totalCustomActionCount deduplication

    @MainActor
    func test_importPreview_totalCustomActionCount_deduplicatesSharedBundleIDsAcrossProfiles() throws {
        let safariAction1 = HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com/docs")
        let safariAction2 = HaloAction(label: "New Tab", kind: .keyboardShortcut, payload: "cmd+t")
        let finderAction = HaloAction(label: "Downloads", kind: .openFolder, payload: "~/Downloads")
        let notesAction = HaloAction(label: "Daily", kind: .runShortcut, payload: "Daily Note")

        let work = BindingProfile(
            name: "Work",
            pinnedBundleIDs: ["com.apple.Safari", "com.apple.Finder", nil, nil],
            slotCount: 4
        )
        let writing = BindingProfile(
            name: "Writing",
            pinnedBundleIDs: ["com.apple.Safari", "com.apple.Notes", nil, nil],
            slotCount: 4
        )
        let actions: [String: [HaloAction]] = [
            "com.apple.Safari": [safariAction1, safariAction2],
            "com.apple.Finder": [finderAction],
            "com.apple.Notes": [notesAction],
        ]

        let data = try ProfileTransfer.exportAllProfiles(
            [work, writing],
            actions: actions,
            exportedAt: nil,
            homeDirectoryPath: fakeHome
        )
        let doc = try ProfileTransfer.decode(data)
        let preview = ProfileTransfer.preview(doc, isAppInstalled: { _ in true })

        XCTAssertEqual(preview.profiles.count, 2)
        XCTAssertEqual(preview.profiles[0].customActionCount, 3)
        XCTAssertEqual(preview.profiles[1].customActionCount, 3)
        XCTAssertEqual(preview.totalCustomActionCount, 4)
        XCTAssertEqual(preview.totalCustomActionCount, preview.actionBreakdown.totalCount)
        XCTAssertEqual(preview.actionBreakdown, ActionImportBreakdown(willAddCount: 4, skippedExistingCount: 0))

        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.importProfiles(from: doc)
        let restoredCount = prefs.allActionBindings.values.reduce(0) { $0 + $1.count }
        XCTAssertEqual(restoredCount, 4)
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari"), [safariAction1, safariAction2])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Finder"), [finderAction])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Notes"), [notesAction])
    }

    // MARK: - Batch 217 / Wave-94: HTTP(S) /users/ web paths vs sensitive user paths

    func test_sanitizedActionsForExport_preservesLegitimateHTTPURLsContainingUsersSegment() throws {
        let bundle = "com.apple.Safari"
        let preservedActions: [HaloAction] = [
            HaloAction(label: "GitHub user", kind: .openURL, payload: "https://github.com/users/octocat"),
            HaloAction(label: "Docs guide", kind: .openURL, payload: "http://docs.example.com/users/guide?tab=1"),
            HaloAction(label: "StackOverflow profile", kind: .openURL, payload: "https://stackoverflow.com/users/12345/dev"),
            HaloAction(label: "Uppercase HTTPS", kind: .openURL, payload: "HTTPS://GITHUB.COM/USERS/OCTOCAT"),
        ]

        for action in preservedActions {
            let sanitized = try XCTUnwrap(
                ProfileTransfer.sanitizedActionsForExport(
                    [bundle: [action]],
                    relevantBundleIDs: [bundle],
                    homeDirectoryPath: "/Users/alice"
                ),
                "legitimate web URL '\(action.label)' (\(action.payload)) must be preserved on export"
            )
            XCTAssertEqual(sanitized[bundle], [action])
        }
    }

    func test_sanitizedActionsForExport_stripsExporterHomeHTTPQueryFragmentPrivateUsersFileAndDeepLinks() {
        let bundle = "com.apple.Safari"
        let strippedActions: [HaloAction] = [
            // Exporter's own home path even in HTTP(S) web path
            HaloAction(label: "Own home HTTP", kind: .openURL, payload: "https://example.com/users/alice/notes"),
            HaloAction(label: "Own home uppercase", kind: .openURL, payload: "HTTPS://EXAMPLE.COM/USERS/ALICE/NOTES"),
            HaloAction(label: "Own home double slash", kind: .openURL, payload: "https://example.com//Users//alice/notes"),
            HaloAction(label: "Own home encoded", kind: .openURL, payload: "https://example.com/users/%61lice/notes"),

            // HTTP(S) query and fragment carrying /Users/ paths (raw, single-, and double-encoded)
            HaloAction(label: "HTTP raw query", kind: .openURL, payload: "https://example.com/open?path=/Users/bob/Vault"),
            HaloAction(label: "HTTP single-encoded query", kind: .openURL, payload: "https://example.com/open?path=%2FUsers%2Fbob%2FVault"),
            HaloAction(label: "HTTP double-encoded query", kind: .openURL, payload: "https://example.com/open?path=%252FUsers%252Fbob%252FVault"),
            HaloAction(label: "HTTP bare fragment", kind: .openURL, payload: "https://example.com/page#/Users/bob"),
            HaloAction(label: "HTTP key-value fragment", kind: .openURL, payload: "https://example.com/page#file=/Users/bob/notes"),
            HaloAction(label: "HTTP encoded query+fragment", kind: .openURL, payload: "https://example.com/open%3Fpath%3D%2FUsers%2Fbob%2FVault"),

            // /private/users, nested file:///, top-level file://, and non-HTTP deep links
            HaloAction(label: "HTTP private users path", kind: .openURL, payload: "https://example.com/private/users/bob"),
            HaloAction(label: "HTTP private users query", kind: .openURL, payload: "https://example.com/open?p=/private/users/bob"),
            HaloAction(label: "HTTP nested file URL", kind: .openURL, payload: "https://example.com/open?target=file:///Applications/Calculator.app"),
            HaloAction(label: "HTTP nested encoded file URL", kind: .openURL, payload: "https://example.com/open?target=file%3A%2F%2F%2Fetc%2Fhosts"),
            HaloAction(label: "HTTP nested double-encoded file URL", kind: .openURL, payload: "https://example.com/open?target=file%253A%252F%252F%252Fetc%252Fhosts"),
            HaloAction(label: "Top-level file URL", kind: .openURL, payload: "file:///Users/bob/notes.md"),
            HaloAction(label: "Obsidian deep link", kind: .openURL, payload: "obsidian://open?path=/Users/bob"),
            HaloAction(label: "VSCode deep link", kind: .openURL, payload: "vscode://file/Users/bob/proj"),
        ]

        for action in strippedActions {
            let sanitized = ProfileTransfer.sanitizedActionsForExport(
                [bundle: [action]],
                relevantBundleIDs: [bundle],
                homeDirectoryPath: "/Users/alice"
            )
            XCTAssertNil(
                sanitized,
                "sensitive URL '\(action.label)' (\(action.payload)) must be stripped on export"
            )
        }
    }

    // MARK: - Batch 261 / Wave-116: Home path-segment boundary check in URL export sanitization

    func test_sanitizedActionsForExport_preservesPublicURLsWithHomeUsernamePrefix() throws {
        let bundle = "com.apple.Safari"
        let cases: [(home: String, action: HaloAction)] = [
            ("/Users/elon", HaloAction(label: "GitHub prefix clash", kind: .openURL, payload: "https://github.com/users/elonnzhang/Halo")),
            ("/Users/elon/", HaloAction(label: "GitHub prefix clash trailing slash", kind: .openURL, payload: "https://github.com/users/elonnzhang/Halo")),
            ("/Users/alice", HaloAction(label: "Numeric suffix", kind: .openURL, payload: "https://example.com/users/alice2/profile")),
            ("/Users/alice", HaloAction(label: "Hyphen suffix", kind: .openURL, payload: "https://example.com/users/alice-dev")),
            ("/Users/alice", HaloAction(label: "Underscore suffix", kind: .openURL, payload: "https://example.com/users/alice_bot")),
            ("/Users/alice", HaloAction(label: "Percent-encoded suffix", kind: .openURL, payload: "https://example.com/users/alice%2Ddev")),
            ("/Volumes/Work/alice", HaloAction(label: "Custom home prefix clash", kind: .openURL, payload: "https://example.com/volumes/work/alice2/docs")),
        ]

        for entry in cases {
            let sanitized = try XCTUnwrap(
                ProfileTransfer.sanitizedActionsForExport(
                    [bundle: [entry.action]],
                    relevantBundleIDs: [bundle],
                    homeDirectoryPath: entry.home
                ),
                "public URL '\(entry.action.label)' (\(entry.action.payload)) must be preserved for home \(entry.home)"
            )
            XCTAssertEqual(sanitized[bundle], [entry.action])
        }
    }

    func test_sanitizedActionsForExport_stripsExactHomePathSegmentsAtAllBoundariesAndAfterPrefixClash() {
        let bundle = "com.apple.Safari"
        let cases: [(home: String, action: HaloAction)] = [
            // Exact end-of-string and path/URL delimiter boundaries
            ("/Users/alice", HaloAction(label: "Exact end of string", kind: .openURL, payload: "https://example.com/users/alice")),
            ("/Users/alice/", HaloAction(label: "Exact end with trailing home slash", kind: .openURL, payload: "https://example.com/users/alice")),
            ("/Users/alice", HaloAction(label: "Slash boundary", kind: .openURL, payload: "https://example.com/users/alice/docs")),
            ("/Users/alice", HaloAction(label: "Query start boundary", kind: .openURL, payload: "https://example.com/users/alice?tab=1")),
            ("/Users/alice", HaloAction(label: "Fragment start boundary", kind: .openURL, payload: "https://example.com/users/alice#top")),
            ("/Users/alice", HaloAction(label: "Ampersand boundary", kind: .openURL, payload: "https://example.com/open?path=/Users/alice&mode=1")),
            ("/Users/alice", HaloAction(label: "Equals boundary", kind: .openURL, payload: "https://example.com/users/alice=1")),
            ("/Users/alice", HaloAction(label: "Semicolon boundary", kind: .openURL, payload: "https://example.com/users/alice;v=1")),
            ("/Users/alice", HaloAction(label: "Colon boundary", kind: .openURL, payload: "https://example.com/users/alice:42")),
            ("/Users/alice", HaloAction(label: "Fragment end boundary", kind: .openURL, payload: "https://example.com/open#/Users/alice")),
            ("/Users/alice", HaloAction(label: "Encoded space boundary", kind: .openURL, payload: "https://example.com/users/alice%20notes")),
            ("/Users/alice", HaloAction(label: "Encoded backslash boundary", kind: .openURL, payload: "https://example.com/users/alice%5Cnotes")),

            // Prefix clash followed later by a real home path occurrence (must keep scanning!)
            ("/Users/alice", HaloAction(label: "Second occurrence in query", kind: .openURL, payload: "https://example.com/users/alice2?dir=/Users/alice")),
            ("/Users/alice", HaloAction(label: "Second occurrence in path", kind: .openURL, payload: "https://example.com/users/alice2/mirror/users/alice/docs")),
            ("/Volumes/Work/alice", HaloAction(label: "Custom home second occurrence", kind: .openURL, payload: "https://example.com/volumes/work/alice2?dir=/Volumes/Work/alice&mode=1")),
            ("/Volumes/Work/alice", HaloAction(label: "Custom home fragment", kind: .openURL, payload: "https://example.com/open#/Volumes/Work/alice")),

            // Single- and double-percent-encoded home paths
            ("/Users/alice", HaloAction(label: "Single-encoded subpath", kind: .openURL, payload: "https://example.com/open?path=%2FUsers%2Falice%2Fnotes")),
            ("/Users/alice", HaloAction(label: "Double-encoded exact", kind: .openURL, payload: "https://example.com/open?path=%252FUsers%252Falice")),
            ("/Volumes/Work/alice", HaloAction(label: "Custom home single-encoded", kind: .openURL, payload: "https://example.com/open?path=%2FVolumes%2FWork%2Falice%2Fnotes")),
            ("/Volumes/Work/alice", HaloAction(label: "Custom home double-encoded", kind: .openURL, payload: "https://example.com/open?path=%252FVolumes%252FWork%252Falice")),
        ]

        for entry in cases {
            let sanitized = ProfileTransfer.sanitizedActionsForExport(
                [bundle: [entry.action]],
                relevantBundleIDs: [bundle],
                homeDirectoryPath: entry.home
            )
            XCTAssertNil(
                sanitized,
                "sensitive URL '\(entry.action.label)' (\(entry.action.payload)) must be stripped for home \(entry.home)"
            )
        }
    }

    // MARK: - Batch 245 / Wave-108: ProfileTransferGate token-scoped mutual exclusion

    func test_profileTransferGate_initialState_isIdle() {
        let gate = ProfileTransferGate()
        XCTAssertFalse(gate.isPresentingFilePanel)
        XCTAssertNil(gate.activeExportToken)
        XCTAssertNil(gate.activeImportToken)
        XCTAssertFalse(gate.isExporting)
        XCTAssertFalse(gate.isImporting)
        XCTAssertFalse(gate.isBusy)
    }

    func test_profileTransferGate_filePanelMutualExclusion_andCancelDuringPanelPhase() {
        var gate = ProfileTransferGate()
        XCTAssertTrue(gate.beginFilePanel())
        XCTAssertTrue(gate.isPresentingFilePanel)
        XCTAssertTrue(gate.isBusy)
        XCTAssertFalse(gate.isExporting)
        XCTAssertFalse(gate.isImporting)

        // While the modal file panel is open, no second panel or direct transfer can begin.
        XCTAssertFalse(gate.beginFilePanel())
        XCTAssertNil(gate.beginExport())
        XCTAssertNil(gate.beginImport())

        // Cancelling the panel releases the gate cleanly for subsequent panels.
        gate.endFilePanel()
        XCTAssertFalse(gate.isPresentingFilePanel)
        XCTAssertFalse(gate.isBusy)
        XCTAssertTrue(gate.beginFilePanel())
    }

    func test_profileTransferGate_atomicPanelToExportTransition_cancelReleaseAndStaleTokenNoOp() {
        var gate = ProfileTransferGate()
        let firstToken = UUID()
        let secondToken = UUID()

        // Cannot transition when no panel is held.
        XCTAssertNil(gate.transitionFilePanelToExport(token: firstToken))
        XCTAssertFalse(gate.isBusy)

        // Acquire panel -> atomically transition into export lock.
        XCTAssertTrue(gate.beginFilePanel())
        XCTAssertEqual(gate.transitionFilePanelToExport(token: firstToken), firstToken)
        XCTAssertFalse(gate.isPresentingFilePanel)
        XCTAssertTrue(gate.isExporting)
        XCTAssertFalse(gate.isImporting)
        XCTAssertTrue(gate.isBusy)
        XCTAssertEqual(gate.activeExportToken, firstToken)

        // While export is active, panels and other transfers are rejected.
        XCTAssertFalse(gate.beginFilePanel())
        XCTAssertNil(gate.beginExport())
        XCTAssertNil(gate.beginImport())
        XCTAssertNil(gate.transitionFilePanelToExport())
        XCTAssertNil(gate.transitionFilePanelToImport())

        // Simulated cancellation releases the export token immediately while the
        // detached worker may still be finishing blocking disk I/O.
        gate.releaseExport(token: firstToken)
        XCTAssertFalse(gate.isExporting)
        XCTAssertFalse(gate.isBusy)

        // Immediate re-acquire succeeds with a fresh token.
        XCTAssertTrue(gate.beginFilePanel())
        XCTAssertEqual(gate.transitionFilePanelToExport(token: secondToken), secondToken)
        XCTAssertEqual(gate.activeExportToken, secondToken)
        XCTAssertTrue(gate.isBusy)

        // Late-unwinding first worker calling defer releaseExport(firstToken) must be a no-op.
        gate.releaseExport(token: firstToken)
        XCTAssertEqual(gate.activeExportToken, secondToken)
        XCTAssertTrue(gate.isExporting)
        XCTAssertTrue(gate.isBusy)

        // Matching token releases cleanly.
        gate.releaseExport(token: secondToken)
        XCTAssertNil(gate.activeExportToken)
        XCTAssertFalse(gate.isBusy)
    }

    func test_profileTransferGate_atomicPanelToImportTransition_cancelReleaseAndStaleTokenNoOp() {
        var gate = ProfileTransferGate()
        let firstToken = UUID()
        let secondToken = UUID()

        // Cannot transition when no panel is held.
        XCTAssertNil(gate.transitionFilePanelToImport(token: firstToken))
        XCTAssertFalse(gate.isBusy)

        // Acquire panel -> atomically transition into import lock.
        XCTAssertTrue(gate.beginFilePanel())
        XCTAssertEqual(gate.transitionFilePanelToImport(token: firstToken), firstToken)
        XCTAssertFalse(gate.isPresentingFilePanel)
        XCTAssertTrue(gate.isImporting)
        XCTAssertFalse(gate.isExporting)
        XCTAssertTrue(gate.isBusy)
        XCTAssertEqual(gate.activeImportToken, firstToken)

        // While import is active, panels and other transfers are rejected.
        XCTAssertFalse(gate.beginFilePanel())
        XCTAssertNil(gate.beginImport())
        XCTAssertNil(gate.beginExport())
        XCTAssertNil(gate.transitionFilePanelToImport())
        XCTAssertNil(gate.transitionFilePanelToExport())

        // Tab switch / window close releases the import token immediately even
        // while LaunchServices probing finishes in the background.
        gate.releaseImport(token: firstToken)
        XCTAssertFalse(gate.isImporting)
        XCTAssertFalse(gate.isBusy)

        // Re-clicking Import after returning to the tab acquires a brand-new token.
        XCTAssertTrue(gate.beginFilePanel())
        XCTAssertEqual(gate.transitionFilePanelToImport(token: secondToken), secondToken)
        XCTAssertEqual(gate.activeImportToken, secondToken)

        // Stale first worker's defer releaseImport(firstToken) must NOT clear secondToken.
        gate.releaseImport(token: firstToken)
        XCTAssertEqual(gate.activeImportToken, secondToken)
        XCTAssertTrue(gate.isImporting)

        // Matching token releases cleanly.
        gate.releaseImport(token: secondToken)
        XCTAssertNil(gate.activeImportToken)
        XCTAssertFalse(gate.isBusy)
    }

    func test_profileTransferGate_directBeginAndCrossDirectionReleaseIsolation() {
        var gate = ProfileTransferGate()
        let exportToken = UUID()
        let importToken = UUID()

        XCTAssertEqual(gate.beginExport(token: exportToken), exportToken)
        XCTAssertNil(gate.beginImport(token: importToken))

        // Releasing import with exportToken's UUID does not affect the active export.
        gate.releaseImport(token: exportToken)
        XCTAssertEqual(gate.activeExportToken, exportToken)
        XCTAssertTrue(gate.isBusy)

        gate.releaseExport(token: exportToken)
        XCTAssertFalse(gate.isBusy)

        // After cancelling an import and starting an export, stale import defer cannot clear export.
        XCTAssertEqual(gate.beginImport(token: importToken), importToken)
        gate.releaseImport(token: importToken)
        XCTAssertEqual(gate.beginExport(token: exportToken), exportToken)
        gate.releaseImport(token: importToken)
        XCTAssertEqual(gate.activeExportToken, exportToken)
        XCTAssertTrue(gate.isExporting)

        gate.releaseExport(token: exportToken)
        XCTAssertFalse(gate.isBusy)
    }

    // MARK: - Bounded POSIX import file reader

    private func makeTempImportDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-import-read-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func test_readBoundedImportFile_regularFileAndMultiChunkSucceed() throws {
        let dir = try makeTempImportDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let smallURL = dir.appendingPathComponent("sample.haloprofile")
        let smallPayload = Data("{\"schemaVersion\":1,\"profiles\":[]}".utf8)
        try smallPayload.write(to: smallURL)
        let smallRead = try ProfileTransfer.readBoundedImportFile(at: smallURL, maxBytes: 1024)
        XCTAssertEqual(smallRead, smallPayload)

        // Multi-chunk read (> 64 KiB read buffer) verifies chunked accumulation.
        let largeURL = dir.appendingPathComponent("multi-chunk.haloprofile")
        let largePayload = Data((0..<(96 * 1024)).map { UInt8($0 & 0xFF) })
        try largePayload.write(to: largeURL)
        let largeRead = try ProfileTransfer.readBoundedImportFile(at: largeURL, maxBytes: largePayload.count)
        XCTAssertEqual(largeRead, largePayload)
    }

    func test_readBoundedImportFile_symlinkedHaloProfileSucceeds() throws {
        let dir = try makeTempImportDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let targetURL = dir.appendingPathComponent("dotfiles-target.haloprofile")
        let payload = Data("{\"schemaVersion\":1,\"profiles\":[{\"name\":\"Linked\"}]}".utf8)
        try payload.write(to: targetURL)

        let symlinkURL = dir.appendingPathComponent("linked.haloprofile")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: targetURL)

        let read = try ProfileTransfer.readBoundedImportFile(at: symlinkURL, maxBytes: 4096)
        XCTAssertEqual(read, payload)
    }

    func test_readBoundedImportFile_missingLongPathThrowsENOENT() throws {
        let dir = try makeTempImportDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let longFilename = String(repeating: "missing-profile-segment-", count: 4) + ".haloprofile"
        let missingURL = dir.appendingPathComponent(longFilename)
        XCTAssertGreaterThan(missingURL.path.utf8.count, 64)

        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: missingURL, maxBytes: 1024)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .readFailed(ENOENT))
        }
    }

    func test_readBoundedImportFile_directoryThrowsNonRegularFile() throws {
        let dir = try makeTempImportDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: dir, maxBytes: 1024)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .nonRegularFile)
        }
    }

    func test_readBoundedImportFile_fifoDoesNotBlockAndThrowsNonRegularFile() throws {
        let dir = try makeTempImportDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fifoURL = dir.appendingPathComponent("named-pipe.haloprofile")
        let rc: Int32 = fifoURL.path.withCString { cPath in
            Darwin.mkfifo(cPath, S_IRUSR | S_IWUSR)
        }
        XCTAssertEqual(rc, 0, "mkfifo failed with errno=\(errno)")

        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: fifoURL, maxBytes: 1024)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .nonRegularFile)
        }
    }

    func test_readBoundedImportFile_sizeLimitBoundaryAndOversize() throws {
        let dir = try makeTempImportDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("boundary.haloprofile")
        let payload = Data(repeating: 0x61, count: 128)
        try payload.write(to: fileURL)

        // Exact boundary succeeds.
        let exact = try ProfileTransfer.readBoundedImportFile(at: fileURL, maxBytes: 128)
        XCTAssertEqual(exact, payload)

        // One byte smaller rejects with .fileTooLarge(maxBytes:).
        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: fileURL, maxBytes: 127)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .fileTooLarge(maxBytes: 127))
        }

        // Empty file with maxBytes == 0 succeeds; non-empty file with maxBytes == 0 fails.
        let emptyURL = dir.appendingPathComponent("empty.haloprofile")
        try Data().write(to: emptyURL)
        XCTAssertEqual(try ProfileTransfer.readBoundedImportFile(at: emptyURL, maxBytes: 0), Data())
        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: fileURL, maxBytes: 0)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .fileTooLarge(maxBytes: 0))
        }
    }

    func test_readBoundedImportFile_rejectsNonFileURLNegativeMaxBytesAndEmbeddedNul() throws {
        let dir = try makeTempImportDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let validURL = dir.appendingPathComponent("valid.haloprofile")
        try Data("{}".utf8).write(to: validURL)

        let httpsURL = try XCTUnwrap(URL(string: "https://example.com/work.haloprofile"))
        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: httpsURL, maxBytes: 1024)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .readFailed(EINVAL))
        }

        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: validURL, maxBytes: -1)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .readFailed(EINVAL))
        }

        let nulURL = try XCTUnwrap(URL(string: "file:///tmp/bad%00name.haloprofile"))
        XCTAssertTrue(nulURL.path(percentEncoded: false).utf8.contains(0))
        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: nulURL, maxBytes: 1024)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .readFailed(EINVAL))
        }

        let filePathWithNulURL = URL(fileURLWithPath: "/tmp/bad\0name.haloprofile")
        XCTAssertTrue(filePathWithNulURL.path(percentEncoded: false).utf8.contains(0))
        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: filePathWithNulURL, maxBytes: 1024)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .readFailed(EINVAL))
        }

        let emptyFileURL = try XCTUnwrap(URL(string: "file://"))
        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: emptyFileURL, maxBytes: 1024)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .readFailed(EINVAL))
        }
    }

    func test_readBoundedImportFile_directoryURLWithHasDirectoryPathThrowsNonRegularFile() throws {
        let dir = try makeTempImportDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertTrue(dir.hasDirectoryPath)
        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: dir, maxBytes: 1024)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .nonRegularFile)
        }

        // Even a non-existent URL marked as a directory path fails cleanly with .nonRegularFile.
        let missingDirURL = dir.appendingPathComponent("missing-dir", isDirectory: true)
        XCTAssertTrue(missingDirURL.hasDirectoryPath)
        XCTAssertThrowsError(try ProfileTransfer.readBoundedImportFile(at: missingDirURL, maxBytes: 1024)) { error in
            XCTAssertEqual(error as? ProfileTransferImportFileError, .nonRegularFile)
        }
    }

    func test_readBoundedImportFile_preCancelledAndMidMultiChunkCancellationThrowCancellationError() throws {
        let dir = try makeTempImportDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Pre-cancelled fails immediately with CancellationError even before opening.
        let missingURL = dir.appendingPathComponent("never-opened.haloprofile")
        XCTAssertThrowsError(
            try ProfileTransfer.readBoundedImportFile(at: missingURL, maxBytes: 1024, isCancelled: { true })
        ) { error in
            XCTAssertTrue(error is CancellationError, "Expected CancellationError, got \(error)")
        }

        // Mid-multi-chunk cancellation (> 64 KiB read buffer): allow entry, open,
        // fstat, and first chunk read, then cancel before the second chunk iteration.
        let multiChunkURL = dir.appendingPathComponent("multi-chunk-cancel.haloprofile")
        let payload = Data((0..<(192 * 1024)).map { UInt8($0 & 0xFF) })
        try payload.write(to: multiChunkURL)

        // Cancellation right before fstat (after open succeeds) throws CancellationError.
        var fstatChecks = 0
        XCTAssertThrowsError(
            try ProfileTransfer.readBoundedImportFile(
                at: multiChunkURL,
                maxBytes: payload.count,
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

        var checks = 0
        XCTAssertThrowsError(
            try ProfileTransfer.readBoundedImportFile(
                at: multiChunkURL,
                maxBytes: payload.count,
                isCancelled: {
                    checks += 1
                    // 1: entry, 2: open, 3: fstat, 4: first read chunk, 5: second read chunk -> cancel
                    return checks >= 5
                }
            )
        ) { error in
            XCTAssertTrue(error is CancellationError, "Expected CancellationError, got \(error)")
        }
        XCTAssertEqual(checks, 5)
    }

    // MARK: - Bidirectional /private home folding for openFolder export

    func test_normalizedExportFolderPath_bidirectionalPrivateHomeFoldingAndRejections() {
        // /private path with non-/private home
        XCTAssertEqual(
            ProfileTransfer.normalizedExportFolderPath("/private/Users/alice/Projects", homeDirectoryPath: "/Users/alice"),
            "~/Projects"
        )
        // non-/private path with /private home
        XCTAssertEqual(
            ProfileTransfer.normalizedExportFolderPath("/Users/alice/Projects", homeDirectoryPath: "/private/Users/alice"),
            "~/Projects"
        )
        // Case-insensitive APFS variant
        XCTAssertEqual(
            ProfileTransfer.normalizedExportFolderPath("/private/users/Alice/Projects", homeDirectoryPath: "/Users/alice"),
            "~/Projects"
        )
        XCTAssertEqual(
            ProfileTransfer.normalizedExportFolderPath("/USERS/ALICE/Projects", homeDirectoryPath: "/private/Users/alice"),
            "~/Projects"
        )
        // Exact home match (all directions)
        XCTAssertEqual(
            ProfileTransfer.normalizedExportFolderPath("/private/Users/alice", homeDirectoryPath: "/Users/alice"),
            "~"
        )
        XCTAssertEqual(
            ProfileTransfer.normalizedExportFolderPath("/Users/alice", homeDirectoryPath: "/private/Users/alice"),
            "~"
        )
        XCTAssertEqual(
            ProfileTransfer.normalizedExportFolderPath("/PRIVATE/users/Alice/", homeDirectoryPath: "/Users/alice/"),
            "~"
        )

        // Sibling prefix must NOT fold and must be rejected
        XCTAssertNil(
            ProfileTransfer.normalizedExportFolderPath("/Users/alice2/Projects", homeDirectoryPath: "/Users/alice")
        )
        XCTAssertNil(
            ProfileTransfer.normalizedExportFolderPath("/private/Users/alice2/Projects", homeDirectoryPath: "/Users/alice")
        )
        XCTAssertNil(
            ProfileTransfer.normalizedExportFolderPath("/Users/alice2/Projects", homeDirectoryPath: "/private/Users/alice")
        )

        // Other users' homes must be rejected
        XCTAssertNil(
            ProfileTransfer.normalizedExportFolderPath("/private/Users/bob/Projects", homeDirectoryPath: "/Users/alice")
        )
        XCTAssertNil(
            ProfileTransfer.normalizedExportFolderPath("/Users/bob/Projects", homeDirectoryPath: "/private/Users/alice")
        )

        // End-to-end check through sanitizedActionsForExport
        let actions: [String: [HaloAction]] = [
            "com.apple.finder": [
                HaloAction(label: "Private Home", kind: .openFolder, payload: "/private/Users/alice/Projects"),
                HaloAction(label: "Other User", kind: .openFolder, payload: "/private/Users/bob/Projects"),
                HaloAction(label: "Sibling Prefix", kind: .openFolder, payload: "/Users/alice2/Projects"),
            ],
        ]
        let sanitized = ProfileTransfer.sanitizedActionsForExport(
            actions,
            relevantBundleIDs: ["com.apple.finder"],
            homeDirectoryPath: "/Users/alice"
        )
        XCTAssertEqual(sanitized?["com.apple.finder"]?.map(\.payload), ["~/Projects"])
    }

    // MARK: - Batch 294 / Wave-132: Bidirectional /private home redaction & POSIX case folding in openURL export

    func test_exportHomeCandidates_normalizesBidirectionalAliasesAndRejectsRootOrPrivate() {
        XCTAssertEqual(
            ProfileTransfer.exportHomeCandidates(for: "/Users/alice"),
            ["/Users/alice", "/private/Users/alice"]
        )
        XCTAssertEqual(
            ProfileTransfer.exportHomeCandidates(for: "/Users/alice/"),
            ["/Users/alice", "/private/Users/alice"]
        )
        XCTAssertEqual(
            ProfileTransfer.exportHomeCandidates(for: "/private/Users/alice"),
            ["/private/Users/alice", "/Users/alice"]
        )
        XCTAssertEqual(
            ProfileTransfer.exportHomeCandidates(for: "/private/Volumes/Work/alice/"),
            ["/private/Volumes/Work/alice", "/Volumes/Work/alice"]
        )
        XCTAssertEqual(
            ProfileTransfer.exportHomeCandidates(for: "/PRIVATE/Users/bob/../alice/./"),
            ["/PRIVATE/Users/alice", "/Users/alice"]
        )
        XCTAssertEqual(ProfileTransfer.exportHomeCandidates(for: ""), [])
        XCTAssertEqual(ProfileTransfer.exportHomeCandidates(for: "   "), [])
        XCTAssertEqual(ProfileTransfer.exportHomeCandidates(for: "/"), [])
        XCTAssertEqual(ProfileTransfer.exportHomeCandidates(for: "/private"), [])
        XCTAssertEqual(ProfileTransfer.exportHomeCandidates(for: "/PRIVATE/"), [])
        XCTAssertEqual(ProfileTransfer.exportHomeCandidates(for: "/private/."), [])
        XCTAssertEqual(ProfileTransfer.exportHomeCandidates(for: "Users/alice"), [])
        XCTAssertEqual(ProfileTransfer.exportHomeCandidates(for: "~/alice"), [])
        XCTAssertEqual(ProfileTransfer.exportHomeCandidates(for: "relative"), [])
    }

    func test_sanitizedActionsForExport_openURL_bidirectionalPrivateAliasesAndPosixCaseInsensitive() throws {
        let bundle = "com.apple.Safari"

        let strippedCases: [(home: String, action: HaloAction)] = [
            // /private/Users/alice home vs non-/private URLs
            ("/private/Users/alice", HaloAction(label: "Plain HTTP", kind: .openURL, payload: "https://example.com/Users/alice/docs")),
            ("/private/Users/alice", HaloAction(label: "Single-encoded", kind: .openURL, payload: "https://example.com/open?path=%2FUsers%2Falice%2Fdocs")),
            ("/private/Users/alice", HaloAction(label: "Double-encoded", kind: .openURL, payload: "https://example.com/open?path=%252FUsers%252Falice%252Fdocs")),
            ("/private/Users/alice", HaloAction(label: "Mixed-case I/i", kind: .openURL, payload: "HTTPS://EXAMPLE.COM/USERS/ALICE/DOCS")),
            ("/private/Users/alice", HaloAction(label: "Lowercase i vs upper I", kind: .openURL, payload: "https://example.com/users/alIce/docs")),
            ("/private/Users/alice", HaloAction(label: "Custom scheme query", kind: .openURL, payload: "obsidian://open?path=%2FUsers%2Falice%2Fnotes")),
            ("/private/Users/alice", HaloAction(label: "Custom scheme double-encoded", kind: .openURL, payload: "obsidian://open?path=%252FUsers%252Falice%252Fnotes")),

            // /private/Volumes/Work/alice home vs non-/private URLs
            ("/private/Volumes/Work/alice", HaloAction(label: "Custom volume plain", kind: .openURL, payload: "https://example.com/Volumes/Work/alice/docs")),
            ("/private/Volumes/Work/alice", HaloAction(label: "Custom volume single-encoded", kind: .openURL, payload: "https://example.com/open?path=%2FVolumes%2FWork%2Falice%2Fdocs")),
            ("/private/Volumes/Work/alice", HaloAction(label: "Custom volume double-encoded", kind: .openURL, payload: "https://example.com/open?path=%252FVolumes%252FWork%252Falice%252Fdocs")),
            ("/private/Volumes/Work/alice", HaloAction(label: "Custom volume mixed-case I/i", kind: .openURL, payload: "https://example.com/VOLUMES/WORK/ALICE/DOCS")),
            ("/private/Volumes/Work/alice", HaloAction(label: "Custom volume obsidian query", kind: .openURL, payload: "obsidian://open?path=%2FVolumes%2FWork%2Falice%2Fnotes")),
            ("/private/Volumes/Work/alice", HaloAction(label: "Custom volume obsidian double-encoded", kind: .openURL, payload: "obsidian://open?path=%252FVolumes%252FWork%252Falice%252Fnotes")),
            ("/private/Volumes/Work/alice", HaloAction(label: "Custom volume raw obsidian query", kind: .openURL, payload: "obsidian://open?path=/Volumes/Work/alice/notes")),

            // Reverse direction: non-/private home vs /private URLs
            ("/Users/alice", HaloAction(label: "Private Users plain", kind: .openURL, payload: "https://example.com/private/Users/alice/docs")),
            ("/Users/alice", HaloAction(label: "Private Users mixed-case I/i", kind: .openURL, payload: "https://example.com/PRIVATE/USERS/ALICE/docs")),
            ("/Users/alice", HaloAction(label: "Private Users single-encoded", kind: .openURL, payload: "obsidian://open?path=%2Fprivate%2FUsers%2Falice%2Fnotes")),
            ("/Users/alice", HaloAction(label: "Private Users double-encoded", kind: .openURL, payload: "obsidian://open?path=%252Fprivate%252FUsers%252Falice%252Fnotes")),
            ("/Volumes/Work/alice", HaloAction(label: "Private Volume plain", kind: .openURL, payload: "https://example.com/private/Volumes/Work/alice/docs")),
            ("/Volumes/Work/alice", HaloAction(label: "Private Volume mixed-case I/i", kind: .openURL, payload: "https://example.com/PRIVATE/VOLUMES/WORK/ALICE/docs")),
            ("/Volumes/Work/alice", HaloAction(label: "Private Volume single-encoded", kind: .openURL, payload: "obsidian://open?path=%2Fprivate%2FVolumes%2FWork%2Falice%2Fnotes")),
            ("/Volumes/Work/alice", HaloAction(label: "Private Volume double-encoded", kind: .openURL, payload: "obsidian://open?path=%252Fprivate%252FVolumes%252FWork%252Falice%252Fnotes")),
        ]

        for entry in strippedCases {
            let sanitized = ProfileTransfer.sanitizedActionsForExport(
                [bundle: [entry.action]],
                relevantBundleIDs: [bundle],
                homeDirectoryPath: entry.home
            )
            XCTAssertNil(
                sanitized,
                "sensitive URL '\(entry.action.label)' (\(entry.action.payload)) must be stripped for home \(entry.home)"
            )
        }

        let preservedCases: [(home: String, action: HaloAction)] = [
            ("/private/Users/alice", HaloAction(label: "Sibling prefix Users", kind: .openURL, payload: "https://example.com/Users/alice2/docs")),
            ("/private/Users/alice", HaloAction(label: "Sibling prefix Users mixed case", kind: .openURL, payload: "https://example.com/USERS/ALICE2/docs")),
            ("/private/Users/elon", HaloAction(label: "Sibling GitHub username", kind: .openURL, payload: "https://example.com/users/elonnzhang")),
            ("/private/Volumes/Work/alice", HaloAction(label: "Sibling prefix Volumes", kind: .openURL, payload: "https://example.com/Volumes/Work/alice2/docs")),
            ("/private/Volumes/Work/alice", HaloAction(label: "Sibling prefix Volumes mixed case", kind: .openURL, payload: "https://example.com/VOLUMES/WORK/ALICE2/docs")),
            ("/Volumes/Work/alice", HaloAction(label: "Sibling prefix private Volumes", kind: .openURL, payload: "https://example.com/private/Volumes/Work/alice2/docs")),
            ("/Users/alice", HaloAction(label: "Unrelated public URL", kind: .openURL, payload: "https://example.com/Users/alice2/docs")),
        ]

        for entry in preservedCases {
            let sanitized = try XCTUnwrap(
                ProfileTransfer.sanitizedActionsForExport(
                    [bundle: [entry.action]],
                    relevantBundleIDs: [bundle],
                    homeDirectoryPath: entry.home
                ),
                "sibling-prefix URL '\(entry.action.label)' (\(entry.action.payload)) must survive export for home \(entry.home)"
            )
            XCTAssertEqual(sanitized[bundle], [entry.action])
        }
    }

    // MARK: - Batch 321: Import preview app auto-switch trigger breakdown & parity

    func test_triggerImportBreakdown_computedProperties() {
        let empty = TriggerImportBreakdown()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertFalse(empty.hasConflicts)
        XCTAssertEqual(empty.willAddCount, 0)
        XCTAssertEqual(empty.skippedConflictingCount, 0)
        XCTAssertEqual(empty.totalCount, 0)

        let partial = TriggerImportBreakdown(
            willAddBundleIDs: ["com.apple.Safari"],
            skippedConflictingBundleIDs: ["com.apple.dt.Xcode", "com.microsoft.VSCode"]
        )
        XCTAssertFalse(partial.isEmpty)
        XCTAssertTrue(partial.hasConflicts)
        XCTAssertEqual(partial.willAddCount, 1)
        XCTAssertEqual(partial.skippedConflictingCount, 2)
        XCTAssertEqual(partial.totalCount, 3)

        let clean = TriggerImportBreakdown(willAddBundleIDs: ["com.apple.Notes"])
        XCTAssertFalse(clean.isEmpty)
        XCTAssertFalse(clean.hasConflicts)
        XCTAssertEqual(clean.willAddCount, 1)
        XCTAssertEqual(clean.totalCount, 1)
    }

    func test_importPreview_triggerBreakdown_conflictsIntraDocumentAndSkipMissing() {
        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Coding",
                slotCount: 6,
                pinnedBundleIDs: Array(repeating: nil, count: 6),
                triggerBundleIDs: [
                    "com.existing.Local",
                    "com.missing.Tool",
                    "com.apple.dt.Xcode",
                ]
            ),
            ExportedProfile(
                name: "Review",
                slotCount: 6,
                pinnedBundleIDs: Array(repeating: nil, count: 6),
                triggerBundleIDs: [
                    "com.apple.dt.Xcode",
                    "com.missing.Tool",
                    "com.apple.Safari",
                ]
            ),
            ExportedProfile(
                name: "No Triggers",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4)
            ),
        ])

        let installed: Set<String> = [
            "com.existing.Local",
            "com.apple.dt.Xcode",
            "com.apple.Safari",
        ]

        let preview = ProfileTransfer.preview(
            doc,
            existingTriggerBundleIDs: ["  com.existing.Local  ", ""],
            isAppInstalled: { installed.contains($0) }
        )

        // Profile 0: skipMissingApps == false
        let p0All = preview.profiles[0].triggerBreakdown(skipMissingApps: false)
        XCTAssertEqual(p0All.willAddBundleIDs, ["com.missing.Tool", "com.apple.dt.Xcode"])
        XCTAssertEqual(p0All.skippedConflictingBundleIDs, ["com.existing.Local"])
        XCTAssertEqual(p0All.totalCount, 3)
        XCTAssertTrue(p0All.hasConflicts)

        // Profile 0: skipMissingApps == true (uninstalled com.missing.Tool excluded from both lists)
        let p0Installed = preview.profiles[0].triggerBreakdown(skipMissingApps: true)
        XCTAssertEqual(p0Installed.willAddBundleIDs, ["com.apple.dt.Xcode"])
        XCTAssertEqual(p0Installed.skippedConflictingBundleIDs, ["com.existing.Local"])
        XCTAssertEqual(p0Installed.totalCount, 2)
        XCTAssertTrue(p0Installed.hasConflicts)

        // Profile 1: skipMissingApps == false (both Xcode and missing.Tool claimed by profile 0)
        let p1All = preview.profiles[1].triggerBreakdown(skipMissingApps: false)
        XCTAssertEqual(p1All.willAddBundleIDs, ["com.apple.Safari"])
        XCTAssertEqual(p1All.skippedConflictingBundleIDs, ["com.apple.dt.Xcode", "com.missing.Tool"])
        XCTAssertEqual(p1All.totalCount, 3)

        // Profile 1: skipMissingApps == true (com.missing.Tool omitted; only Xcode conflicts)
        let p1Installed = preview.profiles[1].triggerBreakdown(skipMissingApps: true)
        XCTAssertEqual(p1Installed.willAddBundleIDs, ["com.apple.Safari"])
        XCTAssertEqual(p1Installed.skippedConflictingBundleIDs, ["com.apple.dt.Xcode"])
        XCTAssertEqual(p1Installed.totalCount, 2)

        // Profile 2: no triggers
        XCTAssertTrue(preview.profiles[2].triggerBreakdown(skipMissingApps: false).isEmpty)
        XCTAssertTrue(preview.profiles[2].triggerBreakdown(skipMissingApps: true).isEmpty)
    }

    @MainActor
    func test_importPreview_triggerBreakdown_matchesAppPreferencesImportProfilesParity() {
        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Dev",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.dt.Xcode", nil, nil, nil],
                triggerBundleIDs: [
                    "com.existing.Taken",
                    "com.missing.Alpha",
                    "com.apple.dt.Xcode",
                ]
            ),
            ExportedProfile(
                name: "Writing",
                slotCount: 4,
                pinnedBundleIDs: ["com.apple.Notes", nil, nil, nil],
                triggerBundleIDs: [
                    "com.apple.dt.Xcode",
                    "com.missing.Alpha",
                    "com.apple.Notes",
                ]
            ),
            ExportedProfile(
                name: "All Conflicting",
                slotCount: 4,
                pinnedBundleIDs: Array(repeating: nil, count: 4),
                triggerBundleIDs: [
                    "com.existing.Taken",
                    "com.apple.Notes",
                ]
            ),
        ])

        let installed: Set<String> = [
            "com.existing.Taken",
            "com.apple.dt.Xcode",
            "com.apple.Notes",
        ]

        // Verify parity for skipMissingApps == false
        let prefsAll = AppPreferences(defaults: makeIsolatedDefaults())
        prefsAll.setTriggerApps(["com.existing.Taken"], for: prefsAll.activeProfileID)
        let previewAll = ProfileTransfer.preview(
            doc,
            existingProfileNames: prefsAll.profiles.map(\.name),
            existingTriggerBundleIDs: Set(prefsAll.profiles.flatMap(\.triggerBundleIDs)),
            isAppInstalled: { installed.contains($0) }
        )
        let createdAll = prefsAll.importProfiles(from: doc, skipMissingApps: nil)
        XCTAssertEqual(createdAll.count, previewAll.profiles.count)
        for (entry, created) in zip(previewAll.profiles, createdAll) {
            XCTAssertEqual(
                created.triggerBundleIDs,
                entry.triggerBreakdown(skipMissingApps: false).willAddBundleIDs,
                "skipMissingApps=false parity failed for \(entry.resolvedName)"
            )
        }

        // Verify parity for skipMissingApps == true
        let prefsSkip = AppPreferences(defaults: makeIsolatedDefaults())
        prefsSkip.setTriggerApps(["com.existing.Taken"], for: prefsSkip.activeProfileID)
        let previewSkip = ProfileTransfer.preview(
            doc,
            existingProfileNames: prefsSkip.profiles.map(\.name),
            existingTriggerBundleIDs: Set(prefsSkip.profiles.flatMap(\.triggerBundleIDs)),
            isAppInstalled: { installed.contains($0) }
        )
        let createdSkip = prefsSkip.importProfiles(
            from: doc,
            skipMissingApps: { installed.contains($0) }
        )
        XCTAssertEqual(createdSkip.count, previewSkip.profiles.count)
        for (entry, created) in zip(previewSkip.profiles, createdSkip) {
            XCTAssertEqual(
                created.triggerBundleIDs,
                entry.triggerBreakdown(skipMissingApps: true).willAddBundleIDs,
                "skipMissingApps=true parity failed for \(entry.resolvedName)"
            )
        }
    }

    // MARK: - Anchored root user-home prefix check (.openFolder vs .openURL)

    func test_sanitizedActionsForExport_openFolder_preservesNonRootUsersSegments() throws {
        let bundle = "com.apple.Finder"
        let cases: [(label: String, input: String, expected: String)] = [
            ("Tilde nested users", "~/Projects/backend/src/users/handlers", "~/Projects/backend/src/users/handlers"),
            ("Home folded nested users", "/Users/alice/Work/users/specs", "~/Work/users/specs"),
            ("Tilde nested private users", "~/Work/private/users/data", "~/Work/private/users/data"),
            ("Root opt nested users", "/opt/service/users/config", "/opt/service/users/config"),
        ]

        for testCase in cases {
            let action = HaloAction(label: testCase.label, kind: .openFolder, payload: testCase.input)
            let sanitized = try XCTUnwrap(
                ProfileTransfer.sanitizedActionsForExport(
                    [bundle: [action]],
                    relevantBundleIDs: [bundle],
                    homeDirectoryPath: fakeHome
                ),
                "Expected '\(testCase.label)' (\(testCase.input)) to be preserved on export"
            )
            XCTAssertEqual(
                sanitized[bundle]?.map(\.payload),
                [testCase.expected],
                "Unexpected normalized payload for '\(testCase.label)'"
            )
        }
    }

    func test_sanitizedActionsForExport_openFolder_dropsRootUserHomePrefixesAndTraversals() {
        let bundle = "com.apple.Finder"
        let blockedPaths: [(label: String, payload: String)] = [
            ("Other user Desktop", "/Users/bob/Desktop"),
            ("Private users Docs", "/private/Users/bob/Docs"),
            ("Uppercase USERS", "/USERS/other"),
            ("Bare /users", "/users"),
            ("Bare /private/users", "/private/users"),
            ("Traversal to sibling user", "/Users/alice/../bob/Docs"),
            ("Redundant leading slashes", "//Users/bob/Docs"),
            ("Leading dot segment", "/./Users/bob"),
        ]

        for entry in blockedPaths {
            let action = HaloAction(label: entry.label, kind: .openFolder, payload: entry.payload)
            let sanitized = ProfileTransfer.sanitizedActionsForExport(
                [bundle: [action]],
                relevantBundleIDs: [bundle],
                homeDirectoryPath: fakeHome
            )
            XCTAssertNil(
                sanitized,
                "Root user-home path '\(entry.label)' (\(entry.payload)) must be dropped on export"
            )
        }
    }

    func test_sanitizedActionsForExport_openURL_stillDropsEmbeddedUserHomeSegments() {
        let bundle = "com.apple.Safari"
        let blockedURLs: [(label: String, payload: String)] = [
            ("Obsidian deep link", "obsidian://open?path=/Users/bob/vault"),
            ("HTTPS query user path", "https://example.com/?path=/Users/bob"),
        ]

        for entry in blockedURLs {
            let action = HaloAction(label: entry.label, kind: .openURL, payload: entry.payload)
            let sanitized = ProfileTransfer.sanitizedActionsForExport(
                [bundle: [action]],
                relevantBundleIDs: [bundle],
                homeDirectoryPath: fakeHome
            )
            XCTAssertNil(
                sanitized,
                "URL with embedded user path '\(entry.label)' (\(entry.payload)) must still be dropped on export"
            )
        }
    }
}
