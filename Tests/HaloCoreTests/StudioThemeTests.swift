import XCTest
import HaloCore

final class StudioThemeTests: XCTestCase {
    private let app = AppRef(bundleID: "org.example.browser", name: "Browser")

    func testAgentPatchIsScopedToTheOriginalAppAndSkipsLockedBackground() throws {
        var theme = StudioTheme()
        theme.picture = UUID()
        theme.backdrop = .image
        theme.petals["org.example.hidden"] = .init()
        let request = try StudioRequest(text: "Make Browser gold", theme: theme, locked: [.background], apps: [nil, app])
        XCTAssertTrue(request.prompt.contains("Make slot-1 gold"))
        XCTAssertFalse(request.prompt.contains("org.example"))
        XCTAssertFalse(request.prompt.contains(try XCTUnwrap(theme.picture).uuidString))
        let patch = Data(##"{"version":1,"changes":[{"layer":"slot","target":"slot-1","color":"#EFC154","mount":"drop"},{"layer":"background","style":"pond"},{"layer":"agents","visible":true,"filter":"needsInput"}]}"##.utf8)
        let result = try request.applying(patch)
        XCTAssertEqual(result.changed, [.wheel, .widgets])
        XCTAssertEqual(result.skipped, [.background])
        XCTAssertEqual(result.theme.petals[app.bundleID]?.color, "#EFC154")
        XCTAssertTrue(result.theme.agents.visible && result.theme.waitingOnly)
        XCTAssertEqual(result.theme.backdrop, .image)
        XCTAssertEqual(result.theme.picture, theme.picture)
        var draft = StudioDraft(theme: theme)
        draft.edit(result.theme)
        draft.undo()
        XCTAssertEqual(draft.theme, theme)
        XCTAssertFalse(draft.canUndo)
    }

    func testRejectsWholePatchOnUnknownKeysTargetsTypesOrUnsafeValues() throws {
        let request = try StudioRequest(text: "test", theme: .init(), locked: [], apps: [app, nil])
        for change in [
            ##"{"layer":"slot","target":"slot-1","length":1}"##,
            ##"{"layer":"slot","target":"org.example.browser"}"##,
            ##"{"layer":"clock","x":1.1}"##,
            ##"{"layer":"clock","visible":1}"##,
            ##"{"layer":"clock","path":"file"}"##,
            ##"{"layer":"wheel","command":"example"}"##,
            ##"{"layer":"wheel","shape":"unsupported"}"##,
            ##"{"layer":"wheel","color":"#ABCD"}"##,
            ##"{"layer":"background","style":"image"}"##,
            ##"{"layer":"background","dim":null}"##,
            ##"{"layer":"agents","filter":"history"}"##,
            ##"{"layer":"other"}"##
        ] {
            let data = Data("{\"version\":1,\"changes\":[{\"layer\":\"wheel\",\"shape\":\"leaf\"},\(change)]}".utf8)
            XCTAssertThrowsError(try request.applying(data), change)
        }
        XCTAssertThrowsError(try request.applying(Data(##"{"version":true,"changes":[]}"##.utf8)))
    }

    func testDragIsOneUndoStepAndApplyingIsIndependentOfHistory() {
        var draft = StudioDraft(theme: .init())
        var theme = draft.theme
        theme.shape = .leaf
        draft.edit(theme)
        draft.markApplied()
        let applied = draft.theme
        for value in [0.1, 0.4, 0.8] {
            theme.curve = value
            draft.edit(theme, coalescing: "curve")
        }
        draft.endGesture()
        draft.undo()
        XCTAssertEqual(draft.theme, applied)
        XCTAssertFalse(draft.modified)
        draft.redo()
        XCTAssertEqual(draft.theme.curve, 0.8)
        draft.undo()
        draft.edit(StudioTheme())
        XCTAssertFalse(draft.canRedo)
        XCTAssertEqual(draft.applied, applied)
    }

    func testBackgroundAndPetalEditsAreScopedAndUndoRestoresAssetsAndLocks() throws {
        let other = AppRef(bundleID: "org.example.notes", name: "Notes")
        let picID = UUID()
        var initial = StudioTheme()
        initial.shape = .leaf
        initial.backdrop = .image
        initial.picture = picID
        var notesPetal = StudioTheme.Petal()
        notesPetal.color = "#4A90E2"
        notesPetal.mount = .tile
        initial.petals[other.bundleID] = notesPetal

        // Background-only patch leaves petals & wheel shape untouched.
        let bgReq = try StudioRequest(text: "Switch background to pond", theme: initial, locked: [], apps: [app, other])
        let bgRes = try bgReq.applying(Data(#"{"version":1,"changes":[{"layer":"background","style":"pond","dim":0.2}]}"#.utf8))
        XCTAssertEqual(bgRes.changed, [.background])
        XCTAssertEqual(bgRes.theme.shape, .leaf)
        XCTAssertEqual(bgRes.theme.petals, initial.petals)
        XCTAssertEqual(bgRes.theme.picture, picID)

        // Petal-only patch leaves background & sibling petals untouched.
        let petalReq = try StudioRequest(text: "Style Browser", theme: bgRes.theme, locked: [], apps: [app, other])
        let petalRes = try petalReq.applying(Data(##"{"version":1,"changes":[{"layer":"slot","target":"slot-0","color":"#EDBB4E","mount":"drop"}]}"##.utf8))
        XCTAssertEqual(petalRes.changed, [.wheel])
        XCTAssertEqual(petalRes.theme.backdrop, .pond)
        XCTAssertEqual(petalRes.theme.petals[other.bundleID], notesPetal)
        XCTAssertEqual(petalRes.theme.petals[app.bundleID]?.color, "#EDBB4E")

        // Undo preserves locks and restores previous asset reference cleanly.
        var draft = StudioDraft(theme: initial)
        draft.locks.insert(.background)
        draft.edit(bgRes.theme)
        draft.edit(petalRes.theme)
        draft.undo()
        XCTAssertEqual(draft.theme, bgRes.theme)
        XCTAssertEqual(draft.locks, [.background])
        draft.undo()
        XCTAssertEqual(draft.theme, initial)
        XCTAssertEqual(draft.theme.picture, picID)
        XCTAssertFalse(draft.modified)
    }

    func testDraftHistorySharesBoundedStudioHistorySemantics() {
        var draft = StudioDraft(theme: .init())
        for step in 1...65 {
            var next = StudioTheme()
            next.color = String(format: "#%02X%02X%02X", step, step, step)
            draft.edit(next)
        }
        XCTAssertTrue(draft.canUndo)
        XCTAssertFalse(draft.canRedo)

        // StudioHistory keeps at most 60 entries: the oldest edits are evicted.
        for _ in 0..<60 { draft.undo() }
        XCTAssertFalse(draft.canUndo)
        XCTAssertTrue(draft.canRedo)
        XCTAssertEqual(draft.theme.color, "#050505")

        draft.redo()
        XCTAssertEqual(draft.theme.color, "#060606")
        draft.edit(StudioTheme())
        XCTAssertFalse(draft.canRedo)
    }

    func testReferencedAssetIDsCoversAllCombinations() {
        var theme = StudioTheme()
        XCTAssertTrue(theme.referencedAssetIDs.isEmpty)
        XCTAssertEqual(theme.assets, theme.referencedAssetIDs)

        let picID = UUID()
        let texID = UUID()

        theme.picture = picID
        XCTAssertEqual(theme.referencedAssetIDs, [picID])

        theme.picture = nil
        theme.texture = texID
        XCTAssertEqual(theme.referencedAssetIDs, [texID])

        theme.picture = picID
        XCTAssertEqual(theme.referencedAssetIDs, [picID, texID])

        theme.texture = picID
        XCTAssertEqual(theme.referencedAssetIDs, [picID])
        XCTAssertEqual(theme.referencedAssetIDs.count, 1)
    }

    func testOrphanAssetIDsPlanning() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()

        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [], referenced: []), [])
        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [], referenced: [a]), [])
        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [a, b], referenced: [a, b]), [])
        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [a, b, c], referenced: [b]), [a, c])
        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [a, b], referenced: [b, c, d]), [a])
        XCTAssertEqual(StudioTheme.orphanAssetIDs(onDisk: [a, b], referenced: []), [a, b])
    }

    func testStudioHistoryAllSnapshotsAcrossPushUndoRedoClear() {
        var history = StudioHistory<StudioTheme>()
        XCTAssertTrue(history.allSnapshots.isEmpty)

        let pic0 = UUID()
        let pic1 = UUID()
        let pic2 = UUID()

        var s0 = StudioTheme()
        s0.picture = pic0
        var s1 = StudioTheme()
        s1.picture = pic1
        var s2 = StudioTheme()
        s2.picture = pic2

        history.record(s0)
        history.record(s1)
        XCTAssertEqual(history.allSnapshots, [s0, s1])

        // Undo s2 -> s1 moves s2 onto redo stack; both undo and redo snapshots stay reachable.
        XCTAssertEqual(history.undo(current: s2), s1)
        XCTAssertEqual(history.allSnapshots, [s0, s2])
        let reachableAfterOneUndo = Set(history.allSnapshots.flatMap(\.referencedAssetIDs))
        XCTAssertEqual(reachableAfterOneUndo, [pic0, pic2])

        // Undo s1 -> s0 moves s1 onto redo stack; chronological order is preserved.
        XCTAssertEqual(history.undo(current: s1), s0)
        XCTAssertEqual(history.allSnapshots, [s1, s2])

        // Redo s0 -> s1 restores s0 to undo stack while keeping s2 on redo stack.
        XCTAssertEqual(history.redo(current: s0), s1)
        XCTAssertEqual(history.allSnapshots, [s0, s2])

        // Recording a new edit drops the redo stack (s2).
        history.record(s1)
        XCTAssertEqual(history.allSnapshots, [s0, s1])

        // Clearing empties all retained snapshots.
        history.clear()
        XCTAssertTrue(history.allSnapshots.isEmpty)
    }

    func testAppAliasingRespectsWordBoundariesAndDoesNotCorruptSubstrings() throws {
        let mail = AppRef(bundleID: "com.apple.mail", name: "Mail")
        let tea = AppRef(bundleID: "org.example.tea", name: "Tea")

        let request = try StudioRequest(
            text: "Make the email background teal and Mail blue",
            theme: .init(),
            locked: [],
            apps: [mail, tea]
        )
        XCTAssertTrue(request.prompt.contains("User request: Make the email background teal and slot-0 blue"))
        XCTAssertFalse(request.prompt.contains("eslot-0"))
        XCTAssertFalse(request.prompt.contains("slot-1l"))

        let boundaries = try StudioRequest(
            text: "Keep mailbox and steam intact, tint mail's petal, Mail., 把Mail改蓝, and Tea",
            theme: .init(),
            locked: [],
            apps: [mail, tea]
        )
        XCTAssertTrue(boundaries.prompt.contains(
            "User request: Keep mailbox and steam intact, tint slot-0's petal, slot-0., 把slot-0改蓝, and slot-1"
        ))
    }

    func testAppAliasingReplacesLongerPrefixBeforeShorterName() throws {
        let safari = AppRef(bundleID: "com.apple.Safari", name: "Safari")
        let safariTP = AppRef(bundleID: "com.apple.SafariTechnologyPreview", name: "Safari Technology Preview")

        let request = try StudioRequest(
            text: "Make Safari Technology Preview purple and Safari blue",
            theme: .init(),
            locked: [],
            apps: [safari, safariTP]
        )
        XCTAssertTrue(request.prompt.contains("User request: Make slot-1 purple and slot-0 blue"))
        XCTAssertFalse(request.prompt.contains("Safari"))

        // Single-pass aliasing: an app literally named "Slot" must never rewrite
        // already-emitted "slot-0" tokens into "slot-1-0".
        let slotApp = AppRef(bundleID: "org.example.slot", name: "Slot")
        let chained = try StudioRequest(
            text: "Make Safari blue and Slot green",
            theme: .init(),
            locked: [],
            apps: [safari, slotApp]
        )
        XCTAssertTrue(chained.prompt.contains("User request: Make slot-0 blue and slot-1 green"))
    }

    func testAppAliasingHandlesCJKNamesInChinesePrompts() throws {
        let wechat = AppRef(bundleID: "com.tencent.xinWeChat", name: "微信")
        let calendar = AppRef(bundleID: "com.apple.iCal", name: "日历")

        let request = try StudioRequest(
            text: "把微信花瓣改成绿色，日历改成蓝色",
            theme: .init(),
            locked: [],
            apps: [wechat, calendar]
        )
        XCTAssertTrue(request.prompt.contains("User request: 把slot-0花瓣改成绿色，slot-1改成蓝色"))
        XCTAssertFalse(request.prompt.contains("微信"))
        XCTAssertFalse(request.prompt.contains("日历"))
    }

    func testAppAliasingEscapesRegexMetacharacters() throws {
        let cpp = AppRef(bundleID: "org.example.cpp", name: "C++ Builder")
        let notes = AppRef(bundleID: "org.example.notes2", name: "Notes (2)")
        let dns = AppRef(bundleID: "org.example.dns", name: "1.1.1.1")

        let request = try StudioRequest(
            text: "Tint C++ Builder green, Notes (2) blue, and 1.1.1.1 gold without touching 1a1b1c1",
            theme: .init(),
            locked: [],
            apps: [cpp, notes, dns]
        )
        XCTAssertTrue(request.prompt.contains(
            "User request: Tint slot-0 green, slot-1 blue, and slot-2 gold without touching 1a1b1c1"
        ))
    }

    func testStudioRequestIgnoresWhitespaceOnlyAppNamesAndTrimsPaddedNames() throws {
        let singleSpace = AppRef(bundleID: "org.example.space", name: " ")
        let multiSpace = AppRef(bundleID: "org.example.spaces", name: "   ")
        let paddedSafari = AppRef(bundleID: "com.apple.Safari", name: " Safari ")

        let untouched = try StudioRequest(
            text: "Make the wheel green",
            theme: .init(),
            locked: [],
            apps: [singleSpace, multiSpace]
        )
        XCTAssertTrue(untouched.prompt.contains("User request: Make the wheel green"))
        XCTAssertFalse(untouched.prompt.contains("Makeslot-"))

        let padded = try StudioRequest(
            text: "Make Safari blue and keep the wheel green",
            theme: .init(),
            locked: [],
            apps: [singleSpace, multiSpace, paddedSafari]
        )
        XCTAssertTrue(padded.prompt.contains("User request: Make slot-2 blue and keep the wheel green"))
        XCTAssertFalse(padded.prompt.contains("Safari"))

        let result = try padded.applying(Data(
            ##"{"version":1,"changes":[{"layer":"slot","target":"slot-2","color":"#3366FF"}]}"##.utf8
        ))
        XCTAssertEqual(result.changed, [.wheel])
        XCTAssertEqual(result.theme.petals["com.apple.Safari"]?.color, "#3366FF")
    }

    func testStudioRequestNormalizesBundleIDsAndSkipsInvalidPetalKeys() throws {
        var initial = StudioTheme()
        var safariPetal = StudioTheme.Petal()
        safariPetal.color = "#123456"
        safariPetal.mount = .tile
        initial.setPetal(safariPetal, for: "com.apple.Safari")

        let paddedSafari = AppRef(bundleID: " com.apple.Safari ", name: "Safari")
        let blankID = AppRef(bundleID: "   ", name: "BlankApp")
        let emptyID = AppRef(bundleID: "", name: "EmptyApp")
        let tooLongID = AppRef(bundleID: String(repeating: "a", count: 256), name: "TooLongApp")

        let request = try StudioRequest(
            text: "Style Safari, BlankApp, EmptyApp, and TooLongApp",
            theme: initial,
            locked: [],
            apps: [paddedSafari, blankID, emptyID, tooLongID]
        )

        XCTAssertTrue(request.prompt.contains("slot: target (one of slot-0),"))
        XCTAssertTrue(request.prompt.contains("User request: Style slot-0, BlankApp, EmptyApp, and TooLongApp"))
        XCTAssertFalse(request.prompt.contains("slot-1"))
        XCTAssertFalse(request.prompt.contains("slot-2"))
        XCTAssertFalse(request.prompt.contains("slot-3"))

        // Decode the anonymized layout embedded in the prompt to verify normalized petal carryover.
        let layoutLine = try XCTUnwrap(
            request.prompt.split(separator: "\n").first { $0.hasPrefix("Current layout: ") }
        )
        let layoutJSON = String(layoutLine.dropFirst("Current layout: ".count))
        let anonymous = try JSONDecoder().decode(StudioTheme.self, from: Data(layoutJSON.utf8))
        XCTAssertEqual(anonymous.petals, ["slot-0": safariPetal])

        // Applying a patch to slot-0 writes under the normalized key and passes validated().
        let result = try request.applying(Data(
            ##"{"version":1,"changes":[{"layer":"slot","target":"slot-0","color":"#ABCDEF"}]}"##.utf8
        ))
        XCTAssertEqual(result.changed, [.wheel])
        XCTAssertEqual(result.theme.petals["com.apple.Safari"]?.color, "#ABCDEF")
        XCTAssertNil(result.theme.petals[" com.apple.Safari "])
        XCTAssertNoThrow(try result.theme.validated())

        // Excluded invalid-bundleID slots are rejected as unknownSlot.
        for skippedTarget in ["slot-1", "slot-2", "slot-3"] {
            let patch = Data(
                "{\"version\":1,\"changes\":[{\"layer\":\"slot\",\"target\":\"\(skippedTarget)\",\"color\":\"#ABCDEF\"}]}".utf8
            )
            XCTAssertThrowsError(try request.applying(patch), skippedTarget) { error in
                XCTAssertEqual(error as? StudioError, .unknownSlot)
            }
        }
    }

    func testClassicWheelShapeIsAdvertisedInPromptSchemaAndAcceptedWhenApplied() throws {
        var theme = StudioTheme()
        theme.shape = .leaf
        let request = try StudioRequest(text: "Switch wheel to classic", theme: theme, locked: [], apps: [app])

        XCTAssertTrue(request.prompt.contains("wheel: shape (classic, leaf, petal, glass, bubble)"))

        let schemaObject = try XCTUnwrap(try JSONSerialization.jsonObject(with: StudioRequest.schema()) as? [String: Any])
        let properties = try XCTUnwrap(schemaObject["properties"] as? [String: Any])
        let changes = try XCTUnwrap(properties["changes"] as? [String: Any])
        let items = try XCTUnwrap(changes["items"] as? [String: Any])
        let variants = try XCTUnwrap(items["anyOf"] as? [[String: Any]])
        let wheelVariant = try XCTUnwrap(variants.first { variant in
            let props = variant["properties"] as? [String: Any]
            let layer = props?["layer"] as? [String: Any]
            let enumValues = layer?["enum"] as? [String]
            return enumValues == ["wheel"]
        })
        let wheelProps = try XCTUnwrap(wheelVariant["properties"] as? [String: Any])
        let shapeSpec = try XCTUnwrap(wheelProps["shape"] as? [String: Any])
        let shapeEnum = try XCTUnwrap(shapeSpec["enum"] as? [String])
        XCTAssertEqual(shapeEnum, StudioTheme.Shape.allCases.map(\.rawValue))
        XCTAssertTrue(shapeEnum.contains("classic"))

        let patch = Data(#"{"version":1,"changes":[{"layer":"wheel","shape":"classic"}]}"#.utf8)
        let result = try request.applying(patch)
        XCTAssertEqual(result.changed, [.wheel])
        XCTAssertEqual(result.theme.shape, .classic)
    }

    func testValidatedRejectsBlankAndUntrimmedPetalKeys() {
        for badKey in ["", "   ", "\n\t", " com.apple.Safari", "com.apple.Safari ", "com.apple.Safari\n"] {
            var theme = StudioTheme()
            theme.petals[badKey] = .init()
            XCTAssertThrowsError(try theme.validated(), "key: \(badKey.debugDescription)") { error in
                XCTAssertEqual(error as? StudioError, .invalidTheme)
            }
        }
    }

    func testApplyingThrowsStudioErrorInvalidResponseOnMalformedJSONAndDecodeErrors() throws {
        let request = try StudioRequest(text: "test", theme: .init(), locked: [], apps: [app])

        let invalidPayloads = [
            "",
            "{not valid json",
            #"{"version":1,"changes":[{"layer":"clock","visible":1}]}"#,
            #"{"version":1,"changes":[{"layer":"wheel","shape":"unsupported"}]}"#,
            #"{"version":1,"changes":[{"layer":"wheel","opacity":"half"}]}"#,
            #"{"version":1,"changes":[{"layer":"agents","filter":"unknown"}]}"#,
        ]

        for payload in invalidPayloads {
            XCTAssertThrowsError(try request.applying(Data(payload.utf8)), payload) { error in
                XCTAssertEqual(error as? StudioError, .invalidResponse, "payload: \(payload)")
            }
        }
    }

    func testUsesGradientEndColorAcrossAllBackdropsIncludingClassicWithoutTexture() {
        for backdrop in StudioTheme.Backdrop.allCases {
            var classicTheme = StudioTheme()
            classicTheme.shape = .classic
            classicTheme.texture = nil
            classicTheme.backdrop = backdrop
            XCTAssertEqual(
                classicTheme.usesGradientEndColor,
                backdrop == .gradient,
                "classic wheel without texture should expose gradient end color iff backdrop == .gradient (got \(backdrop))"
            )

            var glassTheme = classicTheme
            glassTheme.shape = .glass
            XCTAssertEqual(
                glassTheme.usesGradientEndColor,
                backdrop == .gradient,
                "glass wheel should expose gradient end color iff backdrop == .gradient (got \(backdrop))"
            )
        }
    }

    func testPetalIsDefaultSetPetalAndHasCustomPetalPruneDefaultEntries() {
        var petal = StudioTheme.Petal()
        XCTAssertTrue(petal.isDefault)

        petal.color = "#4A90E2"
        XCTAssertFalse(petal.isDefault)
        petal.color = nil
        XCTAssertTrue(petal.isDefault)

        petal.length = 0.92
        XCTAssertFalse(petal.isDefault)
        petal.length = 1.0
        XCTAssertTrue(petal.isDefault)

        petal.iconScale = 0.85
        XCTAssertFalse(petal.isDefault)
        petal.iconScale = 1.0
        XCTAssertTrue(petal.isDefault)

        petal.mount = .tile
        XCTAssertFalse(petal.isDefault)
        petal.mount = .none
        XCTAssertTrue(petal.isDefault)

        var theme = StudioTheme()
        let id = app.bundleID
        XCTAssertFalse(theme.hasCustomPetal(for: id))

        // Writing a default petal into an empty map does not insert a key.
        theme.setPetal(.init(), for: id)
        XCTAssertNil(theme.petals[id])
        XCTAssertFalse(theme.hasCustomPetal(for: id))

        // Writing a custom petal inserts it and enables hasCustomPetal.
        var custom = StudioTheme.Petal()
        custom.iconScale = 0.90
        theme.setPetal(custom, for: id)
        XCTAssertEqual(theme.petals[id], custom)
        XCTAssertTrue(theme.hasCustomPetal(for: id))

        // Reverting the custom petal back to default removes the dictionary key completely.
        custom.iconScale = 1.0
        theme.setPetal(custom, for: id)
        XCTAssertNil(theme.petals[id])
        XCTAssertFalse(theme.hasCustomPetal(for: id))
        XCTAssertEqual(theme, StudioTheme())

        // Setting nil also removes a custom entry.
        var mounted = StudioTheme.Petal()
        mounted.mount = .drop
        theme.setPetal(mounted, for: id)
        XCTAssertTrue(theme.hasCustomPetal(for: id))
        theme.setPetal(nil, for: id)
        XCTAssertNil(theme.petals[id])
        XCTAssertFalse(theme.hasCustomPetal(for: id))

        // Legacy theme holding an all-default entry still reports hasCustomPetal == false.
        theme.petals[id] = .init()
        XCTAssertFalse(theme.hasCustomPetal(for: id))
    }

    func testAgentNoOpSlotPatchNeitherWritesDefaultPetalNorMarksWheelChanged() throws {
        let initial = StudioTheme()
        let request = try StudioRequest(text: "Keep Browser as-is", theme: initial, locked: [], apps: [app])

        let explicitDefaults = Data(
            #"{"version":1,"changes":[{"layer":"slot","target":"slot-0","length":1.0,"iconScale":1.0,"mount":"none"}]}"#.utf8
        )
        let res1 = try request.applying(explicitDefaults)
        XCTAssertTrue(res1.changed.isEmpty)
        XCTAssertNil(res1.theme.petals[app.bundleID])
        XCTAssertEqual(res1.theme, initial)

        let emptySlotPatch = Data(
            #"{"version":1,"changes":[{"layer":"slot","target":"slot-0"}]}"#.utf8
        )
        let res2 = try request.applying(emptySlotPatch)
        XCTAssertTrue(res2.changed.isEmpty)
        XCTAssertNil(res2.theme.petals[app.bundleID])
        XCTAssertEqual(res2.theme, initial)

        // Resetting a customized petal back to defaults prunes the key and records .wheel change.
        var customized = StudioTheme()
        var petal = StudioTheme.Petal()
        petal.mount = .drop
        customized.setPetal(petal, for: app.bundleID)
        let resetReq = try StudioRequest(text: "Reset Browser mount", theme: customized, locked: [], apps: [app])
        let resetRes = try resetReq.applying(Data(
            #"{"version":1,"changes":[{"layer":"slot","target":"slot-0","mount":"none"}]}"#.utf8
        ))
        XCTAssertEqual(resetRes.changed, [.wheel])
        XCTAssertNil(resetRes.theme.petals[app.bundleID])
        XCTAssertEqual(resetRes.theme, StudioTheme())
    }

    func testArtworkHydrationPolicySkipsPictureForNonImageBackdropsWhileLoadingTexture() {
        let picID = UUID()
        let texID = UUID()
        let nonImageBackdrops = StudioTheme.Backdrop.allCases.filter { $0 != .image }

        for backdrop in nonImageBackdrops {
            var theme = StudioTheme()
            theme.backdrop = backdrop
            theme.picture = picID
            theme.texture = texID

            XCTAssertFalse(
                StudioArtworkHydrationPolicy.shouldReuseCachedPicture(
                    for: theme,
                    cachedPictureID: picID,
                    hasCachedPicture: true
                ),
                "non-image backdrop \(backdrop) must not retain cached photo bitmap"
            )
            XCTAssertTrue(
                StudioArtworkHydrationPolicy.shouldReuseCachedTexture(
                    for: theme,
                    cachedTextureID: texID,
                    hasCachedTexture: true
                ),
                "matching cached texture should be reused on backdrop \(backdrop)"
            )
            XCTAssertFalse(
                StudioArtworkHydrationPolicy.shouldReuseCachedTexture(
                    for: theme,
                    cachedTextureID: texID,
                    hasCachedTexture: false
                )
            )

            let uncachedPlan = StudioArtworkHydrationPolicy.plan(
                for: theme,
                cachedPictureID: nil,
                hasCachedPicture: false,
                cachedTextureID: nil,
                hasCachedTexture: false,
                failedAssetIDs: []
            )
            XCTAssertNil(uncachedPlan.pictureToLoad, "backdrop \(backdrop) should not decode picture")
            XCTAssertEqual(uncachedPlan.textureToLoad, texID, "backdrop \(backdrop) should still decode uncached texture")
            XCTAssertTrue(uncachedPlan.needsLoad)

            let cachedTexturePlan = StudioArtworkHydrationPolicy.plan(
                for: theme,
                cachedPictureID: nil,
                hasCachedPicture: false,
                cachedTextureID: texID,
                hasCachedTexture: true,
                failedAssetIDs: []
            )
            XCTAssertEqual(cachedTexturePlan, StudioArtworkHydrationPlan(pictureToLoad: nil, textureToLoad: nil))
            XCTAssertFalse(cachedTexturePlan.needsLoad)
        }
    }

    func testArtworkHydrationPolicyLoadsAndReusesPictureForImageBackdrop() {
        let picID = UUID()
        let otherPicID = UUID()
        var theme = StudioTheme()
        theme.backdrop = .image
        theme.picture = picID

        // Uncached picture must be loaded.
        XCTAssertFalse(
            StudioArtworkHydrationPolicy.shouldReuseCachedPicture(
                for: theme,
                cachedPictureID: nil,
                hasCachedPicture: false
            )
        )
        let uncached = StudioArtworkHydrationPolicy.plan(
            for: theme,
            cachedPictureID: nil,
            hasCachedPicture: false,
            cachedTextureID: nil,
            hasCachedTexture: false,
            failedAssetIDs: []
        )
        XCTAssertEqual(uncached, StudioArtworkHydrationPlan(pictureToLoad: picID, textureToLoad: nil))
        XCTAssertTrue(uncached.needsLoad)

        // Matching cached picture is reused with zero disk load.
        XCTAssertTrue(
            StudioArtworkHydrationPolicy.shouldReuseCachedPicture(
                for: theme,
                cachedPictureID: picID,
                hasCachedPicture: true
            )
        )
        let cached = StudioArtworkHydrationPolicy.plan(
            for: theme,
            cachedPictureID: picID,
            hasCachedPicture: true,
            cachedTextureID: nil,
            hasCachedTexture: false,
            failedAssetIDs: []
        )
        XCTAssertEqual(cached, StudioArtworkHydrationPlan(pictureToLoad: nil, textureToLoad: nil))
        XCTAssertFalse(cached.needsLoad)

        // Matching ID without actual bitmap, or mismatched cached ID, still schedules load.
        XCTAssertFalse(
            StudioArtworkHydrationPolicy.shouldReuseCachedPicture(
                for: theme,
                cachedPictureID: picID,
                hasCachedPicture: false
            )
        )
        XCTAssertFalse(
            StudioArtworkHydrationPolicy.shouldReuseCachedPicture(
                for: theme,
                cachedPictureID: otherPicID,
                hasCachedPicture: true
            )
        )
        let staleCache = StudioArtworkHydrationPolicy.plan(
            for: theme,
            cachedPictureID: otherPicID,
            hasCachedPicture: true,
            cachedTextureID: nil,
            hasCachedTexture: false,
            failedAssetIDs: []
        )
        XCTAssertEqual(staleCache.pictureToLoad, picID)

        // `.image` backdrop with `picture == nil` neither reuses nor loads any picture.
        var nilPictureImageTheme = StudioTheme()
        nilPictureImageTheme.backdrop = .image
        nilPictureImageTheme.picture = nil
        XCTAssertFalse(
            StudioArtworkHydrationPolicy.shouldReuseCachedPicture(
                for: nilPictureImageTheme,
                cachedPictureID: picID,
                hasCachedPicture: true
            )
        )
        XCTAssertFalse(
            StudioArtworkHydrationPolicy.shouldReuseCachedPicture(
                for: nilPictureImageTheme,
                cachedPictureID: nil,
                hasCachedPicture: true
            )
        )
        let nilPicturePlan = StudioArtworkHydrationPolicy.plan(
            for: nilPictureImageTheme,
            cachedPictureID: picID,
            hasCachedPicture: true,
            cachedTextureID: nil,
            hasCachedTexture: false,
            failedAssetIDs: []
        )
        XCTAssertEqual(nilPicturePlan, StudioArtworkHydrationPlan(pictureToLoad: nil, textureToLoad: nil))
        XCTAssertFalse(nilPicturePlan.needsLoad)
    }

    func testArtworkHydrationPolicySuppressesFailedAssetsWhileLoadingUnfailedUUIDs() {
        let failedPic = UUID()
        let failedTex = UUID()
        let freshPic = UUID()
        let freshTex = UUID()

        var bothFailedTheme = StudioTheme()
        bothFailedTheme.backdrop = .image
        bothFailedTheme.picture = failedPic
        bothFailedTheme.texture = failedTex

        let suppressedBoth = StudioArtworkHydrationPolicy.plan(
            for: bothFailedTheme,
            cachedPictureID: nil,
            hasCachedPicture: false,
            cachedTextureID: nil,
            hasCachedTexture: false,
            failedAssetIDs: [failedPic, failedTex]
        )
        XCTAssertEqual(suppressedBoth, StudioArtworkHydrationPlan(pictureToLoad: nil, textureToLoad: nil))
        XCTAssertFalse(suppressedBoth.needsLoad)

        // Failed picture still allows loading an unfailed texture.
        var failedPicFreshTex = bothFailedTheme
        failedPicFreshTex.texture = freshTex
        let partialTex = StudioArtworkHydrationPolicy.plan(
            for: failedPicFreshTex,
            cachedPictureID: nil,
            hasCachedPicture: false,
            cachedTextureID: nil,
            hasCachedTexture: false,
            failedAssetIDs: [failedPic, failedTex]
        )
        XCTAssertEqual(partialTex, StudioArtworkHydrationPlan(pictureToLoad: nil, textureToLoad: freshTex))
        XCTAssertTrue(partialTex.needsLoad)

        // Failed texture still allows loading a different unfailed picture.
        var freshPicFailedTex = bothFailedTheme
        freshPicFailedTex.picture = freshPic
        let partialPic = StudioArtworkHydrationPolicy.plan(
            for: freshPicFailedTex,
            cachedPictureID: nil,
            hasCachedPicture: false,
            cachedTextureID: nil,
            hasCachedTexture: false,
            failedAssetIDs: [failedPic, failedTex]
        )
        XCTAssertEqual(partialPic, StudioArtworkHydrationPlan(pictureToLoad: freshPic, textureToLoad: nil))
        XCTAssertTrue(partialPic.needsLoad)
    }

    func testArtworkHydrationPolicySwitchingGradientBackToImageRespectsFailedAssetSet() {
        let picID = UUID()
        var gradientTheme = StudioTheme()
        gradientTheme.backdrop = .gradient
        gradientTheme.picture = picID

        // Switching to gradient drops cached picture and plans no load.
        XCTAssertFalse(
            StudioArtworkHydrationPolicy.shouldReuseCachedPicture(
                for: gradientTheme,
                cachedPictureID: picID,
                hasCachedPicture: true
            )
        )
        let onGradient = StudioArtworkHydrationPolicy.plan(
            for: gradientTheme,
            cachedPictureID: nil,
            hasCachedPicture: false,
            cachedTextureID: nil,
            hasCachedTexture: false,
            failedAssetIDs: []
        )
        XCTAssertFalse(onGradient.needsLoad)

        // Switching back to .image reloads a valid picture when not in failedAssetIDs.
        var imageTheme = gradientTheme
        imageTheme.backdrop = .image
        let backToValid = StudioArtworkHydrationPolicy.plan(
            for: imageTheme,
            cachedPictureID: nil,
            hasCachedPicture: false,
            cachedTextureID: nil,
            hasCachedTexture: false,
            failedAssetIDs: []
        )
        XCTAssertEqual(backToValid, StudioArtworkHydrationPlan(pictureToLoad: picID, textureToLoad: nil))
        XCTAssertTrue(backToValid.needsLoad)

        // Switching back to .image suppresses reload when picture is in failedAssetIDs.
        let backToFailed = StudioArtworkHydrationPolicy.plan(
            for: imageTheme,
            cachedPictureID: nil,
            hasCachedPicture: false,
            cachedTextureID: nil,
            hasCachedTexture: false,
            failedAssetIDs: [picID]
        )
        XCTAssertEqual(backToFailed, StudioArtworkHydrationPlan(pictureToLoad: nil, textureToLoad: nil))
        XCTAssertFalse(backToFailed.needsLoad)
    }

    func testArtworkHydrationPlanNeedsLoadTruthTable() {
        let picID = UUID()
        let texID = UUID()

        XCTAssertFalse(StudioArtworkHydrationPlan(pictureToLoad: nil, textureToLoad: nil).needsLoad)
        XCTAssertTrue(StudioArtworkHydrationPlan(pictureToLoad: picID, textureToLoad: nil).needsLoad)
        XCTAssertTrue(StudioArtworkHydrationPlan(pictureToLoad: nil, textureToLoad: texID).needsLoad)
        XCTAssertTrue(StudioArtworkHydrationPlan(pictureToLoad: picID, textureToLoad: texID).needsLoad)
    }

    func testStudioSlotRunStatePolicySeededRunningBundleIDs() {
        let cached: Set<String> = ["com.apple.Safari", "com.apple.Notes"]
        let dockApps = ["com.apple.Finder", "com.apple.Safari"]

        XCTAssertEqual(
            StudioSlotRunStatePolicy.seededRunningBundleIDs(
                slotSource: .runningDockApps,
                cachedRunningDockBundleIDs: dockApps,
                cachedRunningBundleIDs: cached
            ),
            ["com.apple.Safari", "com.apple.Notes", "com.apple.Finder"]
        )
        XCTAssertEqual(
            StudioSlotRunStatePolicy.seededRunningBundleIDs(
                slotSource: .runningDockApps,
                cachedRunningDockBundleIDs: nil,
                cachedRunningBundleIDs: cached
            ),
            cached
        )
        XCTAssertEqual(
            StudioSlotRunStatePolicy.seededRunningBundleIDs(
                slotSource: .usageAndPins,
                cachedRunningDockBundleIDs: dockApps,
                cachedRunningBundleIDs: cached
            ),
            cached
        )
    }

    func testStudioSlotRunStatePolicyApplyRunningBundleIDsUpdatesAndPreservesStates() {
        typealias Entry = StudioSlotRunStatePolicy.SlotEntry

        // No-op returns nil to avoid redundant SwiftUI redraws.
        let unchanged: [Entry] = [
            Entry(bundleID: "com.a", runState: .running),
            Entry(bundleID: "com.b", runState: .launchable),
            Entry(bundleID: "com.c", runState: .launching),
            Entry(bundleID: "com.d", runState: .failed),
            Entry(bundleID: nil, runState: .empty),
        ]
        XCTAssertNil(
            StudioSlotRunStatePolicy.applyRunningBundleIDs(["com.a", "com.c", "com.d"], to: unchanged)
        )
        XCTAssertNil(
            StudioSlotRunStatePolicy.applyRunningBundleIDs(["com.a"], to: [])
        )

        // Toggles `.launchable <-> .running` while preserving `.empty`, `.launching`, and `.failed`.
        let updated = StudioSlotRunStatePolicy.applyRunningBundleIDs(
            ["com.b", "com.c"],
            to: unchanged
        )
        XCTAssertEqual(
            updated,
            [
                Entry(bundleID: "com.a", runState: .launchable),
                Entry(bundleID: "com.b", runState: .running),
                Entry(bundleID: "com.c", runState: .launching),
                Entry(bundleID: "com.d", runState: .failed),
                Entry(bundleID: nil, runState: .empty),
            ]
        )
    }

    func testStudioSlotRunStatePolicyRunningNotificationActionCoversAllSlotSources() {
        for source in ProfileSlotSource.allCases {
            let action = StudioSlotRunStatePolicy.runningNotificationAction(for: source)
            switch source {
            case .runningDockApps:
                XCTAssertEqual(action, .refreshSlotsAndDock)
            case .usageAndPins:
                XCTAssertEqual(action, .refreshRunningStatesOnly)
            }
        }
    }

    func testStudioExportFeedbackPolicyTruthTable() {
        let bools = [false, true]
        var checked = 0
        for isWindowOpen in bools {
            for isSameProfile in bools {
                for isSameFeedbackEpoch in bools {
                    checked += 1
                    let expected = isWindowOpen && isSameProfile && isSameFeedbackEpoch
                    XCTAssertEqual(
                        StudioExportFeedbackPolicy.shouldPublishCompletionMessage(
                            isWindowOpen: isWindowOpen,
                            isSameProfile: isSameProfile,
                            isSameFeedbackEpoch: isSameFeedbackEpoch
                        ),
                        expected,
                        "isWindowOpen=\(isWindowOpen) isSameProfile=\(isSameProfile) isSameFeedbackEpoch=\(isSameFeedbackEpoch)"
                    )
                }
            }
        }
        XCTAssertEqual(checked, 8)
    }

    func testStudioToolProbePolicyTruthTables() {
        let bools = [false, true]
        var checked = 0
        for isWindowOpen in bools {
            for isMiniaturized in bools {
                for isSystemSuspended in bools {
                    checked += 1
                    let expected = isWindowOpen && !isMiniaturized && !isSystemSuspended
                    XCTAssertEqual(
                        StudioToolProbePolicy.shouldRunToolProbe(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "shouldRunToolProbe isWindowOpen=\(isWindowOpen) isMiniaturized=\(isMiniaturized) isSystemSuspended=\(isSystemSuspended)"
                    )
                    XCTAssertEqual(
                        StudioToolProbePolicy.shouldResumeCancelledProbes(
                            isWindowOpen: isWindowOpen,
                            isMiniaturized: isMiniaturized,
                            isSystemSuspended: isSystemSuspended
                        ),
                        expected,
                        "shouldResumeCancelledProbes isWindowOpen=\(isWindowOpen) isMiniaturized=\(isMiniaturized) isSystemSuspended=\(isSystemSuspended)"
                    )
                }
            }
        }
        XCTAssertEqual(checked, 8)

        // Closing Halo Studio must discard cancelled probes; temporary pauses retain them for resume.
        XCTAssertTrue(StudioToolProbePolicy.shouldRetainCancelledProbesForResume(isWindowClosing: false))
        XCTAssertFalse(StudioToolProbePolicy.shouldRetainCancelledProbesForResume(isWindowClosing: true))

        // Generation-token & cancellation writeback guard (exhaustive 2x2 = 4 combinations + UInt64.max wrap-around).
        var writebackChecked = 0
        for isTaskCancelled in bools {
            for sameGeneration in bools {
                writebackChecked += 1
                let probeGeneration: UInt64 = 7
                let currentGeneration: UInt64 = sameGeneration ? 7 : 8
                let expected = !isTaskCancelled && sameGeneration
                XCTAssertEqual(
                    StudioToolProbePolicy.shouldApplyProbeResult(
                        isTaskCancelled: isTaskCancelled,
                        probeGeneration: probeGeneration,
                        currentGeneration: currentGeneration
                    ),
                    expected,
                    "shouldApplyProbeResult cancelled=\(isTaskCancelled) sameGen=\(sameGeneration)"
                )
            }
        }
        XCTAssertEqual(writebackChecked, 4)

        // Wrap-around generation mismatch (UInt64.max -> 0) still rejects stale writebacks.
        XCTAssertFalse(
            StudioToolProbePolicy.shouldApplyProbeResult(
                isTaskCancelled: false,
                probeGeneration: UInt64.max,
                currentGeneration: 0
            )
        )
        XCTAssertTrue(
            StudioToolProbePolicy.shouldApplyProbeResult(
                isTaskCancelled: false,
                probeGeneration: 0,
                currentGeneration: 0
            )
        )

        // Full lifecycle interaction checks:
        // 1. Paused (miniaturized or system-suspended): do not spawn live probe, retain for resume, resume once active.
        XCTAssertFalse(StudioToolProbePolicy.shouldRunToolProbe(isWindowOpen: true, isMiniaturized: true, isSystemSuspended: false))
        XCTAssertTrue(StudioToolProbePolicy.shouldRetainCancelledProbesForResume(isWindowClosing: false))
        XCTAssertFalse(StudioToolProbePolicy.shouldResumeCancelledProbes(isWindowOpen: true, isMiniaturized: true, isSystemSuspended: false))
        XCTAssertTrue(StudioToolProbePolicy.shouldResumeCancelledProbes(isWindowOpen: true, isMiniaturized: false, isSystemSuspended: false))

        // 2. Closing window: do not spawn live probe, discard cancelled probes so fresh reopen never resurrects them.
        XCTAssertFalse(StudioToolProbePolicy.shouldRunToolProbe(isWindowOpen: false, isMiniaturized: false, isSystemSuspended: false))
        XCTAssertFalse(StudioToolProbePolicy.shouldRetainCancelledProbesForResume(isWindowClosing: true))
    }

    func testNormalizedPetalKeyHandlesNormalPaddedBlankExact255AndOversizedUTF8() {
        // Normal and whitespace-padded keys.
        XCTAssertEqual(StudioTheme.normalizedPetalKey("com.apple.Safari"), "com.apple.Safari")
        XCTAssertEqual(StudioTheme.normalizedPetalKey("  com.apple.Safari\t\n "), "com.apple.Safari")

        // Empty and whitespace-only keys.
        for blank in ["", " ", "   ", "\t\n\r "] {
            XCTAssertNil(StudioTheme.normalizedPetalKey(blank), "blank: \(blank.debugDescription)")
        }

        // Exact 255 UTF-8 byte ASCII key (and whitespace-padded variant whose trimmed length is 255).
        let exact255ASCII = String(repeating: "a", count: 255)
        XCTAssertEqual(exact255ASCII.utf8.count, 255)
        XCTAssertEqual(StudioTheme.normalizedPetalKey(exact255ASCII), exact255ASCII)
        XCTAssertEqual(StudioTheme.normalizedPetalKey("  \(exact255ASCII)\n"), exact255ASCII)

        // Exact 255 UTF-8 byte multi-byte key (85 * 3 = 255 UTF-8 bytes).
        let exact255MultiByte = String(repeating: "花", count: 85)
        XCTAssertEqual(exact255MultiByte.count, 85)
        XCTAssertEqual(exact255MultiByte.utf8.count, 255)
        XCTAssertEqual(StudioTheme.normalizedPetalKey(exact255MultiByte), exact255MultiByte)

        // 256 ASCII byte key is rejected.
        let oversizedASCII = String(repeating: "a", count: 256)
        XCTAssertEqual(oversizedASCII.utf8.count, 256)
        XCTAssertNil(StudioTheme.normalizedPetalKey(oversizedASCII))

        // Multi-byte UTF-8 keys where character count <= 255 but UTF-8 byte count > 255 are rejected.
        let oversizedCJK = String(repeating: "花", count: 86) // 86 chars, 258 UTF-8 bytes
        XCTAssertLessThanOrEqual(oversizedCJK.count, 255)
        XCTAssertGreaterThan(oversizedCJK.utf8.count, 255)
        XCTAssertNil(StudioTheme.normalizedPetalKey(oversizedCJK))

        let oversizedEmoji = String(repeating: "🌸", count: 64) // 64 chars, 256 UTF-8 bytes
        XCTAssertLessThanOrEqual(oversizedEmoji.count, 255)
        XCTAssertEqual(oversizedEmoji.utf8.count, 256)
        XCTAssertNil(StudioTheme.normalizedPetalKey(oversizedEmoji))
    }

    func testSetPetalAndHasCustomPetalNormalizeKeysSkipInvalidAndPreserveValidation() throws {
        var custom = StudioTheme.Petal()
        custom.color = "#4A90E2"
        custom.mount = .drop

        // Padded key normalizes cleanly, removes any pre-existing dirty padded key, and passes validated().
        var theme = StudioTheme()
        let paddedKey = "  com.apple.Safari\n"
        theme.petals[paddedKey] = .init() // pre-existing dirty key
        theme.setPetal(custom, for: paddedKey)
        XCTAssertEqual(theme.petals.keys.sorted(), ["com.apple.Safari"])
        XCTAssertEqual(theme.petals["com.apple.Safari"], custom)
        XCTAssertNil(theme.petals[paddedKey])
        XCTAssertTrue(theme.hasCustomPetal(for: "com.apple.Safari"))
        XCTAssertTrue(theme.hasCustomPetal(for: paddedKey))
        XCTAssertNoThrow(try theme.validated())

        // Clearing via padded key with nil removes the normalized key.
        theme.setPetal(nil, for: paddedKey)
        XCTAssertTrue(theme.petals.isEmpty)
        XCTAssertFalse(theme.hasCustomPetal(for: "com.apple.Safari"))
        XCTAssertFalse(theme.hasCustomPetal(for: paddedKey))

        // Clearing via padded key with default Petal() removes the normalized key (and any dirty key).
        theme.setPetal(custom, for: "com.apple.Safari")
        theme.petals[paddedKey] = custom
        theme.setPetal(.init(), for: paddedKey)
        XCTAssertTrue(theme.petals.isEmpty)
        XCTAssertFalse(theme.hasCustomPetal(for: "com.apple.Safari"))

        // Blank and oversized keys are ignored without polluting petals (and purge pre-existing dirty keys).
        let oversizedASCII = String(repeating: "a", count: 256)
        let oversizedMultiByte = String(repeating: "花", count: 86) // 86 chars, 258 UTF-8 bytes
        for invalidKey in ["", "   \n\t ", oversizedASCII, oversizedMultiByte] {
            var t = StudioTheme()
            t.petals[invalidKey] = custom // pre-existing dirty key
            t.setPetal(custom, for: invalidKey)
            XCTAssertTrue(t.petals.isEmpty, "invalid key should not remain in petals: \(invalidKey.debugDescription)")
            XCTAssertFalse(t.hasCustomPetal(for: invalidKey))
            XCTAssertNoThrow(try t.validated())
        }

        // Writing an invalid Petal field under a valid (even padded) key still fails validated().
        var invalidPetal = StudioTheme.Petal()
        invalidPetal.color = "not-a-color"
        var badColorTheme = StudioTheme()
        badColorTheme.setPetal(invalidPetal, for: paddedKey)
        XCTAssertEqual(badColorTheme.petals["com.apple.Safari"], invalidPetal)
        XCTAssertThrowsError(try badColorTheme.validated()) { error in
            XCTAssertEqual(error as? StudioError, .invalidTheme)
        }

        var outOfRangePetal = StudioTheme.Petal()
        outOfRangePetal.length = 1.5
        var badLengthTheme = StudioTheme()
        badLengthTheme.setPetal(outOfRangePetal, for: "com.apple.Safari")
        XCTAssertThrowsError(try badLengthTheme.validated()) { error in
            XCTAssertEqual(error as? StudioError, .invalidTheme)
        }

        // StudioRequest.applying(_:) continues rejecting out-of-range slot patches via validated().
        let request = try StudioRequest(text: "Style Browser", theme: .init(), locked: [], apps: [app])
        let invalidSlotPatch = Data(
            #"{"version":1,"changes":[{"layer":"slot","target":"slot-0","length":1.5}]}"#.utf8
        )
        XCTAssertThrowsError(try request.applying(invalidSlotPatch)) { error in
            XCTAssertEqual(error as? StudioError, .invalidTheme)
        }
    }

    func testPetalLookupSymmetryWithSetPetalAndHasCustomPetal() throws {
        let canonical = "com.apple.Safari"
        let paddedVariants = [" com.apple.Safari", "com.apple.Safari ", "\t com.apple.Safari\n"]
        let exact255 = String(repeating: "x", count: 255)
        let exact255Padded = "  \(exact255)\n"
        let invalidKeys = [
            "",
            " ",
            "   \n\t ",
            String(repeating: "a", count: 256),
            String(repeating: "花", count: 86),  // 86 chars, 258 UTF-8 bytes
            String(repeating: "🌸", count: 64),  // 64 chars, 256 UTF-8 bytes
        ]

        var theme = StudioTheme()
        XCTAssertNil(theme.petal(for: canonical))
        XCTAssertFalse(theme.hasCustomPetal(for: canonical))
        for padded in paddedVariants {
            XCTAssertNil(theme.petal(for: padded))
            XCTAssertFalse(theme.hasCustomPetal(for: padded))
        }
        for invalid in invalidKeys {
            XCTAssertNil(theme.petal(for: invalid))
            XCTAssertFalse(theme.hasCustomPetal(for: invalid))
        }

        // Setting petal color via padded key normalizes storage, passes validated(), and is symmetric.
        var colored = StudioTheme.Petal()
        colored.color = "#EFC154"
        theme.setPetal(colored, for: paddedVariants[2])
        XCTAssertEqual(theme.petals.keys.sorted(), [canonical])
        XCTAssertEqual(theme.petal(for: canonical), colored)
        XCTAssertTrue(theme.hasCustomPetal(for: canonical))
        for padded in paddedVariants {
            XCTAssertEqual(theme.petal(for: padded), colored)
            XCTAssertTrue(theme.hasCustomPetal(for: padded))
        }
        XCTAssertNoThrow(try theme.validated())

        // Exact 255-byte key is stored and read symmetrically across canonical and padded forms.
        var edgePetal = StudioTheme.Petal()
        edgePetal.color = "#4A90E2"
        theme.setPetal(edgePetal, for: exact255Padded)
        XCTAssertEqual(theme.petal(for: exact255), edgePetal)
        XCTAssertEqual(theme.petal(for: exact255Padded), edgePetal)
        XCTAssertTrue(theme.hasCustomPetal(for: exact255))
        XCTAssertTrue(theme.hasCustomPetal(for: exact255Padded))
        XCTAssertNoThrow(try theme.validated())

        // Invalid (blank / > 255-UTF8-byte) keys never pollute petals and always read back nil.
        for invalid in invalidKeys {
            theme.setPetal(colored, for: invalid)
            XCTAssertNil(theme.petal(for: invalid))
            XCTAssertFalse(theme.hasCustomPetal(for: invalid))
            XCTAssertNil(theme.petals[invalid])
        }
        XCTAssertEqual(theme.petals.keys.sorted(), [canonical, exact255].sorted())
        XCTAssertNoThrow(try theme.validated())

        // Resetting via nil and default Petal() clears petal(for:) and hasCustomPetal(for:) symmetrically.
        theme.setPetal(nil, for: paddedVariants[0])
        XCTAssertNil(theme.petal(for: canonical))
        XCTAssertNil(theme.petal(for: paddedVariants[2]))
        XCTAssertFalse(theme.hasCustomPetal(for: canonical))

        theme.setPetal(.init(), for: exact255)
        XCTAssertNil(theme.petal(for: exact255))
        XCTAssertNil(theme.petal(for: exact255Padded))
        XCTAssertFalse(theme.hasCustomPetal(for: exact255))
        XCTAssertTrue(theme.petals.isEmpty)
        XCTAssertNoThrow(try theme.validated())
    }

    func testStudioRequestWithPaddedBundleIDInheritsAndMergesCanonicalPetal() throws {
        let canonical = "com.apple.Safari"
        let padded = "  com.apple.Safari\n"

        var base = StudioTheme()
        var existing = StudioTheme.Petal()
        existing.color = "#123456"
        existing.length = 0.88
        existing.iconScale = 0.92
        existing.mount = .tile
        base.setPetal(existing, for: canonical)

        let paddedApp = AppRef(bundleID: padded, name: "Safari")
        let request = try StudioRequest(
            text: "Make Safari gold",
            theme: base,
            locked: [],
            apps: [paddedApp]
        )

        // Anonymized layout embedded in the prompt inherits the existing canonical petal.
        let layoutLine = try XCTUnwrap(
            request.prompt.split(separator: "\n").first { $0.hasPrefix("Current layout: ") }
        )
        let layoutJSON = String(layoutLine.dropFirst("Current layout: ".count))
        let anonymous = try JSONDecoder().decode(StudioTheme.self, from: Data(layoutJSON.utf8))
        XCTAssertEqual(anonymous.petals, ["slot-0": existing])

        // Applying a partial patch merges into the existing petal without losing other fields.
        let patch = Data(
            ##"{"version":1,"changes":[{"layer":"slot","target":"slot-0","color":"#EFC154"}]}"##.utf8
        )
        let result = try request.applying(patch)
        XCTAssertEqual(result.changed, [.wheel])
        XCTAssertEqual(result.theme.petals.keys.sorted(), [canonical])

        var expected = existing
        expected.color = "#EFC154"
        XCTAssertEqual(result.theme.petal(for: canonical), expected)
        XCTAssertEqual(result.theme.petal(for: padded), expected)
        XCTAssertNil(result.theme.petals[padded])
        XCTAssertNoThrow(try result.theme.validated())
    }

    func testLockedLayerEquivalentEchoAndEmptyPatchesDoNotReportSkipped() throws {
        var initial = StudioTheme()
        initial.backdrop = .pond
        initial.backgroundColor = "#123456"
        initial.dim = 0.25
        initial.shape = .leaf
        initial.color = "#22AA66"
        initial.curve = 0.4
        initial.shoulder = 0.5
        initial.opacity = 0.85
        initial.ripple = false
        initial.clock.visible = true
        initial.clock.x = 0.2
        initial.clock.y = 0.3
        initial.clock.scale = 1.1
        initial.agents.visible = true
        initial.agents.x = 0.7
        initial.agents.y = 0.8
        initial.agents.scale = 0.9
        initial.waitingOnly = true
        var existingPetal = StudioTheme.Petal()
        existingPetal.color = "#EFC154"
        existingPetal.length = 0.95
        existingPetal.iconScale = 0.9
        existingPetal.mount = .drop
        initial.setPetal(existingPetal, for: app.bundleID)

        let allLocked: Set<StudioTheme.Layer> = [.background, .wheel, .widgets]
        let request = try StudioRequest(text: "Keep everything", theme: initial, locked: allLocked, apps: [app])

        let echoedPatch = Data(##"""
        {"version":1,"changes":[
            {"layer":"background","style":"pond","color":"#123456","dim":0.25},
            {"layer":"wheel","shape":"leaf","color":"#22AA66","curve":0.4,"shoulder":0.5,"opacity":0.85,"ripple":false},
            {"layer":"slot","target":"slot-0","color":"#EFC154","length":0.95,"iconScale":0.9,"mount":"drop"},
            {"layer":"clock","visible":true,"x":0.2,"y":0.3,"scale":1.1},
            {"layer":"agents","visible":true,"x":0.7,"y":0.8,"scale":0.9,"filter":"needsInput"}
        ]}
        """##.utf8)
        let echoedResult = try request.applying(echoedPatch)
        XCTAssertTrue(echoedResult.changed.isEmpty)
        XCTAssertTrue(echoedResult.skipped.isEmpty)
        XCTAssertEqual(echoedResult.theme, initial)

        let emptyLayerPatch = Data(##"""
        {"version":1,"changes":[
            {"layer":"background"},
            {"layer":"wheel"},
            {"layer":"slot","target":"slot-0"},
            {"layer":"clock"},
            {"layer":"agents"}
        ]}
        """##.utf8)
        let emptyResult = try request.applying(emptyLayerPatch)
        XCTAssertTrue(emptyResult.changed.isEmpty)
        XCTAssertTrue(emptyResult.skipped.isEmpty)
        XCTAssertEqual(emptyResult.theme, initial)
    }

    func testMixedEchoedLockedBackgroundAndChangedUnlockedWheel() throws {
        var initial = StudioTheme()
        initial.backdrop = .pond
        initial.shape = .classic

        let request = try StudioRequest(text: "Leaf wheel", theme: initial, locked: [.background], apps: [app])
        let patch = Data(##"""
        {"version":1,"changes":[
            {"layer":"background","style":"pond"},
            {"layer":"wheel","shape":"leaf"}
        ]}
        """##.utf8)
        let result = try request.applying(patch)
        XCTAssertEqual(result.changed, [.wheel])
        XCTAssertTrue(result.skipped.isEmpty)
        XCTAssertEqual(result.theme.backdrop, .pond)
        XCTAssertEqual(result.theme.shape, .leaf)
    }

    func testLockedBackgroundWithActualChangeReportsSkippedAndPreservesTheme() throws {
        var initial = StudioTheme()
        initial.backdrop = .pond

        let request = try StudioRequest(text: "Night sky", theme: initial, locked: [.background], apps: [app])
        let patch = Data(#"{"version":1,"changes":[{"layer":"background","style":"night"}]}"#.utf8)
        let result = try request.applying(patch)
        XCTAssertTrue(result.changed.isEmpty)
        XCTAssertEqual(result.skipped, [.background])
        XCTAssertEqual(result.theme, initial)
    }

    func testLockedBackgroundWithOutOfRangeValueStillThrowsInvalidTheme() throws {
        var initial = StudioTheme()
        initial.backdrop = .pond

        let request = try StudioRequest(text: "Too dim", theme: initial, locked: [.background], apps: [app])
        let patch = Data(#"{"version":1,"changes":[{"layer":"background","dim":2.0}]}"#.utf8)
        XCTAssertThrowsError(try request.applying(patch)) { error in
            XCTAssertEqual(error as? StudioError, .invalidTheme)
        }
    }

    func testCancellingWheelPatchesReportEmptyChangedLayers() throws {
        let original = StudioTheme()
        let request = try StudioRequest(text: "Try petal then revert", theme: original, locked: [], apps: [app])

        let patch = Data(##"""
        {"version":1,"changes":[
            {"layer":"wheel","shape":"petal"},
            {"layer":"wheel","shape":"classic"}
        ]}
        """##.utf8)
        let result = try request.applying(patch)
        XCTAssertEqual(result.theme, original)
        XCTAssertTrue(result.changed.isEmpty)
        XCTAssertTrue(result.skipped.isEmpty)
    }

    func testCancellingWheelWithNetBackgroundChangeReportsOnlyBackground() throws {
        let original = StudioTheme()
        let request = try StudioRequest(text: "Adjust dim", theme: original, locked: [], apps: [app])

        let patch = Data(##"""
        {"version":1,"changes":[
            {"layer":"wheel","shape":"petal","opacity":0.5},
            {"layer":"background","dim":0.6},
            {"layer":"wheel","shape":"classic","opacity":0.95}
        ]}
        """##.utf8)
        let result = try request.applying(patch)
        XCTAssertEqual(result.changed, [.background])
        XCTAssertTrue(result.skipped.isEmpty)
        XCTAssertEqual(result.theme.shape, original.shape)
        XCTAssertEqual(result.theme.opacity, original.opacity)
        XCTAssertEqual(result.theme.dim, 0.6, accuracy: 0.0001)
    }

    func testCancellingSlotBackgroundAndWidgetsPatchesReportEmptyChangedLayers() throws {
        let original = StudioTheme()
        let request = try StudioRequest(text: "Round-trip edits", theme: original, locked: [], apps: [app])

        // Cancelling slot petal edit (custom -> reset back to default prunes key).
        let slotPatch = Data(##"""
        {"version":1,"changes":[
            {"layer":"slot","target":"slot-0","mount":"drop","length":0.9},
            {"layer":"slot","target":"slot-0","mount":"none","length":1.0}
        ]}
        """##.utf8)
        let slotResult = try request.applying(slotPatch)
        XCTAssertEqual(slotResult.theme, original)
        XCTAssertTrue(slotResult.changed.isEmpty)
        XCTAssertTrue(slotResult.skipped.isEmpty)

        // Cancelling background edits (dim & cropX).
        let backgroundPatch = Data(##"""
        {"version":1,"changes":[
            {"layer":"background","dim":0.7,"cropX":0.2},
            {"layer":"background","dim":0.25,"cropX":0.5}
        ]}
        """##.utf8)
        let backgroundResult = try request.applying(backgroundPatch)
        XCTAssertEqual(backgroundResult.theme, original)
        XCTAssertTrue(backgroundResult.changed.isEmpty)
        XCTAssertTrue(backgroundResult.skipped.isEmpty)

        // Cancelling widgets edits (clock & agents & waitingOnly filter).
        let widgetsPatch = Data(##"""
        {"version":1,"changes":[
            {"layer":"clock","visible":true,"scale":1.3},
            {"layer":"agents","visible":true,"filter":"needsInput"},
            {"layer":"clock","visible":false,"scale":1.0},
            {"layer":"agents","visible":false,"filter":"all"}
        ]}
        """##.utf8)
        let widgetsResult = try request.applying(widgetsPatch)
        XCTAssertEqual(widgetsResult.theme, original)
        XCTAssertTrue(widgetsResult.changed.isEmpty)
        XCTAssertTrue(widgetsResult.skipped.isEmpty)
    }

    func testCancellingUnlockedPatchesWithLockedLayerStillRecordsSkippedOnly() throws {
        var original = StudioTheme()
        original.backdrop = .pond

        let request = try StudioRequest(
            text: "Locked background plus cancelling wheel and net widgets",
            theme: original,
            locked: [.background],
            apps: [app]
        )

        // Cancelling unlocked wheel + locked background attempt -> changed is empty, skipped has .background.
        let cancellingOnly = Data(##"""
        {"version":1,"changes":[
            {"layer":"wheel","shape":"leaf"},
            {"layer":"background","style":"night"},
            {"layer":"wheel","shape":"classic"}
        ]}
        """##.utf8)
        let res1 = try request.applying(cancellingOnly)
        XCTAssertEqual(res1.theme, original)
        XCTAssertTrue(res1.changed.isEmpty)
        XCTAssertEqual(res1.skipped, [.background])

        // Cancelling unlocked wheel + locked background attempt + net widgets change.
        let withNetWidgets = Data(##"""
        {"version":1,"changes":[
            {"layer":"wheel","shape":"petal"},
            {"layer":"background","dim":0.7},
            {"layer":"clock","visible":true},
            {"layer":"wheel","shape":"classic"}
        ]}
        """##.utf8)
        let res2 = try request.applying(withNetWidgets)
        XCTAssertEqual(res2.changed, [.widgets])
        XCTAssertEqual(res2.skipped, [.background])
        XCTAssertEqual(res2.theme.shape, .classic)
        XCTAssertEqual(res2.theme.backdrop, .pond)
        XCTAssertEqual(res2.theme.dim, original.dim)
        XCTAssertTrue(res2.theme.clock.visible)
    }
}
