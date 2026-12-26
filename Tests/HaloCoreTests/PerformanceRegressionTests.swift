import CoreGraphics
import Foundation
import XCTest
@testable import HaloCore

/// Deterministic large-dataset stress and performance regression tests for
/// HaloCore hot paths. Uses generous wall-clock budgets so CI stays flake-free
/// while catching accidental O(N³) regressions, NaN/Inf drift, or privacy leaks.
final class PerformanceRegressionTests: XCTestCase {
    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - 1. WheelSlotResolver (36-slot multi-ring + 200 records + full hue conflict)

    func test_wheelSlotResolver_36SlotMultiRing_200Records_fullColorConflict_100Iterations() {
        let usageRecords: [UsageRecord] = (0..<200).map { i in
            let bundleID = String(format: "com.bench.app.%03d", i)
            let activations = ((200 - i) * 17) + (i % 7) * 3 + 1
            let ageSeconds = Double((i * 193) % 500_000)
            return UsageRecord(
                app: AppRef(bundleID: bundleID, name: "App \(i)"),
                activations: activations,
                lastUsed: fixedNow.addingTimeInterval(-ageSeconds)
            )
        }

        // 42 open Dock apps (exceeds 36-slot 3-ring cap) + 4 explicit pins.
        let runningDockIDs: [String] = (0..<42).map { String(format: "com.bench.app.%03d", $0) }
        var pinned: [String?] = Array(repeating: nil, count: 12)
        pinned[0] = "com.bench.app.000"
        pinned[3] = "com.bench.app.015"
        pinned[6] = "com.bench.app.030"
        pinned[9] = "com.bench.app.045"

        // Full conflict palette: every single candidate shares nearly the same
        // blue hue so IdentityConflictResolver must spread all 36 slots.
        let conflictingPalette: [String: IdentityColor] = Dictionary(
            uniqueKeysWithValues: (0..<200).map { i in
                let bundleID = String(format: "com.bench.app.%03d", i)
                let hue = 215.0 + Double(i % 5) * 0.4
                return (bundleID, IdentityColor(lightness: 0.66, chroma: 0.18, hue: hue))
            }
        )
        let appRefs: [String: AppRef] = Dictionary(
            uniqueKeysWithValues: (0..<200).map { i in
                let bundleID = String(format: "com.bench.app.%03d", i)
                return (bundleID, AppRef(bundleID: bundleID, name: "App \(i)"))
            }
        )

        let resolver = IdentityConflictResolver()
        let start = ProcessInfo.processInfo.systemUptime
        var firstSnapshot: WheelSlotSnapshot?

        for _ in 0..<100 {
            let snapshot = WheelSlotResolver.resolve(
                slotCount: 12,
                frequencyProfile: .balanced,
                pinnedBundleIDs: pinned,
                usageRecords: usageRecords,
                identityOverride: { _ in nil },
                appRef: { appRefs[$0] ?? AppRef(bundleID: $0, name: $0) },
                extractColor: { conflictingPalette[$0] },
                resolver: resolver,
                slotSource: .runningDockApps,
                runningBundleIDs: runningDockIDs
            )
            if let expected = firstSnapshot {
                XCTAssertEqual(snapshot, expected, "Repeated resolves must be 100% deterministic")
            } else {
                firstSnapshot = snapshot
            }
        }

        let elapsed = ProcessInfo.processInfo.systemUptime - start
        XCTAssertLessThan(elapsed, 1.0, "100× 36-slot multi-ring resolves with full hue conflict exceeded 1.0s (\(elapsed)s)")

        guard let snapshot = firstSnapshot else {
            return XCTFail("Expected a resolved snapshot")
        }
        XCTAssertEqual(snapshot.displaySlotCount, WheelSlotResolver.maxDynamicSlotCount)
        XCTAssertEqual(snapshot.displaySlotCount, 36)
        XCTAssertEqual(snapshot.appCount, 36)
        XCTAssertEqual(snapshot.coloredAppCount, 36)

        // All 36 slots hold unique apps with finite OKLCH channels.
        let resolvedIDs = snapshot.slots.compactMap { $0.app?.bundleID }
        XCTAssertEqual(Set(resolvedIDs).count, 36)
        for slot in snapshot.slots {
            XCTAssertTrue(slot.identityColor.lightness.isFinite)
            XCTAssertTrue(slot.identityColor.chroma.isFinite)
            XCTAssertTrue(slot.identityColor.hue.isFinite)
            XCTAssertGreaterThan(slot.identityColor.chroma, 0)
            XCTAssertGreaterThanOrEqual(slot.identityColor.hue, 0)
            XCTAssertLessThan(slot.identityColor.hue, 360)
        }
    }

    // MARK: - 2. UsageInsights.analyze (200 7-day high-frequency records)

    func test_usageInsights_analyze_200HighFrequencyRecords_sharesSumToOneAndMonotonic() {
        var records: [UsageRecord] = (0..<200).map { i in
            let bundleID = String(format: "com.insights.app.%03d", i)
            let activations = 5000 - i * 21 + (i % 3) * 5
            // Spread timestamps strictly within the 7-day window.
            let ageSeconds = Double((i * 2_711) % Int(UsageStore.windowSeconds - 600)) + 60
            return UsageRecord(
                app: AppRef(bundleID: bundleID, name: "Insights App \(i)"),
                activations: activations,
                lastUsed: fixedNow.addingTimeInterval(-ageSeconds)
            )
        }
        // Add duplicate entries for a few apps (tests canonicalization) and
        // stale >7d records (must be excluded from 7-day totals).
        for i in 0..<10 {
            let bundleID = String(format: "com.insights.app.%03d", i)
            records.append(UsageRecord(
                app: AppRef(bundleID: bundleID, name: "Insights App \(i)"),
                activations: 25,
                lastUsed: fixedNow.addingTimeInterval(-Double(i + 1) * 30)
            ))
        }
        for i in 0..<5 {
            records.append(UsageRecord(
                app: AppRef(bundleID: "com.insights.stale.\(i)", name: "Stale \(i)"),
                activations: 999,
                lastUsed: fixedNow.addingTimeInterval(-(UsageStore.windowSeconds + 3_600))
            ))
        }

        let pinned: [String?] = [
            "com.insights.app.050",
            nil, nil,
            "com.insights.app.120",
            nil, nil, nil, nil, nil, nil, nil, nil,
        ]

        let start = ProcessInfo.processInfo.systemUptime
        var reports: [UsageInsightsReport] = []
        for profile in FrequencyProfile.allCases {
            reports.append(UsageInsights.analyze(
                slotCount: 12,
                frequencyProfile: profile,
                pinnedBundleIDs: pinned,
                records: records,
                now: fixedNow
            ))
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        XCTAssertLessThan(elapsed, 1.0, "UsageInsights.analyze across 3 profiles for 200 records exceeded 1.0s (\(elapsed)s)")

        for report in reports {
            XCTAssertEqual(report.trackedAppCount, 200)
            XCTAssertEqual(report.slots.count, 12)
            XCTAssertEqual(report.slots.count + report.runnerUps.count, 200)
            XCTAssertGreaterThan(report.totalActivations7d, 0)

            var shareSum = 0.0
            for slot in report.slots {
                XCTAssertTrue(slot.normalizedScore.isFinite)
                XCTAssertTrue(slot.activationShare.isFinite)
                XCTAssertGreaterThanOrEqual(slot.normalizedScore, 0)
                XCTAssertLessThanOrEqual(slot.normalizedScore, 1.0 + 1e-12)
                XCTAssertGreaterThanOrEqual(slot.activationShare, 0)
                XCTAssertLessThanOrEqual(slot.activationShare, 1.0 + 1e-12)
                shareSum += slot.activationShare
            }
            for runnerUp in report.runnerUps {
                XCTAssertTrue(runnerUp.normalizedScore.isFinite)
                XCTAssertTrue(runnerUp.activationShare.isFinite)
                XCTAssertGreaterThanOrEqual(runnerUp.normalizedScore, 0)
                XCTAssertLessThanOrEqual(runnerUp.normalizedScore, 1.0 + 1e-12)
                XCTAssertGreaterThanOrEqual(runnerUp.activationShare, 0)
                XCTAssertLessThanOrEqual(runnerUp.activationShare, 1.0 + 1e-12)
                shareSum += runnerUp.activationShare
            }
            XCTAssertEqual(shareSum, 1.0, accuracy: 1e-9, "7-day activation shares must sum to 1.0")

            // Monotonic non-increasing ordering of runner-ups.
            switch report.frequencyProfile {
            case .mfuOnly, .balanced:
                for pair in zip(report.runnerUps, report.runnerUps.dropFirst()) {
                    XCTAssertGreaterThanOrEqual(pair.0.activations7d, pair.1.activations7d)
                }
                if report.frequencyProfile == .mfuOnly {
                    let mfuSlots = report.slots.filter { $0.source == .mfu }
                    for pair in zip(mfuSlots, mfuSlots.dropFirst()) {
                        XCTAssertGreaterThanOrEqual(pair.0.activations7d, pair.1.activations7d)
                    }
                }
            case .mruOnly:
                for pair in zip(report.runnerUps, report.runnerUps.dropFirst()) {
                    XCTAssertGreaterThanOrEqual(pair.0.lastUsed, pair.1.lastUsed)
                }
            }
        }
    }

    // MARK: - 3. ProfileTransfer encode / decode (12 profiles × 12 slots × 3 custom actions)

    func test_profileTransfer_12Profiles_12Slots_3CustomActions_roundTripAndPrivacySanitization() throws {
        let fakeHome = "/Users/alice"
        var profiles: [BindingProfile] = []
        var actions: [String: [HaloAction]] = [:]

        let freqProfiles = FrequencyProfile.allCases
        let displayTriggers: [ProfileDisplayTrigger] = [.any, .builtInOnly, .externalDisplay]

        for p in 0..<12 {
            let pins: [String?] = (0..<12).map { s in
                String(format: "com.transfer.p%02d.s%02d", p, s)
            }
            let overflow = [
                String(format: "com.transfer.p%02d.overflow0", p),
                String(format: "com.transfer.p%02d.overflow1", p),
            ]
            var overrides: [String: IdentityColor] = [:]
            for s in 0..<12 {
                let id = String(format: "com.transfer.p%02d.s%02d", p, s)
                overrides[id] = IdentityColor(
                    lightness: 0.65,
                    chroma: 0.16,
                    hue: Double((p * 30 + s * 11) % 360)
                )

                // Profile 11 carries privacy-probe sensitive actions that must be
                // stripped on export; Profiles 0..<11 carry 3 safe actions each
                // (including a home-directory folder path that folds to `~`).
                if p == 11 && s < 3 {
                    actions[id] = [
                        HaloAction(label: "Danger Script", kind: .appleScript, payload: "tell application \"Finder\" to quit"),
                        HaloAction(label: "Other User", kind: .openFolder, payload: "/Users/bob/PrivateVault"),
                        HaloAction(label: "Leaked URL", kind: .openURL, payload: "obsidian://open?path=%2FUsers%2Falice%2FSecretNotes"),
                    ]
                } else {
                    actions[id] = [
                        HaloAction(label: "Quick New", kind: .keyboardShortcut, payload: "cmd+n"),
                        HaloAction(label: "Workspace", kind: .openFolder, payload: "\(fakeHome)/Projects/p\(p)-s\(s)"),
                        HaloAction(label: "Docs", kind: .openURL, payload: "https://docs.example.com/p\(p)/s\(s)"),
                    ]
                }
            }

            profiles.append(BindingProfile(
                name: "Profile \(p + 1)",
                pinnedBundleIDs: pins,
                overflowPinnedBundleIDs: overflow,
                identityOverrides: overrides,
                slotCount: 12,
                tint: IdentityColor(lightness: 0.68, chroma: 0.14, hue: Double(p * 30)),
                frequencyProfile: freqProfiles[p % freqProfiles.count],
                triggerBundleIDs: [String(format: "com.transfer.trigger.%02d", p)],
                slotSource: p == 0 ? .runningDockApps : .usageAndPins,
                displayTrigger: displayTriggers[p % displayTriggers.count]
            ))
        }

        let start = ProcessInfo.processInfo.systemUptime
        let data = try ProfileTransfer.encode(
            profiles: profiles,
            exportedAt: fixedNow,
            actions: actions,
            homeDirectoryPath: fakeHome
        )
        let decoded = try ProfileTransfer.decode(data)
        let elapsed = ProcessInfo.processInfo.systemUptime - start

        XCTAssertLessThan(elapsed, 1.0, "12×12×3 ProfileTransfer encode+decode exceeded 1.0s (\(elapsed)s)")
        XCTAssertEqual(decoded.schemaVersion, ProfileTransferDocument.currentSchemaVersion)
        XCTAssertEqual(decoded.exportedAt, fixedNow)
        XCTAssertEqual(decoded.profiles.count, 12)

        for (index, exported) in decoded.profiles.enumerated() {
            let source = profiles[index]
            XCTAssertEqual(exported.name, source.name)
            XCTAssertEqual(exported.slotCount, 12)
            XCTAssertEqual(exported.pinnedBundleIDs, source.pinnedBundleIDs)
            XCTAssertEqual(exported.overflowPins, source.overflowPinnedBundleIDs)
            XCTAssertEqual(exported.identityOverrides, source.identityOverrides)
            XCTAssertEqual(exported.frequencyProfile, source.frequencyProfile)
            XCTAssertEqual(exported.ambientTint, source.tint)
            XCTAssertEqual(exported.triggerBundleIDs, source.triggerBundleIDs)

            let map = exported.customActions ?? [:]
            if index < 11 {
                XCTAssertEqual(map.count, 12)
                for s in 0..<12 {
                    let id = String(format: "com.transfer.p%02d.s%02d", index, s)
                    let list = try XCTUnwrap(map[id])
                    XCTAssertEqual(list.count, 3)
                    XCTAssertEqual(list[0].kind, .keyboardShortcut)
                    XCTAssertEqual(list[1].kind, .openFolder)
                    XCTAssertEqual(list[1].payload, "~/Projects/p\(index)-s\(s)")
                    XCTAssertEqual(list[2].kind, .openURL)
                }
            } else {
                // First 3 slots carried only forbidden actions → must be completely absent.
                for s in 0..<3 {
                    let id = String(format: "com.transfer.p11.s%02d", s)
                    XCTAssertNil(map[id])
                }
                XCTAssertEqual(map.count, 9)
            }
        }

        // Privacy assertions on raw JSON wire output.
        let jsonText = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(jsonText.contains("/Users/alice"), "Home directory leaked into exported JSON")
        XCTAssertFalse(jsonText.contains("/Users/bob"), "Other user directory leaked into exported JSON")
        XCTAssertFalse(jsonText.contains("/Users/"), "Raw /Users/ path leaked into exported JSON")
        XCTAssertFalse(jsonText.contains("appleScript"), "AppleScript kind leaked into exported JSON")
        XCTAssertFalse(jsonText.contains("tell application"), "AppleScript body leaked into exported JSON")
        XCTAssertFalse(jsonText.contains("PrivateVault"), "Private folder name leaked into exported JSON")
        XCTAssertFalse(jsonText.contains("SecretNotes"), "Percent-encoded private URL leaked into exported JSON")
    }

    // MARK: - 4. DebugSessionSnapshot.make (large dataset anonymization + token consistency)

    func test_debugSessionSnapshot_largeDataset_zeroBundleIDLeakAndConsistentTokens() throws {
        // Shared pool of 60 apps so multiple profiles, overflow pins, and usage
        // records cross-reference the same bundle IDs.
        let allBundleIDs: [String] = (0..<200).map { i in
            String(format: "com.secretcorp.internal.app%03d", i)
        }

        var profiles: [BindingProfile] = []
        var actions: [String: [HaloAction]] = [:]

        for p in 0..<12 {
            // Overlapping windows across the first 48 apps so cross-profile
            // token consistency is heavily exercised.
            let pins: [String?] = (0..<12).map { s in
                allBundleIDs[(p * 3 + s) % 48]
            }
            let overflow = [
                allBundleIDs[(p * 5 + 48) % 60],
                allBundleIDs[(p * 5 + 49) % 60],
            ]
            profiles.append(BindingProfile(
                name: "Confidential Client \(p)",
                pinnedBundleIDs: pins,
                overflowPinnedBundleIDs: overflow,
                slotCount: 12,
                frequencyProfile: .balanced,
                triggerBundleIDs: [allBundleIDs[p]],
                slotSource: p == 0 ? .runningDockApps : .usageAndPins
            ))
        }

        for i in 0..<60 {
            actions[allBundleIDs[i]] = [
                HaloAction(label: "Secret Folder", kind: .openFolder, payload: "/Users/alice/Client\(i)"),
                HaloAction(label: "Token URL", kind: .openURL, payload: "https://internal.secretcorp.test/?token=secret-\(i)"),
                HaloAction(label: "Private Script", kind: .appleScript, payload: "tell application \"Mail\" to activate"),
            ]
        }

        // 200 usage records where the top 30 intentionally include shared pinned
        // apps (0..<20) plus 10 unpinned apps (100..<110).
        let usageRecords: [UsageRecord] = (0..<200).map { i in
            let activations: Int
            if i < 20 {
                activations = 1_000 - i * 10
            } else if (100..<110).contains(i) {
                activations = 700 - (i - 100) * 10
            } else {
                activations = max(1, 200 - i)
            }
            return UsageRecord(
                app: AppRef(bundleID: allBundleIDs[i], name: "Secret App \(i)"),
                activations: activations,
                lastUsed: fixedNow.addingTimeInterval(-Double((i + 1) * 180))
            )
        }

        let settings = SnapshotSettings(
            summonPosition: .mouse,
            doubleTapTrigger: .command,
            panelScale: 1.0,
            iconSize: 56,
            hudDiameter: 380,
            showAllProfile: true,
            autoSwitchEnabled: true,
            hapticFeedbackEnabled: true,
            directionalBeamEnabled: true
        )

        let start = ProcessInfo.processInfo.systemUptime
        let snapshot = DebugSessionSnapshot.make(
            profiles: profiles,
            activeProfileID: profiles[4].id,
            actions: actions,
            usageRecords: usageRecords,
            settings: settings,
            anonymize: true,
            now: fixedNow,
            haloVersion: "1.0.0",
            macOSVersion: "26.0.0"
        )
        let jsonData = try snapshot.encodedJSON()
        let decoded = try DebugSessionSnapshot.decode(from: jsonData)
        let elapsed = ProcessInfo.processInfo.systemUptime - start

        XCTAssertLessThan(elapsed, 1.0, "Large DebugSessionSnapshot make+encode+decode exceeded 1.0s (\(elapsed)s)")
        XCTAssertEqual(decoded, snapshot)
        XCTAssertTrue(snapshot.anonymized)
        XCTAssertEqual(snapshot.activeProfileIndex, 4)
        XCTAssertEqual(snapshot.profiles.count, 12)
        XCTAssertEqual(snapshot.usageSummary.count, DebugSessionSnapshot.usageEntryLimit)

        // Zero real bundle ID, profile name, or action payload leakage in JSON.
        let jsonText = try XCTUnwrap(String(data: jsonData, encoding: .utf8))
        XCTAssertFalse(jsonText.contains("com.secretcorp."), "Real bundle ID leaked into anonymized snapshot")
        XCTAssertFalse(jsonText.contains("Confidential Client"), "Real profile name leaked into anonymized snapshot")
        XCTAssertFalse(jsonText.contains("Secret App"), "Real app name leaked into anonymized snapshot")
        XCTAssertFalse(jsonText.contains("/Users/alice"), "Local path leaked into anonymized snapshot")
        XCTAssertFalse(jsonText.contains("secret-"), "Action URL token leaked into anonymized snapshot")
        XCTAssertFalse(jsonText.contains("tell application"), "AppleScript payload leaked into anonymized snapshot")

        // Verify bijection & cross-reference consistency between profiles and usage.
        var bundleToToken: [String: String] = [:]
        var tokenToBundle: [String: String] = [:]

        for (pIndex, sourceProfile) in profiles.enumerated() {
            let snapProfile = snapshot.profiles[pIndex]
            XCTAssertEqual(snapProfile.label, "Profile \(pIndex + 1)")
            XCTAssertEqual(snapProfile.pinnedSlots.count, sourceProfile.pinnedBundleIDs.count)

            for (sIndex, rawID) in sourceProfile.pinnedBundleIDs.enumerated() {
                guard let bundleID = rawID else {
                    XCTAssertNil(snapProfile.pinnedSlots[sIndex])
                    continue
                }
                let token = try XCTUnwrap(snapProfile.pinnedSlots[sIndex])
                XCTAssertTrue(token.hasPrefix("app-"), "Expected anonymized token, got \(token)")
                if let seen = bundleToToken[bundleID] {
                    XCTAssertEqual(token, seen, "Bundle ID \(bundleID) received inconsistent tokens across profiles")
                } else {
                    bundleToToken[bundleID] = token
                }
                if let reverse = tokenToBundle[token] {
                    XCTAssertEqual(reverse, bundleID, "Distinct bundle IDs collided on token \(token)")
                } else {
                    tokenToBundle[token] = bundleID
                }
            }
        }

        // Top 20 usage entries correspond to allBundleIDs[0..<20], which were
        // pinned in profiles and must carry the exact same anonymized tokens.
        for i in 0..<20 {
            let entry = snapshot.usageSummary[i]
            let expectedToken = try XCTUnwrap(bundleToToken[allBundleIDs[i]])
            XCTAssertEqual(entry.appToken, expectedToken, "Usage token must match profile pin token for shared app \(i)")
            XCTAssertEqual(entry.activations7d, 1_000 - i * 10)
        }
    }

    // MARK: - 5. Multi-Mode UsageInsights (1,000 records × Spatial Memory & 36 Open Dock Apps)

    func test_usageInsights_1000Records_spatialMemoryAndRunningDockApps_underBudget() {
        let records: [UsageRecord] = (0..<1_000).map { i in
            let bundleID = String(format: "com.scale.app.%04d", i)
            let ageSeconds = Double((i * 577) % Int(UsageStore.windowSeconds - 600)) + 30
            return UsageRecord(
                app: AppRef(bundleID: bundleID, name: "Scale App \(i)"),
                activations: 2_000 - i,
                lastUsed: fixedNow.addingTimeInterval(-ageSeconds)
            )
        }
        let runningDockIDs: [String] = (0..<48).map { String(format: "com.scale.app.%04d", $0 * 5) }
        var pinned: [String?] = Array(repeating: nil, count: 12)
        pinned[0] = "com.scale.app.0001"
        pinned[4] = "com.scale.app.0011"
        pinned[8] = "com.scale.app.0021"

        let start = ProcessInfo.processInfo.systemUptime
        let spatial = UsageInsights.analyze(
            slotCount: 12,
            frequencyProfile: .balanced,
            pinnedBundleIDs: pinned,
            records: records,
            now: fixedNow,
            spatialMemoryMode: true
        )
        let openApps = UsageInsights.analyze(
            slotCount: 12,
            frequencyProfile: .balanced,
            pinnedBundleIDs: pinned,
            records: records,
            now: fixedNow,
            slotSource: .runningDockApps,
            runningBundleIDs: runningDockIDs
        )
        let elapsed = ProcessInfo.processInfo.systemUptime - start

        XCTAssertLessThan(elapsed, 0.5, "Multi-mode UsageInsights over 1,000 records exceeded 0.5s (\(elapsed)s)")

        XCTAssertEqual(spatial.slotCount, 12)
        XCTAssertEqual(spatial.slots.filter { $0.source == .pinned }.count, 3)
        XCTAssertEqual(spatial.slots.filter { $0.source == .empty }.count, 9)
        XCTAssertEqual(spatial.runnerUps.count, 997)

        XCTAssertEqual(openApps.slotCount, WheelSlotResolver.maxDynamicSlotCount)
        XCTAssertEqual(openApps.slots.filter { $0.source == .pinned }.count, 3)
        XCTAssertEqual(openApps.slots.filter { $0.source == .openApp }.count, 33)
        XCTAssertEqual(openApps.runnerUps.count, 964)
    }

    // MARK: - 6. DominantColorExtractor (96×96 & 256×256 zero-copy extraction)

    private func makeSyntheticBrandIcon(
        side: Int,
        glyphRGBA: (UInt8, UInt8, UInt8, UInt8)
    ) throws -> CGImage {
        let cs = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let data = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        let inset = side / 4
        let glyphBounds = inset..<(side - inset)
        for y in 0..<side {
            for x in 0..<side {
                let i = (y * side + x) * 4
                if glyphBounds.contains(x) && glyphBounds.contains(y) {
                    // Premultiplied RGBA8 chromatic brand glyph
                    data[i + 0] = glyphRGBA.0
                    data[i + 1] = glyphRGBA.1
                    data[i + 2] = glyphRGBA.2
                    data[i + 3] = glyphRGBA.3
                } else {
                    // Near-white card background (must be ignored by lightnessHigh)
                    data[i + 0] = 250
                    data[i + 1] = 250
                    data[i + 2] = 250
                    data[i + 3] = 255
                }
            }
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    func test_dominantColorExtractor_96And256SyntheticBitmaps_accuracyParityAndBudget() throws {
        let extractor = DominantColorExtractor()
        // Vivid cyan-blue brand glyph on white card
        let icon96 = try makeSyntheticBrandIcon(side: 96, glyphRGBA: (28, 132, 245, 255))
        // Vivid emerald brand glyph on white card
        let icon256 = try makeSyntheticBrandIcon(side: 256, glyphRGBA: (32, 196, 98, 255))

        // Direct ctx.data path must be bit-identical to pre-rasterized bitmap path at 96×96.
        let extracted96 = try XCTUnwrap(extractor.extract(from: icon96))
        let preRasterized96 = try XCTUnwrap(extractor.extract(fromPreRasterizedBitmap: icon96))
        XCTAssertEqual(extracted96.lightness, preRasterized96.lightness, accuracy: 1e-12)
        XCTAssertEqual(extracted96.chroma, preRasterized96.chroma, accuracy: 1e-12)
        XCTAssertEqual(extracted96.hue, preRasterized96.hue, accuracy: 1e-12)

        let expectedBlue = IdentityColor.fromSRGB(r: 28.0 / 255.0, g: 132.0 / 255.0, b: 245.0 / 255.0)
        XCTAssertEqual(extracted96.hue, expectedBlue.hue, accuracy: 2.0)

        let extracted256 = try XCTUnwrap(extractor.extract(from: icon256))
        let expectedGreen = IdentityColor.fromSRGB(r: 32.0 / 255.0, g: 196.0 / 255.0, b: 98.0 / 255.0)
        XCTAssertEqual(extracted256.hue, expectedGreen.hue, accuracy: 2.0)
        XCTAssertTrue(extracted256.lightness.isFinite && extracted256.chroma.isFinite && extracted256.hue.isFinite)

        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<40 {
            let c96 = extractor.extract(from: icon96)
            XCTAssertEqual(c96, extracted96)
        }
        for _ in 0..<20 {
            let c256 = extractor.extract(from: icon256)
            XCTAssertEqual(c256, extracted256)
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        XCTAssertLessThan(
            elapsed,
            2.0,
            "40× 96×96 + 20× 256×256 DominantColorExtractor.extract exceeded 2.0s (\(elapsed)s)"
        )
    }
}
