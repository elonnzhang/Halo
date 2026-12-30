import XCTest
@testable import HaloCore

final class DebugSessionSnapshotTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000.75)

    private let settings = SnapshotSettings(
        summonPosition: .mouse,
        doubleTapTrigger: .command,
        panelScale: 1.0,
        iconSize: 56,
        hudDiameter: 380,
        showAllProfile: true,
        autoSwitchEnabled: false,
        hapticFeedbackEnabled: true,
        directionalBeamEnabled: false
    )

    private func record(_ bundleID: String, name: String, activations: Int, ageSeconds: TimeInterval) -> UsageRecord {
        UsageRecord(
            app: AppRef(bundleID: bundleID, name: name),
            activations: activations,
            lastUsed: now.addingTimeInterval(-ageSeconds)
        )
    }

    private func makeFixture(anonymize: Bool = true) -> (DebugSessionSnapshot, [BindingProfile]) {
        let work = BindingProfile(
            name: "Secret Client Work",
            pinnedBundleIDs: ["com.acme.Secret", nil, "com.apple.Safari", "com.tinyspeck.slackmacgap"],
            overflowPinnedBundleIDs: ["com.apple.Notes"],
            slotCount: 4,
            frequencyProfile: .mruOnly,
            triggerBundleIDs: ["com.acme.Secret", "com.apple.dt.Xcode"],
            displayTrigger: .externalDisplay,
            spatialMemoryMode: true
        )
        let home = BindingProfile(
            name: "Home of Jane Doe",
            pinnedBundleIDs: ["com.apple.Notes", "com.acme.Secret", nil, nil],
            slotCount: 4,
            slotSource: .runningDockApps
        )
        let actions: [String: [HaloAction]] = [
            "com.acme.Secret": [
                HaloAction(label: "Vault", kind: .openFolder, payload: "/Users/jane/Clients/Acme"),
                HaloAction(label: "Portal", kind: .openURL, payload: "https://intranet.acme.example/token=abc123"),
            ],
            "com.apple.Safari": [
                HaloAction(label: "Script", kind: .appleScript, payload: "tell application \"Mail\" to quit"),
            ],
            "com.unpinned.App": [
                HaloAction(label: "Other", kind: .runShortcut, payload: "Private Shortcut"),
            ],
        ]
        let usage = [
            record("com.apple.Safari", name: "Safari", activations: 40, ageSeconds: 120),
            record("com.private.Diary", name: "My Diary", activations: 12, ageSeconds: 5 * 3_600),
            record("com.acme.Secret", name: "Acme Secret", activations: 12, ageSeconds: 3 * 86_400),
            record("com.acme.Secret", name: "Acme Secret (old name)", activations: 3, ageSeconds: 4 * 86_400),
        ]
        let snapshot = DebugSessionSnapshot.make(
            profiles: [work, home],
            activeProfileID: home.id,
            actions: actions,
            usageRecords: usage,
            settings: settings,
            anonymize: anonymize,
            now: now,
            haloVersion: "9.9.9",
            macOSVersion: "26.1.0"
        )
        return (snapshot, [work, home])
    }

    func test_anonymizedTokens_areStableAcrossProfilesAndUsage() {
        let (snapshot, _) = makeFixture()

        XCTAssertTrue(snapshot.anonymized)
        XCTAssertEqual(snapshot.schemaVersion, 1)
        XCTAssertEqual(snapshot.activeProfileIndex, 1)
        XCTAssertEqual(snapshot.profiles.map(\.label), ["Profile 1", "Profile 2"])

        // First-seen order: Secret, Safari, Slack, Notes (overflow), then usage-only Diary.
        XCTAssertEqual(snapshot.profiles[0].pinnedSlots, ["app-01", nil, "app-02", "app-03"])
        XCTAssertEqual(snapshot.profiles[1].pinnedSlots, ["app-04", "app-01", nil, nil])
        XCTAssertEqual(snapshot.usageSummary.map(\.appToken), ["app-02", "app-01", "app-05"])

        XCTAssertEqual(snapshot.profiles[0].overflowPinCount, 1)
        XCTAssertEqual(snapshot.profiles[0].triggerAppCount, 2)
        XCTAssertEqual(snapshot.profiles[0].customActionCount, 3)
        XCTAssertEqual(snapshot.profiles[1].customActionCount, 2)
        XCTAssertEqual(snapshot.profiles[0].frequencyProfile, .mruOnly)
        XCTAssertEqual(snapshot.profiles[0].displayTrigger, .externalDisplay)
        XCTAssertTrue(snapshot.profiles[0].spatialMemoryMode)
        XCTAssertEqual(snapshot.profiles[1].slotSource, .runningDockApps)
        XCTAssertFalse(snapshot.profiles[1].spatialMemoryMode)
        XCTAssertFalse(snapshot.settings.presenterModeEnabled)

        // Records sharing a bundle ID merge before ranking.
        XCTAssertEqual(snapshot.usageSummary.map(\.activations7d), [40, 15, 12])
    }

    func test_anonymizedJSON_leaksNoBundleIDsNamesOrPayloads() throws {
        let (snapshot, _) = makeFixture()
        let json = try XCTUnwrap(String(data: snapshot.encodedJSON(), encoding: .utf8))

        let forbidden = [
            "com.", "Safari", "Acme", "Secret", "Diary", "Jane", "Client",
            "/Users", "intranet", "token=", "https://", "tell application", "Private Shortcut",
            "Vault", "Portal", "Script",
        ]
        for needle in forbidden {
            XCTAssertFalse(json.contains(needle), "Snapshot JSON leaked \(needle)")
        }
        XCTAssertFalse(json.contains("1800000000"), "Exact timestamps must not appear")
    }

    func test_nonAnonymizedSnapshot_keepsRealIDs_butStillOmitsPayloads() throws {
        let (snapshot, _) = makeFixture(anonymize: false)
        XCTAssertFalse(snapshot.anonymized)
        XCTAssertEqual(snapshot.profiles.map(\.label), ["Secret Client Work", "Home of Jane Doe"])
        XCTAssertEqual(snapshot.profiles[0].pinnedSlots.first, "com.acme.Secret")
        XCTAssertEqual(snapshot.usageSummary.first?.appToken, "com.apple.Safari")

        let json = try XCTUnwrap(String(data: snapshot.encodedJSON(), encoding: .utf8))
        XCTAssertFalse(json.contains("/Users/jane"))
        XCTAssertFalse(json.contains("intranet"))
        XCTAssertFalse(json.contains("tell application"))
    }

    func test_jsonRoundTrip_isLossless_andSortedPretty() throws {
        let (snapshot, _) = makeFixture()
        let data = try snapshot.encodedJSON()
        let decoded = try DebugSessionSnapshot.decode(from: data)

        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.generatedAt, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(decoded.settings, settings)

        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\n"))
        XCTAssertTrue(json.contains("\"generatedAt\" : \"2027-01-15T08:00:00Z\""))
        let keys = ["activeProfileIndex", "anonymized", "generatedAt", "haloVersion", "macOSVersion", "profiles"]
        let positions = keys.compactMap { json.range(of: "\"\($0)\"")?.lowerBound }
        XCTAssertEqual(positions.count, keys.count)
        XCTAssertEqual(positions, positions.sorted())
    }

    func test_recencyBuckets() {
        func bucket(_ age: TimeInterval) -> SnapshotRecencyBucket {
            .bucket(lastUsed: now.addingTimeInterval(-age), now: now)
        }
        XCTAssertEqual(bucket(-30), .underOneHour)
        XCTAssertEqual(bucket(0), .underOneHour)
        XCTAssertEqual(bucket(3_599), .underOneHour)
        XCTAssertEqual(bucket(3_600), .underOneDay)
        XCTAssertEqual(bucket(86_399), .underOneDay)
        XCTAssertEqual(bucket(86_400), .underOneWeek)
        XCTAssertEqual(bucket(7 * 86_400 - 1), .underOneWeek)
        XCTAssertEqual(bucket(7 * 86_400), .weekOrOlder)
        XCTAssertEqual(SnapshotRecencyBucket.allCases.map(\.rawValue), ["<1h", "<24h", "<7d", ">=7d"])

        let (snapshot, _) = makeFixture()
        XCTAssertEqual(snapshot.usageSummary.map(\.lastUsedBucket), [.underOneHour, .underOneWeek, .underOneDay])
    }

    func test_usageSummary_isCappedAtThirtyEntries() {
        let records = (1...45).map { index in
            record("com.example.app\(index)", name: "App \(index)", activations: index, ageSeconds: 60)
        }
        let snapshot = DebugSessionSnapshot.make(
            profiles: [],
            activeProfileID: UUID(),
            actions: [:],
            usageRecords: records,
            settings: settings,
            now: now
        )
        XCTAssertEqual(snapshot.usageSummary.count, DebugSessionSnapshot.usageEntryLimit)
        XCTAssertEqual(snapshot.usageSummary.first?.activations7d, 45)
        XCTAssertEqual(snapshot.usageSummary.last?.activations7d, 16)
        XCTAssertEqual(snapshot.usageSummary.first?.appToken, "app-01")
        XCTAssertEqual(snapshot.usageSummary.last?.appToken, "app-30")
        XCTAssertEqual(snapshot.activeProfileIndex, 0)
    }

    @MainActor
    func test_makeFromPreferences_capturesActiveProfileAndSettings() throws {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        prefs.slotSource = .usageAndPins
        prefs.summonPosition = .center
        prefs.hapticFeedbackEnabled = false
        prefs.spatialMemoryMode = true
        prefs.presenterModeEnabled = true
        prefs.setPinnedBundleID("com.apple.Safari", at: 0)

        let snapshot = DebugSessionSnapshot.make(preferences: prefs, usageRecords: [], now: now)

        XCTAssertEqual(snapshot.profiles.count, prefs.profiles.count)
        XCTAssertEqual(snapshot.activeProfileIndex, prefs.profiles.firstIndex { $0.id == prefs.activeProfileID })
        XCTAssertEqual(snapshot.settings.summonPosition, .center)
        XCTAssertFalse(snapshot.settings.hapticFeedbackEnabled)
        XCTAssertTrue(snapshot.settings.presenterModeEnabled)
        XCTAssertEqual(snapshot.settings.hudDiameter, Double(prefs.haloDiameter))
        XCTAssertTrue(snapshot.profiles[snapshot.activeProfileIndex].spatialMemoryMode)
        XCTAssertTrue(snapshot.profiles[snapshot.activeProfileIndex].pinnedSlots.contains("app-01"))

        let encoded = try snapshot.encodedJSON()
        let decoded = try DebugSessionSnapshot.decode(from: encoded)
        XCTAssertEqual(decoded, snapshot)
        XCTAssertTrue(decoded.settings.presenterModeEnabled)
        XCTAssertTrue(decoded.profiles[decoded.activeProfileIndex].spatialMemoryMode)

        let json = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertFalse(json.contains("com.apple.Safari"), "Anonymized snapshot must not leak bundle IDs")
    }

    func test_spatialMemoryAndPresenterMode_defaultFalse_andRoundTripTrue() throws {
        let defaultProfile = SnapshotProfile(
            label: "Profile 1",
            slotCount: 6,
            slotSource: .usageAndPins,
            frequencyProfile: .balanced,
            displayTrigger: .any,
            pinnedSlots: [],
            overflowPinCount: 0,
            triggerAppCount: 0,
            customActionCount: 0
        )
        XCTAssertFalse(defaultProfile.spatialMemoryMode)
        XCTAssertFalse(settings.presenterModeEnabled)

        let presenterSettings = SnapshotSettings(
            summonPosition: .center,
            doubleTapTrigger: .leftOption,
            panelScale: 1.1,
            iconSize: 60,
            hudDiameter: 400,
            showAllProfile: true,
            autoSwitchEnabled: true,
            hapticFeedbackEnabled: false,
            directionalBeamEnabled: true,
            presenterModeEnabled: true
        )
        let profile = BindingProfile(
            name: "Demo Stage",
            pinnedBundleIDs: ["com.acme.Presenter", nil, nil, nil],
            slotCount: 4,
            spatialMemoryMode: true
        )
        let snapshot = DebugSessionSnapshot.make(
            profiles: [profile],
            activeProfileID: profile.id,
            actions: [:],
            usageRecords: [],
            settings: presenterSettings,
            anonymize: true,
            now: now,
            haloVersion: "1.3.0",
            macOSVersion: "26.1.0"
        )

        let data = try snapshot.encodedJSON()
        let decoded = try DebugSessionSnapshot.decode(from: data)
        XCTAssertEqual(decoded, snapshot)
        XCTAssertTrue(decoded.profiles[0].spatialMemoryMode)
        XCTAssertTrue(decoded.settings.presenterModeEnabled)

        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(json.contains("Demo Stage"))
        XCTAssertFalse(json.contains("com.acme.Presenter"))
    }

    func test_legacyV1SnapshotJSON_withoutSpatialMemoryOrPresenterMode_decodesDefaultsFalse() throws {
        let legacyJSON = """
        {
          "activeProfileIndex" : 0,
          "anonymized" : true,
          "generatedAt" : "2027-01-15T08:00:00Z",
          "haloVersion" : "1.2.0",
          "macOSVersion" : "26.0.0",
          "profiles" : [
            {
              "customActionCount" : 0,
              "displayTrigger" : "any",
              "frequencyProfile" : "balanced",
              "label" : "Profile 1",
              "overflowPinCount" : 0,
              "pinnedSlots" : [
                "app-01",
                null,
                null,
                null
              ],
              "slotCount" : 4,
              "slotSource" : "usageAndPins",
              "triggerAppCount" : 0
            }
          ],
          "schemaVersion" : 1,
          "settings" : {
            "autoSwitchEnabled" : false,
            "directionalBeamEnabled" : false,
            "doubleTapTrigger" : "command",
            "hapticFeedbackEnabled" : true,
            "hudDiameter" : 380,
            "iconSize" : 56,
            "panelScale" : 1,
            "showAllProfile" : true,
            "summonPosition" : "mouse"
          },
          "usageSummary" : []
        }
        """

        let decoded = try DebugSessionSnapshot.decode(from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.profiles.count, 1)
        XCTAssertFalse(decoded.profiles[0].spatialMemoryMode)
        XCTAssertFalse(decoded.settings.presenterModeEnabled)
        XCTAssertEqual(decoded.settings.appearanceMode, .system)
        XCTAssertEqual(decoded.settings.backdropOpacity, SnapshotSettings.defaultBackdropOpacity)
        XCTAssertFalse(decoded.settings.alwaysShowSlotLabels)
        XCTAssertFalse(decoded.settings.largeSlotNumbers)
        XCTAssertFalse(decoded.settings.highContrastWheel)
        XCTAssertTrue(decoded.settings.scrollToSwitch)
        XCTAssertTrue(decoded.settings.numberKeyCommit)
        XCTAssertEqual(decoded.settings.whitelistCount, 0)
    }

    @MainActor
    func test_makeFromPreferences_populatesExpandedSettingsAndRedactsWhitelistBundleIDs() throws {
        let prefs = AppPreferences(defaults: makeIsolatedDefaults())
        XCTAssertEqual(SnapshotSettings.defaultBackdropOpacity, AppPreferences.backdropOpacityDefault)
        prefs.appearanceMode = .dark
        prefs.backdropOpacity = 0.55
        prefs.alwaysShowSlotLabels = true
        prefs.largeSlotNumbers = true
        prefs.highContrastWheel = true
        prefs.scrollToSwitch = false
        prefs.numberKeyCommit = false
        prefs.whitelistedBundleIDs = [
            "com.secret.GameEngine",
            "com.acme.FullscreenApp",
            "org.private.VaultViewer",
        ]

        let snapshot = DebugSessionSnapshot.make(preferences: prefs, usageRecords: [], anonymize: true, now: now)

        XCTAssertEqual(snapshot.settings.appearanceMode, .dark)
        XCTAssertEqual(snapshot.settings.backdropOpacity, 0.55, accuracy: 1e-9)
        XCTAssertTrue(snapshot.settings.alwaysShowSlotLabels)
        XCTAssertTrue(snapshot.settings.largeSlotNumbers)
        XCTAssertTrue(snapshot.settings.highContrastWheel)
        XCTAssertFalse(snapshot.settings.scrollToSwitch)
        XCTAssertFalse(snapshot.settings.numberKeyCommit)
        XCTAssertEqual(snapshot.settings.whitelistCount, 3)

        let data = try snapshot.encodedJSON()
        let decoded = try DebugSessionSnapshot.decode(from: data)
        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.settings, snapshot.settings)

        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        for bundleID in prefs.whitelistedBundleIDs {
            XCTAssertFalse(json.contains(bundleID), "Anonymized snapshot must not leak whitelisted bundle ID \(bundleID)")
        }
        XCTAssertFalse(json.contains("GameEngine"))
        XCTAssertFalse(json.contains("FullscreenApp"))
        XCTAssertFalse(json.contains("VaultViewer"))
    }

    func test_expandedSettings_fullJSONRoundTripPreservesAllFields() throws {
        let expanded = SnapshotSettings(
            summonPosition: .center,
            doubleTapTrigger: .rightOption,
            panelScale: 1.25,
            iconSize: 64,
            hudDiameter: 420,
            showAllProfile: true,
            autoSwitchEnabled: true,
            hapticFeedbackEnabled: false,
            directionalBeamEnabled: true,
            presenterModeEnabled: true,
            appearanceMode: .light,
            backdropOpacity: 0.42,
            alwaysShowSlotLabels: true,
            largeSlotNumbers: true,
            highContrastWheel: true,
            scrollToSwitch: false,
            numberKeyCommit: false,
            whitelistCount: 4
        )
        let snapshot = DebugSessionSnapshot.make(
            profiles: [],
            activeProfileID: UUID(),
            actions: [:],
            usageRecords: [],
            settings: expanded,
            anonymize: true,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )

        let data = try snapshot.encodedJSON()
        let decoded = try DebugSessionSnapshot.decode(from: data)

        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.settings, expanded)
        XCTAssertEqual(decoded.settings.appearanceMode, .light)
        XCTAssertEqual(decoded.settings.backdropOpacity, 0.42, accuracy: 1e-9)
        XCTAssertTrue(decoded.settings.alwaysShowSlotLabels)
        XCTAssertTrue(decoded.settings.largeSlotNumbers)
        XCTAssertTrue(decoded.settings.highContrastWheel)
        XCTAssertFalse(decoded.settings.scrollToSwitch)
        XCTAssertFalse(decoded.settings.numberKeyCommit)
        XCTAssertEqual(decoded.settings.whitelistCount, 4)
    }

    func test_legacyV1SnapshotSettingsJSON_missingExpandedKeys_decodesDefaults() throws {
        let legacySettingsJSON = """
        {
          "autoSwitchEnabled" : true,
          "directionalBeamEnabled" : true,
          "doubleTapTrigger" : "command",
          "hapticFeedbackEnabled" : false,
          "hudDiameter" : 360,
          "iconSize" : 52,
          "panelScale" : 1.1,
          "presenterModeEnabled" : true,
          "showAllProfile" : false,
          "summonPosition" : "center"
        }
        """

        let decoded = try JSONDecoder().decode(SnapshotSettings.self, from: Data(legacySettingsJSON.utf8))
        XCTAssertEqual(decoded.summonPosition, .center)
        XCTAssertEqual(decoded.doubleTapTrigger, .command)
        XCTAssertEqual(decoded.panelScale, 1.1, accuracy: 1e-9)
        XCTAssertEqual(decoded.iconSize, 52, accuracy: 1e-9)
        XCTAssertEqual(decoded.hudDiameter, 360, accuracy: 1e-9)
        XCTAssertFalse(decoded.showAllProfile)
        XCTAssertTrue(decoded.autoSwitchEnabled)
        XCTAssertFalse(decoded.hapticFeedbackEnabled)
        XCTAssertTrue(decoded.directionalBeamEnabled)
        XCTAssertTrue(decoded.presenterModeEnabled)
        XCTAssertEqual(decoded.appearanceMode, .system)
        XCTAssertEqual(decoded.backdropOpacity, SnapshotSettings.defaultBackdropOpacity, accuracy: 1e-9)
        XCTAssertFalse(decoded.alwaysShowSlotLabels)
        XCTAssertFalse(decoded.largeSlotNumbers)
        XCTAssertFalse(decoded.highContrastWheel)
        XCTAssertTrue(decoded.scrollToSwitch)
        XCTAssertTrue(decoded.numberKeyCommit)
        XCTAssertEqual(decoded.whitelistCount, 0)
    }

    func test_nonFiniteSnapshotSettings_sanitizeToFiniteDefaults_andEncodeDecodeCleanly() throws {
        let badSettings = SnapshotSettings(
            summonPosition: .mouse,
            doubleTapTrigger: .command,
            panelScale: .nan,
            iconSize: .infinity,
            hudDiameter: -.infinity,
            showAllProfile: true,
            autoSwitchEnabled: false,
            hapticFeedbackEnabled: true,
            directionalBeamEnabled: false,
            backdropOpacity: .signalingNaN
        )

        XCTAssertEqual(badSettings.panelScale, 1.0)
        XCTAssertEqual(badSettings.iconSize, 48)
        XCTAssertEqual(badSettings.hudDiameter, 380)
        XCTAssertEqual(badSettings.backdropOpacity, SnapshotSettings.defaultBackdropOpacity)

        let snapshot = DebugSessionSnapshot.make(
            profiles: [],
            activeProfileID: UUID(),
            actions: [:],
            usageRecords: [],
            settings: badSettings,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )
        let data = try snapshot.encodedJSON()
        let decoded = try DebugSessionSnapshot.decode(from: data)
        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.settings.panelScale, 1.0)
        XCTAssertEqual(decoded.settings.iconSize, 48)
        XCTAssertEqual(decoded.settings.hudDiameter, 380)
        XCTAssertEqual(decoded.settings.backdropOpacity, SnapshotSettings.defaultBackdropOpacity)

        // Decoding non-conforming non-finite floats must also sanitize to finite defaults.
        let nonConformingJSON = """
        {
          "autoSwitchEnabled" : false,
          "backdropOpacity" : "-Inf",
          "directionalBeamEnabled" : false,
          "doubleTapTrigger" : "command",
          "hapticFeedbackEnabled" : true,
          "hudDiameter" : "Inf",
          "iconSize" : "NaN",
          "panelScale" : "-Inf",
          "showAllProfile" : true,
          "summonPosition" : "mouse"
        }
        """
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Inf",
            negativeInfinity: "-Inf",
            nan: "NaN"
        )
        let decodedSettings = try decoder.decode(SnapshotSettings.self, from: Data(nonConformingJSON.utf8))
        XCTAssertEqual(decodedSettings.panelScale, 1.0)
        XCTAssertEqual(decodedSettings.iconSize, 48)
        XCTAssertEqual(decodedSettings.hudDiameter, 380)
        XCTAssertEqual(decodedSettings.backdropOpacity, SnapshotSettings.defaultBackdropOpacity)
    }

    func test_topUsage_clampsNegativeActivations_andGuardsNonFiniteDates() throws {
        let records = [
            record("com.acme.Alpha", name: "Alpha", activations: 10, ageSeconds: 120),
            record("com.acme.Alpha", name: "Alpha Corrupt", activations: -4, ageSeconds: 60),
            record("com.acme.Beta", name: "Beta Corrupt", activations: -9, ageSeconds: 300),
            record("com.acme.Beta", name: "Beta", activations: 5, ageSeconds: 200),
            record("com.acme.OnlyNegative", name: "Neg", activations: -12, ageSeconds: 30),
            UsageRecord(
                app: AppRef(bundleID: "com.acme.NaNDate", name: "NaNDate"),
                activations: 2,
                lastUsed: Date(timeIntervalSinceReferenceDate: .nan)
            ),
            UsageRecord(
                app: AppRef(bundleID: "com.acme.InfDate", name: "InfDate"),
                activations: 2,
                lastUsed: Date(timeIntervalSinceReferenceDate: .infinity)
            ),
        ]

        let snapshot = DebugSessionSnapshot.make(
            profiles: [],
            activeProfileID: UUID(),
            actions: [:],
            usageRecords: records,
            settings: settings,
            anonymize: false,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )

        let byToken = Dictionary(uniqueKeysWithValues: snapshot.usageSummary.map { ($0.appToken, $0) })
        XCTAssertEqual(byToken["com.acme.Alpha"]?.activations7d, 10)
        XCTAssertEqual(byToken["com.acme.Beta"]?.activations7d, 5)
        XCTAssertNil(byToken["com.acme.OnlyNegative"])
        XCTAssertEqual(byToken["com.acme.NaNDate"]?.lastUsedBucket, .weekOrOlder)
        XCTAssertEqual(byToken["com.acme.InfDate"]?.lastUsedBucket, .weekOrOlder)

        XCTAssertEqual(
            SnapshotRecencyBucket.bucket(lastUsed: Date(timeIntervalSinceReferenceDate: .nan), now: now),
            .weekOrOlder
        )
        XCTAssertEqual(
            SnapshotRecencyBucket.bucket(lastUsed: Date(timeIntervalSinceReferenceDate: .infinity), now: now),
            .weekOrOlder
        )
        XCTAssertEqual(
            SnapshotRecencyBucket.bucket(lastUsed: Date(timeIntervalSinceReferenceDate: -.infinity), now: now),
            .weekOrOlder
        )
        XCTAssertEqual(
            SnapshotRecencyBucket.bucket(lastUsed: now, now: Date(timeIntervalSinceReferenceDate: .nan)),
            .weekOrOlder
        )
        XCTAssertEqual(
            SnapshotRecencyBucket.bucket(lastUsed: now, now: Date(timeIntervalSinceReferenceDate: -.infinity)),
            .weekOrOlder
        )
        XCTAssertEqual(
            SnapshotRecencyBucket.bucket(
                lastUsed: Date(timeIntervalSinceReferenceDate: -1e308),
                now: Date(timeIntervalSinceReferenceDate: 1e308)
            ),
            .weekOrOlder
        )

        let data = try snapshot.encodedJSON()
        let decoded = try DebugSessionSnapshot.decode(from: data)
        XCTAssertEqual(decoded, snapshot)
    }

    func test_bundleIDNormalization_dropsBlanksAndMergesTrimmedDuplicatesAcrossProfilesActionsAndUsage() throws {
        let work = BindingProfile(
            name: "Work",
            pinnedBundleIDs: ["", "  \t\n ", " com.apple.Safari ", "com.acme.Tool\n"],
            overflowPinnedBundleIDs: ["", "   ", " com.apple.Notes "],
            slotCount: 4,
            triggerBundleIDs: ["", "   \n ", " com.apple.Safari ", "com.apple.Safari\n", "com.acme.Tool"]
        )
        let home = BindingProfile(
            name: "Home",
            pinnedBundleIDs: ["com.apple.Notes", "com.apple.Safari", nil, " "],
            slotCount: 4
        )
        let actions: [String: [HaloAction]] = [
            " com.apple.Safari ": [
                HaloAction(label: "Docs", kind: .openURL, payload: "https://example.com/docs"),
            ],
            "com.apple.Safari": [
                HaloAction(label: "Downloads", kind: .openFolder, payload: "~/Downloads"),
            ],
            "\t ": [
                HaloAction(label: "Blank", kind: .openFolder, payload: "~/Desktop"),
            ],
            "com.apple.Notes\n": [
                HaloAction(label: "Notes", kind: .openFolder, payload: "~/Documents"),
            ],
        ]
        let usage = [
            record("", name: "Empty", activations: 99, ageSeconds: 10),
            record("   \n\t ", name: "Whitespace", activations: 88, ageSeconds: 20),
            record(" com.apple.Safari ", name: "Safari", activations: 7, ageSeconds: 300),
            record("com.apple.Safari\n", name: "Safari Trimmed", activations: 5, ageSeconds: 100),
            record("  com.example.Extra  ", name: "Extra", activations: 3, ageSeconds: 500),
        ]

        let anon = DebugSessionSnapshot.make(
            profiles: [work, home],
            activeProfileID: work.id,
            actions: actions,
            usageRecords: usage,
            settings: settings,
            anonymize: true,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )

        // Blank/whitespace pins become nil (no fake tokens); trimmed duplicates share one token.
        XCTAssertEqual(anon.profiles[0].pinnedSlots, [nil, nil, "app-01", "app-02"])
        XCTAssertEqual(anon.profiles[0].overflowPinCount, 1)
        XCTAssertEqual(anon.profiles[0].triggerAppCount, 2)
        XCTAssertEqual(anon.profiles[0].customActionCount, 3)
        XCTAssertEqual(anon.profiles[1].pinnedSlots, ["app-03", "app-01", nil, nil])
        XCTAssertEqual(anon.profiles[1].customActionCount, 3)

        XCTAssertEqual(anon.usageSummary.count, 2)
        XCTAssertEqual(anon.usageSummary[0], SnapshotUsageEntry(appToken: "app-01", activations7d: 12, lastUsedBucket: .underOneHour))
        XCTAssertEqual(anon.usageSummary[1], SnapshotUsageEntry(appToken: "app-04", activations7d: 3, lastUsedBucket: .underOneHour))

        // Non-anonymized output preserves trimmed canonical IDs and merges cleanly.
        let plain = DebugSessionSnapshot.make(
            profiles: [work, home],
            activeProfileID: work.id,
            actions: actions,
            usageRecords: usage,
            settings: settings,
            anonymize: false,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )
        XCTAssertEqual(plain.profiles[0].pinnedSlots, [nil, nil, "com.apple.Safari", "com.acme.Tool"])
        XCTAssertEqual(plain.profiles[0].triggerAppCount, 2)
        XCTAssertEqual(plain.profiles[1].pinnedSlots, ["com.apple.Notes", "com.apple.Safari", nil, nil])
        XCTAssertEqual(plain.usageSummary.map(\.appToken), ["com.apple.Safari", "com.example.Extra"])
        XCTAssertEqual(plain.usageSummary.map(\.activations7d), [12, 3])

        let data = try anon.encodedJSON()
        let decoded = try DebugSessionSnapshot.decode(from: data)
        XCTAssertEqual(decoded, anon)
    }

    func test_snapshotSettings_clampsNegativeWhitelistCount_onInitAndDecode() throws {
        let negativeInit = SnapshotSettings(
            summonPosition: .mouse,
            doubleTapTrigger: .command,
            panelScale: 1.0,
            iconSize: 48,
            hudDiameter: 380,
            showAllProfile: true,
            autoSwitchEnabled: false,
            hapticFeedbackEnabled: true,
            directionalBeamEnabled: false,
            whitelistCount: -7
        )
        XCTAssertEqual(negativeInit.whitelistCount, 0)

        let negativeJSON = """
        {
          "autoSwitchEnabled" : false,
          "directionalBeamEnabled" : false,
          "doubleTapTrigger" : "command",
          "hapticFeedbackEnabled" : true,
          "hudDiameter" : 380,
          "iconSize" : 48,
          "panelScale" : 1,
          "showAllProfile" : true,
          "summonPosition" : "mouse",
          "whitelistCount" : -42
        }
        """
        let decoded = try JSONDecoder().decode(SnapshotSettings.self, from: Data(negativeJSON.utf8))
        XCTAssertEqual(decoded.whitelistCount, 0)

        let positive = SnapshotSettings(
            summonPosition: .mouse,
            doubleTapTrigger: .command,
            panelScale: 1.0,
            iconSize: 48,
            hudDiameter: 380,
            showAllProfile: true,
            autoSwitchEnabled: false,
            hapticFeedbackEnabled: true,
            directionalBeamEnabled: false,
            whitelistCount: 5
        )
        XCTAssertEqual(positive.whitelistCount, 5)
        let roundTripped = try JSONDecoder().decode(SnapshotSettings.self, from: try JSONEncoder().encode(positive))
        XCTAssertEqual(roundTripped.whitelistCount, 5)
    }

    func test_systemBundleBlocklist_excludesSystemDaemonsWithoutShiftingAppTokens() {
        let records = [
            record("com.apple.loginwindow", name: "loginwindow", activations: 500, ageSeconds: 10),
            record(" com.apple.dock ", name: "Dock", activations: 300, ageSeconds: 20),
            record("com.apple.controlcenter\n", name: "Control Center", activations: 150, ageSeconds: 30),
            record("com.apple.Safari", name: "Safari", activations: 25, ageSeconds: 60),
            record("com.apple.Notes", name: "Notes", activations: 10, ageSeconds: 10 * 86_400),
            record("com.example.ZeroApp", name: "ZeroApp", activations: 0, ageSeconds: 120),
        ]

        let anon = DebugSessionSnapshot.make(
            profiles: [],
            activeProfileID: UUID(),
            actions: [:],
            usageRecords: records,
            settings: settings,
            anonymize: true,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )

        // System daemons and zero-activation records are stripped before tokenization
        // so normal active apps stay app-01..app-02, while >=7d active records are preserved.
        XCTAssertEqual(
            anon.usageSummary,
            [
                SnapshotUsageEntry(appToken: "app-01", activations7d: 25, lastUsedBucket: .underOneHour),
                SnapshotUsageEntry(appToken: "app-02", activations7d: 10, lastUsedBucket: .weekOrOlder),
            ]
        )

        let plain = DebugSessionSnapshot.make(
            profiles: [],
            activeProfileID: UUID(),
            actions: [:],
            usageRecords: records,
            settings: settings,
            anonymize: false,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )
        XCTAssertEqual(
            plain.usageSummary.map(\.appToken),
            ["com.apple.Safari", "com.apple.Notes"]
        )
    }

    func test_topUsage_excludesZeroAndNegativeActivations_withoutOverwritingRecencyOrConsumingSlotsOrTokens() {
        // 1. Zero/negative records before active apps must be excluded and must not
        //    overwrite an active app's recency bucket or shift anonymous app-XX tokens.
        let mixedRecords = [
            record("com.example.ZeroStub", name: "ZeroStub", activations: 0, ageSeconds: 5),
            record("com.example.NegStub", name: "NegStub", activations: -7, ageSeconds: 10),
            // Duplicate zero/negative stubs with much newer timestamps must not overwrite
            // the active record's older lastUsedBucket.
            record("com.example.OlderActive", name: "OlderActive", activations: 8, ageSeconds: 3 * 86_400),
            record("com.example.OlderActive", name: "OlderActive Zero", activations: 0, ageSeconds: 30),
            record("com.example.OlderActive", name: "OlderActive Neg", activations: -3, ageSeconds: 15),
            record("com.example.WeekOldActive", name: "WeekOldActive", activations: 4, ageSeconds: 10 * 86_400),
            record("com.example.WeekOldActive", name: "WeekOldActive Zero", activations: 0, ageSeconds: 20),
            UsageRecord(
                app: AppRef(bundleID: "com.example.NonFiniteActive", name: "NonFiniteActive"),
                activations: 2,
                lastUsed: Date(timeIntervalSinceReferenceDate: .nan)
            ),
            record("com.example.NonFiniteActive", name: "NonFiniteActive Zero", activations: 0, ageSeconds: 10),
        ]

        let anonMixed = DebugSessionSnapshot.make(
            profiles: [],
            activeProfileID: UUID(),
            actions: [:],
            usageRecords: mixedRecords,
            settings: settings,
            anonymize: true,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )
        XCTAssertEqual(
            anonMixed.usageSummary,
            [
                SnapshotUsageEntry(appToken: "app-01", activations7d: 8, lastUsedBucket: .underOneWeek),
                SnapshotUsageEntry(appToken: "app-02", activations7d: 4, lastUsedBucket: .weekOrOlder),
                SnapshotUsageEntry(appToken: "app-03", activations7d: 2, lastUsedBucket: .weekOrOlder),
            ]
        )

        let plainMixed = DebugSessionSnapshot.make(
            profiles: [],
            activeProfileID: UUID(),
            actions: [:],
            usageRecords: mixedRecords,
            settings: settings,
            anonymize: false,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )
        XCTAssertEqual(
            plainMixed.usageSummary.map(\.appToken),
            ["com.example.OlderActive", "com.example.WeekOldActive", "com.example.NonFiniteActive"]
        )

        // 2. Zero/negative records must not consume usageEntryLimit (30) slots or shift tokens.
        let inactiveRecords = (1...15).map { index in
            record(
                "com.example.inactive\(index)",
                name: "Inactive \(index)",
                activations: index.isMultiple(of: 2) ? 0 : -index,
                ageSeconds: 10
            )
        }
        let activeRecords = (1...DebugSessionSnapshot.usageEntryLimit).map { index in
            record(
                "com.example.active\(index)",
                name: "Active \(index)",
                activations: index,
                ageSeconds: 60
            )
        }
        let cappedSnapshot = DebugSessionSnapshot.make(
            profiles: [],
            activeProfileID: UUID(),
            actions: [:],
            usageRecords: inactiveRecords + activeRecords,
            settings: settings,
            anonymize: true,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )
        XCTAssertEqual(cappedSnapshot.usageSummary.count, DebugSessionSnapshot.usageEntryLimit)
        XCTAssertEqual(cappedSnapshot.usageSummary.first?.appToken, "app-01")
        XCTAssertEqual(cappedSnapshot.usageSummary.first?.activations7d, DebugSessionSnapshot.usageEntryLimit)
        XCTAssertEqual(cappedSnapshot.usageSummary.last?.appToken, "app-30")
        XCTAssertEqual(cappedSnapshot.usageSummary.last?.activations7d, 1)
        XCTAssertTrue(cappedSnapshot.usageSummary.allSatisfy { $0.activations7d > 0 })
    }

    func test_make_reportsSpatialMemoryInactiveForRunningDockAppsEvenWhenDormantFlagIsTrue() throws {
        let dockProfile = BindingProfile(
            name: "Dock Live",
            pinnedBundleIDs: ["com.apple.Safari", nil, nil, nil],
            slotCount: 4,
            slotSource: .runningDockApps,
            spatialMemoryMode: true
        )
        let usageProfile = BindingProfile(
            name: "Spatial Pinned",
            pinnedBundleIDs: ["com.apple.Notes", nil, nil, nil],
            slotCount: 4,
            slotSource: .usageAndPins,
            spatialMemoryMode: true
        )

        XCTAssertTrue(dockProfile.spatialMemoryMode)
        XCTAssertFalse(dockProfile.isSpatialMemoryActive)
        XCTAssertTrue(usageProfile.isSpatialMemoryActive)

        let snapshot = DebugSessionSnapshot.make(
            profiles: [dockProfile, usageProfile],
            activeProfileID: dockProfile.id,
            actions: [:],
            usageRecords: [],
            settings: settings,
            anonymize: true,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )

        XCTAssertEqual(snapshot.profiles.count, 2)
        XCTAssertEqual(snapshot.profiles[0].slotSource, .runningDockApps)
        XCTAssertFalse(snapshot.profiles[0].spatialMemoryMode)
        XCTAssertEqual(snapshot.profiles[1].slotSource, .usageAndPins)
        XCTAssertTrue(snapshot.profiles[1].spatialMemoryMode)

        let encoded = try snapshot.encodedJSON()
        let decoded = try DebugSessionSnapshot.decode(from: encoded)
        XCTAssertEqual(decoded, snapshot)
        XCTAssertFalse(decoded.profiles[0].spatialMemoryMode)
        XCTAssertTrue(decoded.profiles[1].spatialMemoryMode)
    }

    func test_make_deduplicatesOverflowPinsAndExcludesVisiblePinOverlaps() throws {
        let work = BindingProfile(
            name: "Work",
            pinnedBundleIDs: ["com.apple.Safari", nil, " com.acme.Editor ", nil],
            overflowPinnedBundleIDs: [
                "",
                "   \t\n ",
                "com.apple.Safari",      // already visible pin
                " com.acme.Editor\n",    // already visible pin (padded)
                " com.apple.Notes ",     // effective overflow #1
                "com.apple.Notes",       // duplicate overflow
                "com.acme.Calendar\t",   // effective overflow #2
                "  com.acme.Calendar  ", // duplicate overflow (padded)
            ],
            slotCount: 4
        )
        let home = BindingProfile(
            name: "Home",
            pinnedBundleIDs: ["com.apple.Notes", "com.acme.Calendar", "com.acme.UniqueHome", nil],
            slotCount: 4
        )
        let actions: [String: [HaloAction]] = [
            "com.apple.Safari": [
                HaloAction(label: "A", kind: .openURL, payload: "https://example.com/a"),
                HaloAction(label: "B", kind: .openURL, payload: "https://example.com/b"),
            ],
            " com.acme.Editor ": [
                HaloAction(label: "C", kind: .openFolder, payload: "~/Code"),
            ],
            "com.apple.Notes": [
                HaloAction(label: "D", kind: .openFolder, payload: "~/Notes"),
            ],
            "com.acme.Calendar\n": [
                HaloAction(label: "E", kind: .openURL, payload: "https://example.com/cal"),
                HaloAction(label: "F", kind: .openFolder, payload: "~/Cal"),
            ],
            "com.unreferenced.App": [
                HaloAction(label: "G", kind: .openFolder, payload: "~/Other"),
            ],
        ]
        let usage = [
            record("com.apple.Safari", name: "Safari", activations: 30, ageSeconds: 60),
            record("com.acme.Calendar", name: "Calendar", activations: 20, ageSeconds: 120),
            record("com.acme.UsageOnly", name: "UsageOnly", activations: 10, ageSeconds: 180),
        ]

        let anon = DebugSessionSnapshot.make(
            profiles: [work, home],
            activeProfileID: work.id,
            actions: actions,
            usageRecords: usage,
            settings: settings,
            anonymize: true,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )

        // First-seen token order: Safari=app-01, Editor=app-02, Notes=app-03, Calendar=app-04,
        // UniqueHome=app-05, UsageOnly=app-06 (no phantom token skips from blanks/duplicates/overlaps).
        XCTAssertEqual(anon.profiles[0].pinnedSlots, ["app-01", nil, "app-02", nil])
        XCTAssertEqual(anon.profiles[0].overflowPinCount, 2)
        XCTAssertEqual(anon.profiles[0].customActionCount, 6)
        XCTAssertEqual(anon.profiles[1].pinnedSlots, ["app-03", "app-04", "app-05", nil])
        XCTAssertEqual(anon.profiles[1].overflowPinCount, 0)
        XCTAssertEqual(anon.profiles[1].customActionCount, 3)
        XCTAssertEqual(anon.usageSummary.map(\.appToken), ["app-01", "app-04", "app-06"])

        let plain = DebugSessionSnapshot.make(
            profiles: [work, home],
            activeProfileID: work.id,
            actions: actions,
            usageRecords: usage,
            settings: settings,
            anonymize: false,
            now: now,
            haloVersion: "1.4.0",
            macOSVersion: "26.1.0"
        )
        XCTAssertEqual(plain.profiles[0].overflowPinCount, 2)
        XCTAssertEqual(plain.profiles[0].customActionCount, 6)
        XCTAssertEqual(plain.profiles[0].pinnedSlots, ["com.apple.Safari", nil, "com.acme.Editor", nil])
        XCTAssertEqual(plain.usageSummary.map(\.appToken), ["com.apple.Safari", "com.acme.Calendar", "com.acme.UsageOnly"])

        let roundTripped = try DebugSessionSnapshot.decode(from: try anon.encodedJSON())
        XCTAssertEqual(roundTripped, anon)
    }

    func test_snapshotProfile_clampsNegativeCounts_onInitAndDecode() throws {
        let negativeInit = SnapshotProfile(
            label: "Profile 1",
            slotCount: 6,
            slotSource: .usageAndPins,
            frequencyProfile: .balanced,
            displayTrigger: .any,
            pinnedSlots: ["app-01", nil],
            overflowPinCount: -3,
            triggerAppCount: -5,
            customActionCount: -9
        )
        XCTAssertEqual(negativeInit.overflowPinCount, 0)
        XCTAssertEqual(negativeInit.triggerAppCount, 0)
        XCTAssertEqual(negativeInit.customActionCount, 0)

        let negativeJSON = """
        {
          "customActionCount" : -99,
          "displayTrigger" : "any",
          "frequencyProfile" : "balanced",
          "label" : "Profile 1",
          "overflowPinCount" : -1,
          "pinnedSlots" : [
            "app-01",
            null
          ],
          "slotCount" : 6,
          "slotSource" : "usageAndPins",
          "spatialMemoryMode" : true,
          "triggerAppCount" : -12
        }
        """
        let decodedNegative = try JSONDecoder().decode(SnapshotProfile.self, from: Data(negativeJSON.utf8))
        XCTAssertEqual(decodedNegative.overflowPinCount, 0)
        XCTAssertEqual(decodedNegative.triggerAppCount, 0)
        XCTAssertEqual(decodedNegative.customActionCount, 0)
        XCTAssertTrue(decodedNegative.spatialMemoryMode)

        let nonNegative = SnapshotProfile(
            label: "Profile 2",
            slotCount: 8,
            slotSource: .runningDockApps,
            frequencyProfile: .mfuOnly,
            displayTrigger: .externalDisplay,
            pinnedSlots: ["app-01", "app-02"],
            overflowPinCount: 2,
            triggerAppCount: 4,
            customActionCount: 7,
            spatialMemoryMode: false
        )
        XCTAssertEqual(nonNegative.overflowPinCount, 2)
        XCTAssertEqual(nonNegative.triggerAppCount, 4)
        XCTAssertEqual(nonNegative.customActionCount, 7)

        let roundTripped = try JSONDecoder().decode(SnapshotProfile.self, from: try JSONEncoder().encode(nonNegative))
        XCTAssertEqual(roundTripped, nonNegative)
        XCTAssertEqual(roundTripped.overflowPinCount, 2)
        XCTAssertEqual(roundTripped.triggerAppCount, 4)
        XCTAssertEqual(roundTripped.customActionCount, 7)
    }
}
