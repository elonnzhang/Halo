import Combine
import XCTest
@testable import HaloCore

final class Wave175ProfilesAndTransferCaseTests: XCTestCase {
    private func freshDefaults() -> UserDefaults { makeIsolatedDefaults() }

    // MARK: - BindingProfile

    func test_bindingProfile_launchablePinnedBundleIDs_deduplicatesCaseVariantsPreservingFirstCasing() {
        let profile = BindingProfile(
            name: "Mixed",
            pinnedBundleIDs: [
                "  com.microsoft.VSCode ",
                "com.microsoft.vscode",
                "com.apple.Safari",
                "COM.APPLE.SAFARI",
                "com.apple.Notes",
                "com.apple.Terminal",
            ],
            slotCount: 5
        )
        XCTAssertEqual(profile.launchablePinnedBundleIDs, [
            "com.microsoft.VSCode",
            "com.apple.Safari",
            "com.apple.Notes",
        ])
    }

    func test_bindingProfile_resizingShrinkExpandAndSameSize_deduplicatesCaseVariants() {
        // Shrink: skips spilled case-variants already visible or in overflow.
        let shrinkSource = BindingProfile(
            name: "Shrink",
            pinnedBundleIDs: [
                "com.microsoft.VSCode",
                "com.apple.Safari",
                "com.apple.Notes",
                "com.apple.Terminal",
                "com.microsoft.vscode", // duplicate of visible slot 0
                "com.figma.Desktop",
                "COM.FIGMA.DESKTOP",    // duplicate of spilled slot 5
                "com.apple.Mail",       // already in overflow as different case
            ],
            overflowPinnedBundleIDs: ["COM.APPLE.SAFARI", "com.apple.mail", "COM.APPLE.MAIL"],
            slotCount: 8
        )
        let shrunk = shrinkSource.resizing(slotCount: 4)
        XCTAssertEqual(shrunk.pinnedBundleIDs, [
            "com.microsoft.VSCode",
            "com.apple.Safari",
            "com.apple.Notes",
            "com.apple.Terminal",
        ])
        XCTAssertEqual(shrunk.overflowPinnedBundleIDs, ["com.apple.mail", "com.figma.Desktop"])

        // Expand: refills leading empty slots skipping case-variants already visible and deduplicating overflow.
        let growSource = BindingProfile(
            name: "Grow",
            pinnedBundleIDs: ["com.microsoft.VSCode", nil, "COM.MICROSOFT.VSCODE", nil],
            overflowPinnedBundleIDs: [
                "com.microsoft.vscode",
                "com.apple.Notes",
                "COM.APPLE.NOTES",
                "com.apple.Mail",
                "com.apple.Terminal",
                "com.figma.Desktop",
                "COM.FIGMA.DESKTOP",
            ],
            slotCount: 4
        )
        let grown = growSource.resizing(slotCount: 5)
        XCTAssertEqual(grown.pinnedBundleIDs, [
            "com.microsoft.VSCode",
            "com.apple.Notes",
            "com.apple.Mail",
            "com.apple.Terminal",
            "com.figma.Desktop",
        ])
        XCTAssertTrue(grown.overflowPinnedBundleIDs.isEmpty)

        // Same size: collapses case variants across visible and overflow without pulling overflow into slots.
        let sameSource = BindingProfile(
            name: "Same",
            pinnedBundleIDs: ["com.apple.Safari", "COM.APPLE.SAFARI", "com.apple.Notes", nil],
            overflowPinnedBundleIDs: ["com.apple.safari", "com.apple.Mail", "COM.APPLE.MAIL"],
            slotCount: 4
        )
        let same = sameSource.resizing(slotCount: 4)
        XCTAssertEqual(same.pinnedBundleIDs, ["com.apple.Safari", nil, "com.apple.Notes", nil])
        XCTAssertEqual(same.overflowPinnedBundleIDs, ["com.apple.Mail"])
    }

    func test_bindingProfile_normalizingPinnedLength_deduplicatesCaseVariantsAcrossVisibleSpillAndOverflow() {
        let profile = BindingProfile(
            name: "Normalize",
            pinnedBundleIDs: [
                "  com.apple.Safari ",
                "COM.APPLE.SAFARI",
                "com.apple.Notes",
                nil,
                "com.apple.notes",   // spilled duplicate of visible
                "com.apple.Mail",    // spilled unique
                "COM.APPLE.MAIL",    // spilled duplicate
            ],
            overflowPinnedBundleIDs: ["com.apple.safari", "com.apple.Terminal", "COM.APPLE.TERMINAL"],
            slotCount: 4
        )
        let normalized = profile.normalizingPinnedLength(to: 4)
        XCTAssertEqual(normalized.pinnedBundleIDs, ["com.apple.Safari", nil, "com.apple.Notes", nil])
        XCTAssertEqual(normalized.overflowPinnedBundleIDs, ["com.apple.Terminal", "com.apple.Mail"])
    }

    // MARK: - AppPreferences+Profiles

    @MainActor
    func test_appPreferences_triggerAppAPIs_matchStealRemoveAndSetCaseInsensitively() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let defaultID = prefs.activeProfileID
        let coding = prefs.addProfile(name: "Coding", cloning: nil)
        let design = prefs.addProfile(name: "Design", cloning: nil)

        prefs.addTriggerApp("com.apple.dt.Xcode", to: defaultID)
        XCTAssertEqual(
            prefs.otherProfileNamesOwningTriggerApp("  COM.APPLE.DT.XCODE ", excluding: coding.id),
            ["Default"]
        )
        XCTAssertEqual(
            prefs.otherProfileNamesOwningTriggerApp("com.apple.dt.xcode", excluding: defaultID),
            []
        )

        // Adding case-variant trigger to same owner is a strict no-op.
        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        prefs.addTriggerApp("COM.APPLE.DT.XCODE", to: defaultID)
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.triggerBundleIDs(for: defaultID), ["com.apple.dt.Xcode"])

        // Adding case-variant trigger to Coding steals/migrates it cleanly from Default.
        prefs.addTriggerApp("com.apple.dt.xcode", to: coding.id)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(prefs.triggerBundleIDs(for: defaultID), [])
        XCTAssertEqual(prefs.triggerBundleIDs(for: coding.id), ["com.apple.dt.xcode"])

        // removeTriggerApp matches case-insensitively.
        prefs.removeTriggerApp("COM.APPLE.DT.XCODE", from: coding.id)
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(prefs.triggerBundleIDs(for: coding.id), [])

        // setTriggerApps deduplicates case variants preserving first-seen casing and steals from other profiles.
        prefs.addTriggerApp("com.figma.Desktop", to: design.id)
        prefs.setTriggerApps(
            ["  com.figma.desktop ", "COM.FIGMA.DESKTOP", "com.apple.Safari", "com.apple.safari"],
            for: coding.id
        )
        XCTAssertEqual(prefs.triggerBundleIDs(for: design.id), [])
        XCTAssertEqual(prefs.triggerBundleIDs(for: coding.id), ["com.figma.desktop", "com.apple.Safari"])
    }

    @MainActor
    func test_appPreferences_pinAndOverflowAPIs_matchAndDeduplicateCaseInsensitively() {
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.slotSource = .usageAndPins
        prefs.slotCount = 4

        prefs.setPinnedBundleID("com.microsoft.vscode", at: 0)
        prefs.setPinnedBundleID("com.apple.Notes", at: 1)
        prefs.setPinnedBundleID("com.apple.Mail", at: 2)
        prefs.setPinnedBundleID("com.apple.Terminal", at: 3)

        // isPinnedInActiveProfile matches case-insensitively.
        XCTAssertTrue(prefs.isPinnedInActiveProfile("com.microsoft.VSCode"))
        XCTAssertTrue(prefs.isPinnedInActiveProfile("  COM.MICROSOFT.VSCODE "))

        // togglePinInActiveProfile unpins case-variant instead of pinning a duplicate to overflow.
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.microsoft.VSCode"), .unpinned)
        XCTAssertEqual(prefs.pinnedBundleIDs, [nil, "com.apple.Notes", "com.apple.Mail", "com.apple.Terminal"])
        XCTAssertTrue(prefs.overflowPinnedBundleIDs.isEmpty)
        XCTAssertFalse(prefs.isPinnedInActiveProfile("com.microsoft.vscode"))

        // Re-fill slot 0 and overflow a 5th app; verify overflow toggle and removeOverflowPinnedBundleID.
        prefs.setPinnedBundleID("com.microsoft.vscode", at: 0)
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.figma.Desktop"), .pinnedToOverflow)
        XCTAssertTrue(prefs.isPinnedInActiveProfile("COM.FIGMA.DESKTOP"))

        // setPinnedBundleID moving case-variant visible pin + removing case-variant overflow ghost.
        prefs.setPinnedBundleID("com.microsoft.VSCode", at: 2)
        XCTAssertEqual(
            prefs.pinnedBundleIDs,
            [nil, "com.apple.Notes", "com.microsoft.VSCode", "com.apple.Terminal"]
        )
        prefs.setPinnedBundleID("com.figma.desktop", at: 0)
        XCTAssertEqual(prefs.pinnedBundleIDs[0], "com.figma.desktop")
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, [])

        // Add overflow pin again and remove via case-variant removeOverflowPinnedBundleID.
        XCTAssertEqual(prefs.togglePinInActiveProfile(bundleID: "com.apple.Safari"), .pinnedToOverflow)
        XCTAssertTrue(prefs.removeOverflowPinnedBundleID("COM.APPLE.SAFARI"))
        XCTAssertEqual(prefs.overflowPinnedBundleIDs, [])

        // Repeating removal is a strict no-op with zero objectWillChange.
        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }
        XCTAssertFalse(prefs.removeOverflowPinnedBundleID("com.apple.safari"))
        XCTAssertEqual(changes, 0)
    }

    @MainActor
    func test_appPreferences_identityOverride_caseInsensitiveLookupUpdateClearAndStrictNoOp() {
        let prefs = AppPreferences(defaults: freshDefaults())
        let profileID = prefs.activeProfileID
        let blue = IdentityColor(lightness: 0.62, chroma: 0.18, hue: 220)
        let green = IdentityColor(lightness: 0.64, chroma: 0.16, hue: 140)
        let red = IdentityColor(lightness: 0.60, chroma: 0.18, hue: 20)

        prefs.setIdentityOverride(blue, for: "com.microsoft.VSCode", in: profileID)
        XCTAssertEqual(prefs.identityOverride(for: "com.microsoft.VSCode", in: profileID), blue)
        XCTAssertEqual(prefs.identityOverride(for: "com.microsoft.vscode", in: profileID), blue)
        XCTAssertEqual(prefs.identityOverride(for: "  COM.MICROSOFT.VSCODE ", in: profileID), blue)

        var changes = 0
        let token = prefs.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }

        // Setting the exact same color via a case-variant key MUST be a strict no-op (0 notifications).
        prefs.setIdentityOverride(blue, for: "com.microsoft.vscode", in: profileID)
        prefs.setIdentityOverride(blue, for: "COM.MICROSOFT.VSCODE", in: profileID)
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(prefs.activeProfile.identityOverrides, ["com.microsoft.VSCode": blue])

        // Updating to a new color via a case-variant key replaces the old key without creating duplicates.
        prefs.setIdentityOverride(green, for: "com.microsoft.vscode", in: profileID)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(prefs.activeProfile.identityOverrides.count, 1)
        XCTAssertEqual(prefs.identityOverride(for: "com.microsoft.VSCode", in: profileID), green)
        XCTAssertEqual(prefs.identityOverride(for: "com.microsoft.vscode", in: profileID), green)

        // Exact match wins if dirty case-variant keys exist in memory; clearing removes ALL case-matching keys.
        prefs.mutateProfiles { profiles in
            profiles[0].identityOverrides = [
                "com.apple.Safari": blue,
                "COM.APPLE.SAFARI": red,
            ]
            return true
        }
        XCTAssertEqual(prefs.identityOverride(for: "com.apple.Safari", in: profileID), blue)
        XCTAssertEqual(prefs.identityOverride(for: "COM.APPLE.SAFARI", in: profileID), red)
        // Deterministic fallback for third casing ("com.apple.safari"): canonicalFirstKeys sorts lexicographically ("COM..." < "com...").
        XCTAssertEqual(prefs.identityOverride(for: "com.apple.safari", in: profileID), red)

        changes = 0
        prefs.setIdentityOverride(nil, for: "com.apple.safari", in: profileID)
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(prefs.activeProfile.identityOverrides.isEmpty)

        // Clearing again is a strict no-op.
        prefs.setIdentityOverride(nil, for: "com.apple.Safari", in: profileID)
        XCTAssertEqual(changes, 1)
    }

    // MARK: - ProfileTransfer

    func test_exportedProfile_exportIncludesCaseVariantActionsAndDeduplicatesCaseVariants() {
        let profile = BindingProfile(
            name: "Dev",
            pinnedBundleIDs: ["com.microsoft.vscode", "COM.MICROSOFT.VSCODE", nil, nil],
            overflowPinnedBundleIDs: ["com.microsoft.VSCode", "com.apple.Safari", "COM.APPLE.SAFARI"],
            identityOverrides: [
                "com.microsoft.VSCode": IdentityColor(lightness: 0.6, chroma: 0.18, hue: 220),
                "com.microsoft.vscode": IdentityColor(lightness: 0.7, chroma: 0.12, hue: 100),
            ],
            slotCount: 4,
            triggerBundleIDs: ["com.apple.dt.Xcode", "COM.APPLE.DT.XCODE"]
        )
        let vscodeAction = HaloAction(label: "Command Palette", kind: .keyboardShortcut, payload: "cmd+shift+p")
        let safariAction = HaloAction(label: "New Tab", kind: .keyboardShortcut, payload: "cmd+t")
        let unrelatedAction = HaloAction(label: "Other", kind: .keyboardShortcut, payload: "cmd+k")

        let exported = ExportedProfile(
            from: profile,
            actions: [
                "com.microsoft.VSCode": [vscodeAction], // case-variant of pinned "com.microsoft.vscode"
                "com.apple.safari": [safariAction],     // case-variant of overflow "com.apple.Safari"
                "com.unrelated.App": [unrelatedAction],
            ]
        )

        XCTAssertEqual(exported.pinnedBundleIDs, ["com.microsoft.vscode", nil, nil, nil])
        XCTAssertEqual(exported.overflowPins, ["com.apple.Safari"])
        XCTAssertEqual(exported.identityOverrides.count, 1)
        XCTAssertEqual(exported.triggerBundleIDs, ["com.apple.dt.Xcode"])
        XCTAssertEqual(exported.customActions?.keys.sorted(), ["com.apple.safari", "com.microsoft.VSCode"])
        XCTAssertEqual(exported.customActions?["com.microsoft.VSCode"], [vscodeAction])
        XCTAssertEqual(exported.customActions?["com.apple.safari"], [safariAction])
    }

    @MainActor
    func test_profileImportPreview_restorableActions_andImportProfiles_handleCaseVariantConflictsAndActions() {
        let localVSCodeAction = HaloAction(label: "Local Action", kind: .keyboardShortcut, payload: "cmd+1")
        let incomingVSCodeAction = HaloAction(label: "Incoming VSCode", kind: .keyboardShortcut, payload: "cmd+2")
        let incomingSafariAction1 = HaloAction(label: "First Safari", kind: .keyboardShortcut, payload: "cmd+t")
        let incomingSafariAction2 = HaloAction(label: "Second Safari", kind: .keyboardShortcut, payload: "cmd+w")

        let doc = ProfileTransferDocument(profiles: [
            ExportedProfile(
                name: "Work",
                slotCount: 4,
                pinnedBundleIDs: ["com.microsoft.vscode", "com.missing.AppA", nil, nil],
                triggerBundleIDs: ["COM.APPLE.DT.XCODE", "com.figma.Desktop"],
                customActions: [
                    "com.microsoft.vscode": [incomingVSCodeAction],
                    "com.apple.Safari": [incomingSafariAction1],
                ]
            ),
            ExportedProfile(
                name: "Review",
                slotCount: 4,
                pinnedBundleIDs: ["COM.MISSING.APPA", "com.missing.AppB", nil, nil],
                triggerBundleIDs: ["COM.FIGMA.DESKTOP", "com.apple.Notes"],
                customActions: [
                    "com.apple.safari": [incomingSafariAction2],
                ]
            ),
        ])

        let installedLowercased: Set<String> = [
            "com.microsoft.vscode",
            "com.apple.dt.xcode",
            "com.figma.desktop",
            "com.apple.safari",
            "com.apple.notes",
        ]
        let isInstalled: (String) -> Bool = { installedLowercased.contains($0.lowercased()) }

        // referencedBundleIDs & allMissingBundleIDs deduplicate case variants preserving first-seen casing.
        let referenced = ProfileTransfer.referencedBundleIDs(in: doc)
        XCTAssertEqual(referenced, [
            "com.microsoft.vscode",
            "com.missing.AppA",
            "COM.APPLE.DT.XCODE",
            "com.figma.Desktop",
            "com.apple.Safari",
            "com.missing.AppB",
            "com.apple.Notes",
        ])

        let preview = ProfileTransfer.preview(
            doc,
            existingProfileNames: ["Default"],
            existingActionBundleIDs: ["com.microsoft.VSCode"],
            existingTriggerBundleIDs: ["com.apple.dt.Xcode"],
            isAppInstalled: isInstalled
        )

        XCTAssertEqual(preview.allMissingBundleIDs, ["com.missing.AppA", "com.missing.AppB"])

        // Profile 0: COM.APPLE.DT.XCODE conflicts with existing local com.apple.dt.Xcode; com.figma.Desktop will add.
        XCTAssertEqual(preview.profiles[0].triggerBreakdown.willAddBundleIDs, ["com.figma.Desktop"])
        XCTAssertEqual(preview.profiles[0].triggerBreakdown.skippedConflictingBundleIDs, ["COM.APPLE.DT.XCODE"])
        // Profile 1: COM.FIGMA.DESKTOP conflicts with profile 0's com.figma.Desktop; com.apple.Notes will add.
        XCTAssertEqual(preview.profiles[1].triggerBreakdown.willAddBundleIDs, ["com.apple.Notes"])
        XCTAssertEqual(preview.profiles[1].triggerBreakdown.skippedConflictingBundleIDs, ["COM.FIGMA.DESKTOP"])

        // Action breakdown: VSCode skipped (matches existing local com.microsoft.VSCode), Safari added once (first profile wins).
        XCTAssertEqual(preview.profiles[0].actionBreakdown, ActionImportBreakdown(willAddCount: 1, skippedExistingCount: 1))
        XCTAssertEqual(preview.actionBreakdown, ActionImportBreakdown(willAddCount: 1, skippedExistingCount: 1))

        // restorableActions skips existing local case-variant VSCode and takes first-profile Safari only.
        let restorable = ProfileTransfer.restorableActions(
            in: doc,
            existing: ["com.microsoft.VSCode": [localVSCodeAction]]
        )
        XCTAssertEqual(restorable, ["com.apple.Safari": [incomingSafariAction1]])

        // End-to-end importProfiles on AppPreferences matches preview exactly.
        let prefs = AppPreferences(defaults: freshDefaults())
        prefs.addTriggerApp("com.apple.dt.Xcode", to: prefs.activeProfileID)
        prefs.setActions([localVSCodeAction], forBundleID: "com.microsoft.VSCode")

        let imported = prefs.importProfiles(from: doc)
        XCTAssertEqual(imported.count, 2)
        XCTAssertEqual(imported[0].triggerBundleIDs, ["com.figma.Desktop"])
        XCTAssertEqual(imported[1].triggerBundleIDs, ["com.apple.Notes"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.microsoft.VSCode"), [localVSCodeAction])
        XCTAssertNil(prefs.allActionBindings["com.microsoft.vscode"])
        XCTAssertEqual(prefs.actions(forBundleID: "com.microsoft.vscode"), [localVSCodeAction])
        XCTAssertEqual(prefs.actions(forBundleID: "com.apple.Safari"), [incomingSafariAction1])
    }
}
