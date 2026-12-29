import Darwin
import Foundation
import XCTest
import HaloCore

final class StudioAssetCleanerTests: XCTestCase {
    private var rootDir: URL!
    private var themesDir: URL!
    private var assetsDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StudioAssetCleanerTests-\(UUID().uuidString)", isDirectory: true)
        themesDir = rootDir.appendingPathComponent("themes", isDirectory: true)
        assetsDir = rootDir.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let rootDir {
            try? FileManager.default.removeItem(at: rootDir)
        }
        rootDir = nil
        themesDir = nil
        assetsDir = nil
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func ensureDirs(themes: Bool = true, assets: Bool = true) throws {
        if themes {
            try FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)
        }
        if assets {
            try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        }
    }

    @discardableResult
    private func writeTheme(_ theme: StudioTheme, for profileID: UUID) throws -> URL {
        let url = themesDir.appendingPathComponent("\(profileID.uuidString).json")
        let data = try JSONEncoder().encode(theme)
        try data.write(to: url, options: [.atomic])
        return url
    }

    @discardableResult
    private func writeAsset(_ id: UUID, bytes: Data = Data([0x89, 0x50, 0x4E, 0x47])) throws -> URL {
        let url = assetsDir.appendingPathComponent("\(id.uuidString).png")
        try bytes.write(to: url, options: [.atomic])
        return url
    }

    private func decodeTheme(at url: URL) throws -> StudioTheme {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(StudioTheme.self, from: data).validated()
    }

    private func pathExists(_ url: URL) -> Bool {
        // Use lstat-style attributes check so symlinks (even dangling) are detected accurately.
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    // MARK: - Tests

    func testPrunesStaleThemesAndOrphanAssetsWhileKeepingLiveAndExtraReferenced() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let deletedProfileID = UUID()

        let livePictureID = UUID()
        let liveTextureID = UUID()
        let draftAssetID = UUID()
        let staleProfileAssetID = UUID()
        let orphanAssetID = UUID()

        var liveTheme = StudioTheme()
        liveTheme.backdrop = .image
        liveTheme.picture = livePictureID
        liveTheme.texture = liveTextureID
        let liveThemeURL = try writeTheme(liveTheme, for: liveProfileID)

        var staleTheme = StudioTheme()
        staleTheme.backdrop = .image
        staleTheme.picture = staleProfileAssetID
        let staleThemeURL = try writeTheme(staleTheme, for: deletedProfileID)

        let livePictureURL = try writeAsset(livePictureID)
        let liveTextureURL = try writeAsset(liveTextureID)
        let draftAssetURL = try writeAsset(draftAssetID)
        let staleAssetURL = try writeAsset(staleProfileAssetID)
        let orphanAssetURL = try writeAsset(orphanAssetID)

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            extraReferenced: [draftAssetID],
            loadTheme: decodeTheme(at:)
        )

        XCTAssertEqual(
            report,
            StudioAssetPruneReport(
                removedThemes: 1,
                removedAssetIDs: [staleProfileAssetID, orphanAssetID],
                abortedDueToUnreadableTheme: false
            )
        )

        XCTAssertTrue(pathExists(liveThemeURL))
        XCTAssertFalse(pathExists(staleThemeURL))
        XCTAssertTrue(pathExists(livePictureURL))
        XCTAssertTrue(pathExists(liveTextureURL))
        XCTAssertTrue(pathExists(draftAssetURL))
        XCTAssertFalse(pathExists(staleAssetURL))
        XCTAssertFalse(pathExists(orphanAssetURL))
    }

    func testPreservesNonUUIDAndHiddenFilesUntouched() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let hiddenProfileID = UUID()
        let hiddenAssetID = UUID()
        let orphanAssetID = UUID()

        let liveThemeURL = try writeTheme(StudioTheme(), for: liveProfileID)
        let backupJSONURL = themesDir.appendingPathComponent("backup.json")
        try Data("{\"note\":\"keep\"}".utf8).write(to: backupJSONURL)
        let hiddenThemeURL = themesDir.appendingPathComponent(".\(hiddenProfileID.uuidString).json")
        try Data("not-json".utf8).write(to: hiddenThemeURL)

        let notesPNGURL = assetsDir.appendingPathComponent("notes.png")
        try Data([1, 2, 3]).write(to: notesPNGURL)
        let hiddenAssetURL = assetsDir.appendingPathComponent(".\(hiddenAssetID.uuidString).png")
        try Data([4, 5, 6]).write(to: hiddenAssetURL)
        let orphanAssetURL = try writeAsset(orphanAssetID)

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: decodeTheme(at:)
        )

        XCTAssertEqual(report.removedThemes, 0)
        XCTAssertEqual(report.removedAssetIDs, [orphanAssetID])
        XCTAssertFalse(report.abortedDueToUnreadableTheme)

        XCTAssertTrue(pathExists(liveThemeURL))
        XCTAssertTrue(pathExists(backupJSONURL))
        XCTAssertTrue(pathExists(hiddenThemeURL))
        XCTAssertTrue(pathExists(notesPNGURL))
        XCTAssertTrue(pathExists(hiddenAssetURL))
        XCTAssertFalse(pathExists(orphanAssetURL))
    }

    func testFailClosedWhenLiveProfileThemeIsCorrupt() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let orphanAssetID = UUID()

        let corruptLiveThemeURL = themesDir.appendingPathComponent("\(liveProfileID.uuidString).json")
        try Data("{corrupt json".utf8).write(to: corruptLiveThemeURL)
        let orphanAssetURL = try writeAsset(orphanAssetID)

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: decodeTheme(at:)
        )

        XCTAssertTrue(report.abortedDueToUnreadableTheme)
        XCTAssertTrue(report.removedAssetIDs.isEmpty)
        XCTAssertEqual(report.removedThemes, 0)
        XCTAssertTrue(pathExists(corruptLiveThemeURL))
        XCTAssertTrue(pathExists(orphanAssetURL))
    }

    func testCorruptDeletedProfileThemeIsRemovedWithoutBlockingGC() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let deletedProfileID = UUID()
        let liveAssetID = UUID()
        let orphanAssetID = UUID()

        var liveTheme = StudioTheme()
        liveTheme.texture = liveAssetID
        let liveThemeURL = try writeTheme(liveTheme, for: liveProfileID)

        let corruptDeletedThemeURL = themesDir.appendingPathComponent("\(deletedProfileID.uuidString).json")
        try Data("<<<corrupt-deleted-profile-bytes>>>".utf8).write(to: corruptDeletedThemeURL)

        let liveAssetURL = try writeAsset(liveAssetID)
        let orphanAssetURL = try writeAsset(orphanAssetID)

        var decodedURLs: [URL] = []
        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: { url in
                decodedURLs.append(url)
                return try decodeTheme(at: url)
            }
        )

        XCTAssertEqual(
            report,
            StudioAssetPruneReport(
                removedThemes: 1,
                removedAssetIDs: [orphanAssetID],
                abortedDueToUnreadableTheme: false
            )
        )
        XCTAssertEqual(decodedURLs.map(\.lastPathComponent), [liveThemeURL.lastPathComponent])
        XCTAssertTrue(pathExists(liveThemeURL))
        XCTAssertFalse(pathExists(corruptDeletedThemeURL))
        XCTAssertTrue(pathExists(liveAssetURL))
        XCTAssertFalse(pathExists(orphanAssetURL))
    }

    func testNeverDeletesSubdirectoryOrSymlinkNamedWithUUID() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let deletedRegularProfileID = UUID()
        let deletedDirProfileID = UUID()
        let deletedSymlinkProfileID = UUID()

        let dirAssetID = UUID()
        let symlinkAssetID = UUID()
        let regularOrphanID = UUID()

        _ = try writeTheme(StudioTheme(), for: liveProfileID)
        let deletedRegularThemeURL = try writeTheme(StudioTheme(), for: deletedRegularProfileID)

        // Subdirectory named <deleted-UUID>.json
        let deletedDirThemeURL = themesDir.appendingPathComponent("\(deletedDirProfileID.uuidString).json", isDirectory: true)
        try FileManager.default.createDirectory(at: deletedDirThemeURL, withIntermediateDirectories: true)
        let nestedThemeSentinel = deletedDirThemeURL.appendingPathComponent("keep.txt")
        try Data("sentinel".utf8).write(to: nestedThemeSentinel)

        // Symlink named <deleted-UUID>.json pointing to an external file
        let externalThemeTarget = rootDir.appendingPathComponent("external-theme.json")
        try Data("{}".utf8).write(to: externalThemeTarget)
        let deletedSymlinkThemeURL = themesDir.appendingPathComponent("\(deletedSymlinkProfileID.uuidString).json")
        try FileManager.default.createSymbolicLink(at: deletedSymlinkThemeURL, withDestinationURL: externalThemeTarget)

        // Subdirectory named <UUID>.png
        let dirAssetURL = assetsDir.appendingPathComponent("\(dirAssetID.uuidString).png", isDirectory: true)
        try FileManager.default.createDirectory(at: dirAssetURL, withIntermediateDirectories: true)
        let nestedAssetSentinel = dirAssetURL.appendingPathComponent("inside.bin")
        try Data([1, 2, 3]).write(to: nestedAssetSentinel)

        // Symlink named <UUID>.png pointing to an external file
        let externalAssetTarget = rootDir.appendingPathComponent("external-asset.png")
        try Data([9, 8, 7]).write(to: externalAssetTarget)
        let symlinkAssetURL = assetsDir.appendingPathComponent("\(symlinkAssetID.uuidString).png")
        try FileManager.default.createSymbolicLink(at: symlinkAssetURL, withDestinationURL: externalAssetTarget)

        // Regular orphan asset that SHOULD be deleted
        let regularOrphanURL = try writeAsset(regularOrphanID)

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: decodeTheme(at:)
        )

        XCTAssertEqual(
            report,
            StudioAssetPruneReport(
                removedThemes: 1,
                removedAssetIDs: [regularOrphanID],
                abortedDueToUnreadableTheme: false
            )
        )

        XCTAssertFalse(pathExists(deletedRegularThemeURL))
        XCTAssertFalse(pathExists(regularOrphanURL))

        XCTAssertTrue(pathExists(deletedDirThemeURL))
        XCTAssertTrue(pathExists(nestedThemeSentinel))
        XCTAssertTrue(pathExists(deletedSymlinkThemeURL))
        XCTAssertTrue(pathExists(externalThemeTarget))

        XCTAssertTrue(pathExists(dirAssetURL))
        XCTAssertTrue(pathExists(nestedAssetSentinel))
        XCTAssertTrue(pathExists(symlinkAssetURL))
        XCTAssertTrue(pathExists(externalAssetTarget))
    }

    func testFailClosedWhenLiveProfileThemeIsSymlinkOrDirectory() throws {
        try ensureDirs()

        let liveSymlinkProfileID = UUID()
        let liveDirProfileID = UUID()
        let orphanAssetID = UUID()

        let externalTheme = rootDir.appendingPathComponent("real-theme.json")
        try JSONEncoder().encode(StudioTheme()).write(to: externalTheme)
        let liveSymlinkURL = themesDir.appendingPathComponent("\(liveSymlinkProfileID.uuidString).json")
        try FileManager.default.createSymbolicLink(at: liveSymlinkURL, withDestinationURL: externalTheme)

        let orphanAssetURL = try writeAsset(orphanAssetID)

        // 1. Symlink live theme fails closed
        let symlinkReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveSymlinkProfileID],
            loadTheme: decodeTheme(at:)
        )
        XCTAssertTrue(symlinkReport.abortedDueToUnreadableTheme)
        XCTAssertTrue(symlinkReport.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(liveSymlinkURL))
        XCTAssertTrue(pathExists(orphanAssetURL))

        // 2. Directory live theme fails closed
        try FileManager.default.removeItem(at: liveSymlinkURL)
        let liveDirURL = themesDir.appendingPathComponent("\(liveDirProfileID.uuidString).json", isDirectory: true)
        try FileManager.default.createDirectory(at: liveDirURL, withIntermediateDirectories: true)

        let dirReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveDirProfileID],
            loadTheme: decodeTheme(at:)
        )
        XCTAssertTrue(dirReport.abortedDueToUnreadableTheme)
        XCTAssertTrue(dirReport.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(liveDirURL))
        XCTAssertTrue(pathExists(orphanAssetURL))
    }

    func testFailClosedWhenThemesDirIsNotADirectory() throws {
        try ensureDirs(themes: false, assets: true)
        try Data("not-a-directory".utf8).write(to: themesDir)

        let orphanAssetID = UUID()
        let orphanAssetURL = try writeAsset(orphanAssetID)

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [],
            loadTheme: decodeTheme(at:)
        )

        XCTAssertTrue(report.abortedDueToUnreadableTheme)
        XCTAssertEqual(report.removedThemes, 0)
        XCTAssertTrue(report.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(orphanAssetURL))
    }

    func testHandlesMissingDirectoriesCleanly() throws {
        // 1. Both directories missing
        let emptyReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [UUID()],
            loadTheme: decodeTheme(at:)
        )
        XCTAssertEqual(
            emptyReport,
            StudioAssetPruneReport(removedThemes: 0, removedAssetIDs: [], abortedDueToUnreadableTheme: false)
        )

        // 2. Missing themesDir, existing assetsDir
        try ensureDirs(themes: false, assets: true)
        let keptID = UUID()
        let orphanID = UUID()
        let keptURL = try writeAsset(keptID)
        let orphanURL = try writeAsset(orphanID)

        let assetsOnlyReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [UUID()],
            extraReferenced: [keptID],
            loadTheme: decodeTheme(at:)
        )
        XCTAssertEqual(
            assetsOnlyReport,
            StudioAssetPruneReport(removedThemes: 0, removedAssetIDs: [orphanID], abortedDueToUnreadableTheme: false)
        )
        XCTAssertTrue(pathExists(keptURL))
        XCTAssertFalse(pathExists(orphanURL))

        // 3. Existing themesDir, missing assetsDir
        try FileManager.default.removeItem(at: assetsDir)
        try ensureDirs(themes: true, assets: false)
        let liveProfileID = UUID()
        let deletedProfileID = UUID()
        let liveThemeURL = try writeTheme(StudioTheme(), for: liveProfileID)
        let deletedThemeURL = try writeTheme(StudioTheme(), for: deletedProfileID)

        let themesOnlyReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: decodeTheme(at:)
        )
        XCTAssertEqual(
            themesOnlyReport,
            StudioAssetPruneReport(removedThemes: 1, removedAssetIDs: [], abortedDueToUnreadableTheme: false)
        )
        XCTAssertTrue(pathExists(liveThemeURL))
        XCTAssertFalse(pathExists(deletedThemeURL))
    }

    func testNilActiveProfileIDsRetainsAllThemesAndPrunesOnlyUnreferencedAssets() throws {
        try ensureDirs()

        let profileA = UUID()
        let profileB = UUID()
        let assetA = UUID()
        let assetB = UUID()
        let orphan = UUID()

        var themeA = StudioTheme()
        themeA.texture = assetA
        var themeB = StudioTheme()
        themeB.backdrop = .image
        themeB.picture = assetB

        let themeAURL = try writeTheme(themeA, for: profileA)
        let themeBURL = try writeTheme(themeB, for: profileB)
        let assetAURL = try writeAsset(assetA)
        let assetBURL = try writeAsset(assetB)
        let orphanURL = try writeAsset(orphan)

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: nil,
            loadTheme: decodeTheme(at:)
        )

        XCTAssertEqual(
            report,
            StudioAssetPruneReport(removedThemes: 0, removedAssetIDs: [orphan], abortedDueToUnreadableTheme: false)
        )
        XCTAssertTrue(pathExists(themeAURL))
        XCTAssertTrue(pathExists(themeBURL))
        XCTAssertTrue(pathExists(assetAURL))
        XCTAssertTrue(pathExists(assetBURL))
        XCTAssertFalse(pathExists(orphanURL))
    }

    func testFailClosedWhenThemesDirIsDanglingOrDirectorySymlink_andSkipsSymlinkedAssetsDir() throws {
        // 1. Dangling symlink for themesDir must fail closed and keep all assets intact.
        try ensureDirs(themes: false, assets: true)
        let missingTarget = rootDir.appendingPathComponent("nonexistent-themes", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: themesDir, withDestinationURL: missingTarget)
        let assetID = UUID()
        let assetURL = try writeAsset(assetID)

        let danglingReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [],
            loadTheme: decodeTheme(at:)
        )
        XCTAssertTrue(danglingReport.abortedDueToUnreadableTheme)
        XCTAssertTrue(danglingReport.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(assetURL))

        // 2. Directory symlink for themesDir must also fail closed without deleting external files.
        try FileManager.default.removeItem(at: themesDir)
        let externalThemes = rootDir.appendingPathComponent("external-themes", isDirectory: true)
        try FileManager.default.createDirectory(at: externalThemes, withIntermediateDirectories: true)
        let externalThemeFile = externalThemes.appendingPathComponent("\(UUID().uuidString).json")
        try JSONEncoder().encode(StudioTheme()).write(to: externalThemeFile)
        try FileManager.default.createSymbolicLink(at: themesDir, withDestinationURL: externalThemes)

        let dirSymlinkReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [],
            loadTheme: decodeTheme(at:)
        )
        XCTAssertTrue(dirSymlinkReport.abortedDueToUnreadableTheme)
        XCTAssertEqual(dirSymlinkReport.removedThemes, 0)
        XCTAssertTrue(dirSymlinkReport.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(externalThemeFile))
        XCTAssertTrue(pathExists(assetURL))

        // 3. Symlinked assetsDir must never traverse into or delete files in external directories.
        try FileManager.default.removeItem(at: themesDir)
        try FileManager.default.removeItem(at: assetsDir)
        try ensureDirs(themes: true, assets: false)
        let externalAssets = rootDir.appendingPathComponent("external-assets", isDirectory: true)
        try FileManager.default.createDirectory(at: externalAssets, withIntermediateDirectories: true)
        let externalAssetFile = externalAssets.appendingPathComponent("\(UUID().uuidString).png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: externalAssetFile)
        try FileManager.default.createSymbolicLink(at: assetsDir, withDestinationURL: externalAssets)

        let symlinkAssetsReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [],
            loadTheme: decodeTheme(at:)
        )
        XCTAssertFalse(symlinkAssetsReport.abortedDueToUnreadableTheme)
        XCTAssertTrue(symlinkAssetsReport.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(externalAssetFile))
    }

    func testFailClosedWhenLiveThemeIsDanglingSymlinkWithoutInvokingLoadTheme() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let orphanAssetID = UUID()
        let missingTarget = rootDir.appendingPathComponent("does-not-exist.json")
        let danglingThemeURL = themesDir.appendingPathComponent("\(liveProfileID.uuidString).json")
        try FileManager.default.createSymbolicLink(at: danglingThemeURL, withDestinationURL: missingTarget)
        let orphanAssetURL = try writeAsset(orphanAssetID)

        var loadThemeCalls = 0
        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: { url in
                loadThemeCalls += 1
                return try decodeTheme(at: url)
            }
        )

        XCTAssertTrue(report.abortedDueToUnreadableTheme)
        XCTAssertEqual(report.removedThemes, 0)
        XCTAssertTrue(report.removedAssetIDs.isEmpty)
        XCTAssertEqual(loadThemeCalls, 0)
        XCTAssertTrue(pathExists(danglingThemeURL))
        XCTAssertTrue(pathExists(orphanAssetURL))
    }

    func testFailClosedWhenSymlinkedThemePresentWithNilActiveProfileIDs() throws {
        try ensureDirs()

        let validProfileID = UUID()
        let symlinkProfileID = UUID()
        let liveAssetID = UUID()
        let orphanAssetID = UUID()

        var validTheme = StudioTheme()
        validTheme.texture = liveAssetID
        let validThemeURL = try writeTheme(validTheme, for: validProfileID)

        let externalTheme = rootDir.appendingPathComponent("external-valid.json")
        try JSONEncoder().encode(StudioTheme()).write(to: externalTheme)
        let symlinkThemeURL = themesDir.appendingPathComponent("\(symlinkProfileID.uuidString).json")
        try FileManager.default.createSymbolicLink(at: symlinkThemeURL, withDestinationURL: externalTheme)

        let liveAssetURL = try writeAsset(liveAssetID)
        let orphanAssetURL = try writeAsset(orphanAssetID)

        var loadedURLs: [URL] = []
        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: nil,
            loadTheme: { url in
                loadedURLs.append(url)
                return try decodeTheme(at: url)
            }
        )

        XCTAssertTrue(report.abortedDueToUnreadableTheme)
        XCTAssertEqual(report.removedThemes, 0)
        XCTAssertTrue(report.removedAssetIDs.isEmpty)
        XCTAssertFalse(loadedURLs.contains(symlinkThemeURL))
        XCTAssertTrue(pathExists(validThemeURL))
        XCTAssertTrue(pathExists(symlinkThemeURL))
        XCTAssertTrue(pathExists(externalTheme))
        XCTAssertTrue(pathExists(liveAssetURL))
        XCTAssertTrue(pathExists(orphanAssetURL))
    }

    func testSkipsDanglingSymlinkAssetWhilePruningRegularOrphan() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let danglingAssetID = UUID()
        let regularOrphanID = UUID()

        _ = try writeTheme(StudioTheme(), for: liveProfileID)

        let missingTarget = rootDir.appendingPathComponent("missing-asset.png")
        let danglingAssetURL = assetsDir.appendingPathComponent("\(danglingAssetID.uuidString).png")
        try FileManager.default.createSymbolicLink(at: danglingAssetURL, withDestinationURL: missingTarget)
        let regularOrphanURL = try writeAsset(regularOrphanID)

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: decodeTheme(at:)
        )

        XCTAssertEqual(
            report,
            StudioAssetPruneReport(
                removedThemes: 0,
                removedAssetIDs: [regularOrphanID],
                abortedDueToUnreadableTheme: false
            )
        )
        XCTAssertTrue(pathExists(danglingAssetURL))
        XCTAssertFalse(pathExists(regularOrphanURL))
    }

    func testFailClosedWhenThemesDirOrLiveThemeIsFIFO_andSkipsFIFOAsset() throws {
        // 1. FIFO at themesDir must fail closed without hanging and leave assets intact.
        try ensureDirs(themes: false, assets: true)
        XCTAssertEqual(mkfifo(themesDir.path, 0o600), 0)
        let orphanAssetID = UUID()
        let orphanAssetURL = try writeAsset(orphanAssetID)

        let fifoDirReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [],
            loadTheme: decodeTheme(at:)
        )
        XCTAssertTrue(fifoDirReport.abortedDueToUnreadableTheme)
        XCTAssertEqual(fifoDirReport.removedThemes, 0)
        XCTAssertTrue(fifoDirReport.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(orphanAssetURL))

        // 2. FIFO as a live profile theme must fail closed without invoking loadTheme (no hang).
        try FileManager.default.removeItem(at: themesDir)
        try ensureDirs(themes: true, assets: false)
        let liveProfileID = UUID()
        let fifoThemeURL = themesDir.appendingPathComponent("\(liveProfileID.uuidString).json")
        XCTAssertEqual(mkfifo(fifoThemeURL.path, 0o600), 0)

        var loadThemeCalls = 0
        let fifoThemeReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: { url in
                loadThemeCalls += 1
                return try decodeTheme(at: url)
            }
        )
        XCTAssertTrue(fifoThemeReport.abortedDueToUnreadableTheme)
        XCTAssertTrue(fifoThemeReport.removedAssetIDs.isEmpty)
        XCTAssertEqual(loadThemeCalls, 0)
        XCTAssertTrue(pathExists(fifoThemeURL))
        XCTAssertTrue(pathExists(orphanAssetURL))

        // 3. FIFO as an asset PNG must be skipped safely while regular orphan PNG is removed.
        try FileManager.default.removeItem(at: fifoThemeURL)
        _ = try writeTheme(StudioTheme(), for: liveProfileID)
        let fifoAssetID = UUID()
        let fifoAssetURL = assetsDir.appendingPathComponent("\(fifoAssetID.uuidString).png")
        XCTAssertEqual(mkfifo(fifoAssetURL.path, 0o600), 0)

        let fifoAssetReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: decodeTheme(at:)
        )
        XCTAssertEqual(
            fifoAssetReport,
            StudioAssetPruneReport(
                removedThemes: 0,
                removedAssetIDs: [orphanAssetID],
                abortedDueToUnreadableTheme: false
            )
        )
        XCTAssertTrue(pathExists(fifoAssetURL))
        XCTAssertFalse(pathExists(orphanAssetURL))
    }

    func testFailClosedWhenThemesDirIsUnreadable() throws {
        try XCTSkipIf(geteuid() == 0, "chmod 000 does not block directory enumeration as root")
        try ensureDirs()

        let orphanAssetID = UUID()
        let orphanAssetURL = try writeAsset(orphanAssetID)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: themesDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: themesDir.path)
        }

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [],
            loadTheme: decodeTheme(at:)
        )

        XCTAssertTrue(report.abortedDueToUnreadableTheme)
        XCTAssertEqual(report.removedThemes, 0)
        XCTAssertTrue(report.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(orphanAssetURL))
    }

    func testAbortsAssetPruningAfterRemovingStaleThemeWhenLiveThemeFailsClosed() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let deletedProfileID = UUID()
        let orphanAssetID = UUID()

        let staleThemeURL = try writeTheme(StudioTheme(), for: deletedProfileID)
        let externalTheme = rootDir.appendingPathComponent("symlinked-live.json")
        try JSONEncoder().encode(StudioTheme()).write(to: externalTheme)
        let liveSymlinkURL = themesDir.appendingPathComponent("\(liveProfileID.uuidString).json")
        try FileManager.default.createSymbolicLink(at: liveSymlinkURL, withDestinationURL: externalTheme)
        let orphanAssetURL = try writeAsset(orphanAssetID)

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: decodeTheme(at:)
        )

        XCTAssertEqual(
            report,
            StudioAssetPruneReport(
                removedThemes: 1,
                removedAssetIDs: [],
                abortedDueToUnreadableTheme: true
            )
        )
        XCTAssertFalse(pathExists(staleThemeURL))
        XCTAssertTrue(pathExists(liveSymlinkURL))
        XCTAssertTrue(pathExists(orphanAssetURL))
    }

    func testPreservesUFHiddenLiveThemeAndItsAssetsWhilePruningUFHiddenOrphanAsset() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let liveAssetID = UUID()
        let hiddenOrphanID = UUID()

        var liveTheme = StudioTheme()
        liveTheme.backdrop = .image
        liveTheme.picture = liveAssetID
        let liveThemeURL = try writeTheme(liveTheme, for: liveProfileID)
        let liveAssetURL = try writeAsset(liveAssetID)
        let hiddenOrphanURL = try writeAsset(hiddenOrphanID)

        // Flag both the live theme and an orphan PNG with UF_HIDDEN (Finder hidden bit).
        XCTAssertEqual(chflags(liveThemeURL.path, UInt32(UF_HIDDEN)), 0)
        XCTAssertEqual(chflags(hiddenOrphanURL.path, UInt32(UF_HIDDEN)), 0)
        defer {
            _ = chflags(liveThemeURL.path, 0)
            _ = chflags(hiddenOrphanURL.path, 0)
        }

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: decodeTheme(at:)
        )

        XCTAssertEqual(
            report,
            StudioAssetPruneReport(
                removedThemes: 0,
                removedAssetIDs: [hiddenOrphanID],
                abortedDueToUnreadableTheme: false
            )
        )
        XCTAssertTrue(pathExists(liveThemeURL))
        XCTAssertTrue(pathExists(liveAssetURL))
        XCTAssertFalse(pathExists(hiddenOrphanURL))
    }

    func testFailClosedWhenUFHiddenLiveThemeIsCorrupt() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let orphanAssetID = UUID()
        let corruptThemeURL = themesDir.appendingPathComponent("\(liveProfileID.uuidString).json")
        try Data("{corrupt".utf8).write(to: corruptThemeURL)
        XCTAssertEqual(chflags(corruptThemeURL.path, UInt32(UF_HIDDEN)), 0)
        defer { _ = chflags(corruptThemeURL.path, 0) }

        let orphanAssetURL = try writeAsset(orphanAssetID)

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: decodeTheme(at:)
        )

        XCTAssertTrue(report.abortedDueToUnreadableTheme)
        XCTAssertTrue(report.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(orphanAssetURL))
    }

    func testSymlinkSwapOfAssetsDirDuringPruneNeverDeletesExternalFiles() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let orphanAssetID = UUID()

        _ = try writeTheme(StudioTheme(), for: liveProfileID)
        let originalOrphanURL = try writeAsset(orphanAssetID)

        let externalDir = rootDir.appendingPathComponent("external-assets-swap", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        let externalFile = externalDir.appendingPathComponent("\(orphanAssetID.uuidString).png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: externalFile)

        let relocatedAssetsDir = rootDir.appendingPathComponent("relocated-assets", isDirectory: true)

        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            loadTheme: { url in
                // Simulate a TOCTOU swap: replace assetsDir with a symlink to externalDir mid-prune.
                try FileManager.default.moveItem(at: self.assetsDir, to: relocatedAssetsDir)
                try FileManager.default.createSymbolicLink(at: self.assetsDir, withDestinationURL: externalDir)
                return try self.decodeTheme(at: url)
            }
        )

        XCTAssertEqual(
            report,
            StudioAssetPruneReport(
                removedThemes: 0,
                removedAssetIDs: [orphanAssetID],
                abortedDueToUnreadableTheme: false
            )
        )
        // The external target must remain completely untouched; only the originally opened dir's orphan was unlinked.
        XCTAssertTrue(pathExists(externalFile))
        XCTAssertFalse(pathExists(relocatedAssetsDir.appendingPathComponent(originalOrphanURL.lastPathComponent)))
    }

    func testDescriptorBoundDecodePrunesOrphansAndFailsClosedOnOversizedTheme() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let liveAssetID = UUID()
        let orphanAssetID = UUID()

        var liveTheme = StudioTheme()
        liveTheme.picture = liveAssetID
        let savedEnvelope = try StudioThemePackage.encodeSavedTheme(liveTheme)
        let themeURL = themesDir.appendingPathComponent("\(liveProfileID.uuidString).json")
        try savedEnvelope.write(to: themeURL, options: [.atomic])
        let liveAssetURL = try writeAsset(liveAssetID)
        let orphanAssetURL = try writeAsset(orphanAssetID)

        // When maxThemeBytes is smaller than the live theme file, openat+fstat fails closed.
        let aborted = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            maxThemeBytes: 8
        )
        XCTAssertTrue(aborted.abortedDueToUnreadableTheme)
        XCTAssertTrue(aborted.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(liveAssetURL))
        XCTAssertTrue(pathExists(orphanAssetURL))

        // With default maxThemeBytes, descriptor-bound decode preserves live assets and prunes orphans.
        let cleaned = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID]
        )
        XCTAssertEqual(
            cleaned,
            StudioAssetPruneReport(
                removedThemes: 0,
                removedAssetIDs: [orphanAssetID],
                abortedDueToUnreadableTheme: false
            )
        )
        XCTAssertTrue(pathExists(liveAssetURL))
        XCTAssertFalse(pathExists(orphanAssetURL))
    }

    // MARK: - writePrivateAtomic & ensurePrivateDirectory

    private func posixMode(at url: URL) throws -> mode_t {
        var st = stat()
        guard Darwin.lstat(url.path, &st) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return st.st_mode & 0o777
    }

    func testWritePrivateAtomicCreates0700DirAnd0600FileWithExactBytes() throws {
        let nestedDir = rootDir.appendingPathComponent("Studio/themes", isDirectory: true)
        let payload = Data("{\"version\":1,\"shape\":\"petal\"}\n".utf8)
        let filename = "\(UUID().uuidString).json"

        try StudioAssetCleaner.writePrivateAtomic(payload, filename: filename, in: nestedDir)

        let fileURL = nestedDir.appendingPathComponent(filename)
        XCTAssertEqual(try posixMode(at: nestedDir), 0o700)
        XCTAssertEqual(try posixMode(at: fileURL), 0o600)
        XCTAssertEqual(try Data(contentsOf: fileURL), payload)

        // Empty payload is also supported cleanly with 0600 permissions.
        let emptyName = "empty.bin"
        try StudioAssetCleaner.writePrivateAtomic(Data(), filename: emptyName, in: nestedDir)
        let emptyURL = nestedDir.appendingPathComponent(emptyName)
        XCTAssertEqual(try posixMode(at: emptyURL), 0o600)
        XCTAssertEqual(try Data(contentsOf: emptyURL), Data())

        // ensurePrivateDirectory tightens an existing looser directory to 0700.
        let looseDir = rootDir.appendingPathComponent("loose-root", isDirectory: true)
        try FileManager.default.createDirectory(at: looseDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: looseDir.path)
        XCTAssertEqual(try posixMode(at: looseDir), 0o755)
        try StudioAssetCleaner.ensurePrivateDirectory(looseDir)
        XCTAssertEqual(try posixMode(at: looseDir), 0o700)
    }

    func testWritePrivateAtomicOverwritesExistingRegularFileWithoutTmpLeftovers() throws {
        try ensureDirs(themes: true, assets: false)
        // Start with loose permissions on existing directory & file; writePrivateAtomic tightens both.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: themesDir.path)
        let filename = "profile.json"
        let fileURL = themesDir.appendingPathComponent(filename)
        try Data("old-contents-longer-payload".utf8).write(to: fileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fileURL.path)

        let updated = Data("new-payload".utf8)
        try StudioAssetCleaner.writePrivateAtomic(updated, filename: filename, in: themesDir)

        XCTAssertEqual(try posixMode(at: themesDir), 0o700)
        XCTAssertEqual(try posixMode(at: fileURL), 0o600)
        XCTAssertEqual(try Data(contentsOf: fileURL), updated)

        let entries = try FileManager.default.contentsOfDirectory(atPath: themesDir.path)
        XCTAssertEqual(entries, [filename])
        XCTAssertFalse(entries.contains { $0.hasSuffix(".tmp") })
    }

    func testWritePrivateAtomicRejectsExistingSymlinkWithoutOverwritingTarget() throws {
        try ensureDirs(themes: true, assets: false)

        let externalTarget = rootDir.appendingPathComponent("secret.txt")
        let originalTargetBytes = Data("untouched-secret".utf8)
        try originalTargetBytes.write(to: externalTarget)

        let linkName = "profile.json"
        let linkURL = themesDir.appendingPathComponent(linkName)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: externalTarget)

        XCTAssertThrowsError(
            try StudioAssetCleaner.writePrivateAtomic(Data("overwrite".utf8), filename: linkName, in: themesDir)
        ) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .ELOOP)
        }

        // Target file is completely untouched and no temp files remain.
        XCTAssertEqual(try Data(contentsOf: externalTarget), originalTargetBytes)
        let entries = try FileManager.default.contentsOfDirectory(atPath: themesDir.path)
        XCTAssertEqual(entries, [linkName])

        // Dangling symlink destination is also rejected cleanly.
        let danglingName = "dangling.json"
        let danglingURL = themesDir.appendingPathComponent(danglingName)
        let missingTarget = rootDir.appendingPathComponent("missing.txt")
        try FileManager.default.createSymbolicLink(at: danglingURL, withDestinationURL: missingTarget)

        XCTAssertThrowsError(
            try StudioAssetCleaner.writePrivateAtomic(Data("overwrite".utf8), filename: danglingName, in: themesDir)
        ) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .ELOOP)
        }
        XCTAssertFalse(pathExists(missingTarget))
    }

    func testWritePrivateAtomicRejectsSymlinkedDirectory() throws {
        let externalDir = rootDir.appendingPathComponent("external-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: externalDir.path)

        let symlinkDir = rootDir.appendingPathComponent("symlink-themes", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: externalDir)

        XCTAssertThrowsError(
            try StudioAssetCleaner.writePrivateAtomic(Data("payload".utf8), filename: "theme.json", in: symlinkDir)
        ) { error in
            let code = (error as? POSIXError)?.code
            XCTAssertTrue(code == .ELOOP || code == .ENOTDIR, "Expected ELOOP or ENOTDIR, got \(String(describing: code))")
        }

        XCTAssertThrowsError(
            try StudioAssetCleaner.ensurePrivateDirectory(symlinkDir)
        ) { error in
            let code = (error as? POSIXError)?.code
            XCTAssertTrue(code == .ELOOP || code == .ENOTDIR, "Expected ELOOP or ENOTDIR, got \(String(describing: code))")
        }

        // External directory remained untouched (no files created, permissions unchanged).
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: externalDir.path).isEmpty)
        XCTAssertEqual(try posixMode(at: externalDir), 0o755)

        // Dangling symlinked directory is also rejected without creating its target.
        let missingTarget = rootDir.appendingPathComponent("nonexistent-target", isDirectory: true)
        let danglingDir = rootDir.appendingPathComponent("dangling-themes", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: danglingDir, withDestinationURL: missingTarget)
        XCTAssertThrowsError(
            try StudioAssetCleaner.writePrivateAtomic(Data("payload".utf8), filename: "theme.json", in: danglingDir)
        ) { error in
            let code = (error as? POSIXError)?.code
            XCTAssertTrue(code == .ELOOP || code == .ENOTDIR, "Expected ELOOP or ENOTDIR, got \(String(describing: code))")
        }
        XCTAssertFalse(pathExists(missingTarget))
    }

    func testWritePrivateAtomicRejectsInvalidFilenames() throws {
        try ensureDirs(themes: true, assets: false)
        let invalidNames = ["", ".", "..", "a/b", "/abs.json", "nested/file.json", "bad\0name"]

        for name in invalidNames {
            XCTAssertThrowsError(
                try StudioAssetCleaner.writePrivateAtomic(Data("x".utf8), filename: name, in: themesDir),
                "Expected invalid filename \(name.debugDescription) to throw"
            ) { error in
                XCTAssertEqual((error as? POSIXError)?.code, .EINVAL)
            }
        }

        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: themesDir.path).isEmpty)
    }

    // MARK: - Trailing-slash directory symlinks, readPrivateRegularFile & removePrivateRegularFile

    func testPruneAbortsSafelyWhenSymlinkedDirsHaveTrailingSlash() throws {
        try ensureDirs(themes: false, assets: true)

        let externalThemes = rootDir.appendingPathComponent("external-themes-slash", isDirectory: true)
        try FileManager.default.createDirectory(at: externalThemes, withIntermediateDirectories: true)
        let externalThemeFile = externalThemes.appendingPathComponent("\(UUID().uuidString).json")
        try StudioThemePackage.encodeSavedTheme(StudioTheme()).write(to: externalThemeFile)

        let externalAssets = rootDir.appendingPathComponent("external-assets-slash", isDirectory: true)
        try FileManager.default.createDirectory(at: externalAssets, withIntermediateDirectories: true)
        let externalAssetFile = externalAssets.appendingPathComponent("\(UUID().uuidString).png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: externalAssetFile)

        let realAssetFile = try writeAsset(UUID())

        let symlinkThemesBase = rootDir.appendingPathComponent("symlink-themes-slash")
        try FileManager.default.createSymbolicLink(at: symlinkThemesBase, withDestinationURL: externalThemes)
        let symlinkThemesSlash = URL(fileURLWithPath: symlinkThemesBase.path + "/", isDirectory: true)

        let symlinkAssetsBase = rootDir.appendingPathComponent("symlink-assets-slash")
        try FileManager.default.createSymbolicLink(at: symlinkAssetsBase, withDestinationURL: externalAssets)
        let symlinkAssetsSlash = URL(fileURLWithPath: symlinkAssetsBase.path + "/", isDirectory: true)

        // 1. Symlinked themesDir with trailing slash + real assetsDir -> aborts safely, deletes nothing.
        let themesSymlinkReport = StudioAssetCleaner.prune(
            themesDir: symlinkThemesSlash,
            assetsDir: assetsDir,
            activeProfileIDs: []
        )
        XCTAssertTrue(themesSymlinkReport.abortedDueToUnreadableTheme)
        XCTAssertEqual(themesSymlinkReport.removedThemes, 0)
        XCTAssertTrue(themesSymlinkReport.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(externalThemeFile))
        XCTAssertTrue(pathExists(realAssetFile))

        // 2. Both themesDir and assetsDir as trailing-slash symlinks -> aborts safely, deletes nothing.
        let bothSymlinkReport = StudioAssetCleaner.prune(
            themesDir: symlinkThemesSlash,
            assetsDir: symlinkAssetsSlash,
            activeProfileIDs: []
        )
        XCTAssertTrue(bothSymlinkReport.abortedDueToUnreadableTheme)
        XCTAssertEqual(bothSymlinkReport.removedThemes, 0)
        XCTAssertTrue(bothSymlinkReport.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(externalThemeFile))
        XCTAssertTrue(pathExists(externalAssetFile))

        // 3. Real themesDir + trailing-slash symlinked assetsDir -> deletes nothing in external assets.
        try ensureDirs(themes: true, assets: false)
        let assetsSymlinkReport = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: symlinkAssetsSlash,
            activeProfileIDs: []
        )
        XCTAssertTrue(assetsSymlinkReport.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(externalAssetFile))
    }

    func testReadPrivateRegularFileEnforcesNoFollowRegularAndSizeBounds() throws {
        try ensureDirs(themes: true, assets: false)

        let payload = Data("{\"version\":1}".utf8)
        let validName = "valid.json"
        let validURL = themesDir.appendingPathComponent(validName)
        try payload.write(to: validURL)

        // Valid regular file (exact size and larger bound).
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: validName, in: themesDir, maxBytes: payload.count),
            .data(payload)
        )
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: validName, in: themesDir, maxBytes: payload.count + 64),
            .data(payload)
        )

        // Empty file with maxBytes == 0 succeeds; non-empty file or negative maxBytes rejected.
        let emptyName = "empty.json"
        try Data().write(to: themesDir.appendingPathComponent(emptyName))
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: emptyName, in: themesDir, maxBytes: 0),
            .data(Data())
        )
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: validName, in: themesDir, maxBytes: payload.count - 1),
            .rejected
        )
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: validName, in: themesDir, maxBytes: -1),
            .rejected
        )

        // Missing file or missing directory -> .missing.
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: "missing.json", in: themesDir, maxBytes: 1024),
            .missing
        )
        let missingDir = rootDir.appendingPathComponent("does-not-exist", isDirectory: true)
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: validName, in: missingDir, maxBytes: 1024),
            .missing
        )

        // Invalid single-component filenames -> .rejected.
        for badName in ["", ".", "..", "a/b", "/abs.json", "../valid.json", "bad\0name"] {
            XCTAssertEqual(
                StudioAssetCleaner.readPrivateRegularFile(named: badName, in: themesDir, maxBytes: 1024),
                .rejected,
                "Expected invalid filename \(badName.debugDescription) to be rejected"
            )
        }

        // Symlinked parent directory (including trailing slash) -> .rejected.
        let symlinkDirBase = rootDir.appendingPathComponent("symlink-parent")
        try FileManager.default.createSymbolicLink(at: symlinkDirBase, withDestinationURL: themesDir)
        let symlinkDirSlash = URL(fileURLWithPath: symlinkDirBase.path + "/", isDirectory: true)
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: validName, in: symlinkDirBase, maxBytes: 1024),
            .rejected
        )
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: validName, in: symlinkDirSlash, maxBytes: 1024),
            .rejected
        )

        // Symlink leaf (valid target and dangling) -> .rejected.
        let symlinkLeaf = themesDir.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: symlinkLeaf, withDestinationURL: validURL)
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: "link.json", in: themesDir, maxBytes: 1024),
            .rejected
        )
        let danglingLeaf = themesDir.appendingPathComponent("dangling.json")
        try FileManager.default.createSymbolicLink(
            at: danglingLeaf,
            withDestinationURL: rootDir.appendingPathComponent("nonexistent.json")
        )
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: "dangling.json", in: themesDir, maxBytes: 1024),
            .rejected
        )

        // Directory leaf & FIFO leaf -> .rejected.
        let subdirLeaf = themesDir.appendingPathComponent("subdir.json", isDirectory: true)
        try FileManager.default.createDirectory(at: subdirLeaf, withIntermediateDirectories: true)
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: "subdir.json", in: themesDir, maxBytes: 1024),
            .rejected
        )
        let fifoLeaf = themesDir.appendingPathComponent("pipe.json")
        XCTAssertEqual(Darwin.mkfifo(fifoLeaf.path, 0o600), 0)
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: "pipe.json", in: themesDir, maxBytes: 1024),
            .rejected
        )
    }

    func testRemovePrivateRegularFileRefusesSymlinkedParentAndSymlinkLeaf() throws {
        try ensureDirs(themes: false, assets: true)

        let regularName = "regular.png"
        let regularURL = assetsDir.appendingPathComponent(regularName)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: regularURL)

        // Removes regular file inside real directory.
        XCTAssertTrue(StudioAssetCleaner.removePrivateRegularFile(named: regularName, in: assetsDir))
        XCTAssertFalse(pathExists(regularURL))
        // Second removal returns false (missing).
        XCTAssertFalse(StudioAssetCleaner.removePrivateRegularFile(named: regularName, in: assetsDir))

        // Invalid filenames return false.
        for badName in ["", ".", "..", "a/b", "bad\0name"] {
            XCTAssertFalse(StudioAssetCleaner.removePrivateRegularFile(named: badName, in: assetsDir))
        }

        // Refuses symlinked parent directory (leaving external target untouched).
        let externalDir = rootDir.appendingPathComponent("external-remove-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        let externalFile = externalDir.appendingPathComponent("keep.png")
        try Data([1, 2, 3]).write(to: externalFile)

        let symlinkParentBase = rootDir.appendingPathComponent("symlink-remove-parent")
        try FileManager.default.createSymbolicLink(at: symlinkParentBase, withDestinationURL: externalDir)
        let symlinkParentSlash = URL(fileURLWithPath: symlinkParentBase.path + "/", isDirectory: true)

        XCTAssertFalse(StudioAssetCleaner.removePrivateRegularFile(named: "keep.png", in: symlinkParentBase))
        XCTAssertFalse(StudioAssetCleaner.removePrivateRegularFile(named: "keep.png", in: symlinkParentSlash))
        XCTAssertTrue(pathExists(externalFile))

        // Refuses symlink leaf (leaving both symlink and target untouched).
        let symlinkLeaf = assetsDir.appendingPathComponent("leaf-link.png")
        try FileManager.default.createSymbolicLink(at: symlinkLeaf, withDestinationURL: externalFile)
        XCTAssertFalse(StudioAssetCleaner.removePrivateRegularFile(named: "leaf-link.png", in: assetsDir))
        XCTAssertTrue(pathExists(symlinkLeaf))
        XCTAssertTrue(pathExists(externalFile))
    }

    func testOpenOrCreatePrivateDirectoryHardening_rejectsNonFileURLsNulBytesAndDotSymlinks() throws {
        // 1. Non-file URL is rejected with EINVAL.
        let remoteURL = try XCTUnwrap(URL(string: "https://example.com/studio/themes"))
        XCTAssertThrowsError(try StudioAssetCleaner.ensurePrivateDirectory(remoteURL)) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .EINVAL)
        }
        XCTAssertThrowsError(
            try StudioAssetCleaner.writePrivateAtomic(Data("x".utf8), filename: "theme.json", in: remoteURL)
        ) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .EINVAL)
        }

        // 2. NUL-byte directory path (raw or percent-encoded) and empty file:// URL are rejected with EINVAL.
        let nulDir = URL(fileURLWithPath: rootDir.path + "/bad\0dir", isDirectory: true)
        let percentNulDir = try XCTUnwrap(URL(string: "file://\(rootDir.path)/bad%00dir"))
        let emptyFileURL = try XCTUnwrap(URL(string: "file://"))
        for badDir in [nulDir, percentNulDir, emptyFileURL] {
            XCTAssertThrowsError(try StudioAssetCleaner.ensurePrivateDirectory(badDir)) { error in
                XCTAssertEqual((error as? POSIXError)?.code, .EINVAL)
            }
            XCTAssertThrowsError(
                try StudioAssetCleaner.writePrivateAtomic(Data("x".utf8), filename: "theme.json", in: badDir)
            ) { error in
                XCTAssertEqual((error as? POSIXError)?.code, .EINVAL)
            }
        }

        // 3. Symlinked directory with trailing "/." is normalized before O_NOFOLLOW and rejected.
        let externalDir = rootDir.appendingPathComponent("external-dot-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: externalDir.path)

        let symlinkDir = rootDir.appendingPathComponent("symlink-dot-dir")
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: externalDir)
        let symlinkWithDot = URL(fileURLWithPath: symlinkDir.path + "/.", isDirectory: true)

        XCTAssertThrowsError(try StudioAssetCleaner.ensurePrivateDirectory(symlinkWithDot)) { error in
            let code = (error as? POSIXError)?.code
            XCTAssertTrue(code == .ELOOP || code == .ENOTDIR, "Expected ELOOP or ENOTDIR, got \(String(describing: code))")
        }
        XCTAssertThrowsError(
            try StudioAssetCleaner.writePrivateAtomic(Data("payload".utf8), filename: "theme.json", in: symlinkWithDot)
        ) { error in
            let code = (error as? POSIXError)?.code
            XCTAssertTrue(code == .ELOOP || code == .ENOTDIR, "Expected ELOOP or ENOTDIR, got \(String(describing: code))")
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: externalDir.path).isEmpty)
        XCTAssertEqual(try posixMode(at: externalDir), 0o755)

        // 4. Real directory with trailing "/." normalizes cleanly and creates 0700 dir / 0600 file.
        let realTarget = rootDir.appendingPathComponent("normalized-real-dir", isDirectory: true)
        let realWithDot = URL(fileURLWithPath: realTarget.path + "/.", isDirectory: true)
        let payload = Data("{\"ok\":true}".utf8)
        try StudioAssetCleaner.writePrivateAtomic(payload, filename: "theme.json", in: realWithDot)
        let writtenURL = realTarget.appendingPathComponent("theme.json")
        XCTAssertEqual(try posixMode(at: realTarget), 0o700)
        XCTAssertEqual(try posixMode(at: writtenURL), 0o600)
        XCTAssertEqual(try Data(contentsOf: writtenURL), payload)
    }

    func testPruneDescriptorReadBounds_supportsMaxIntAndExactLimit() throws {
        try ensureDirs()

        let liveProfileID = UUID()
        let liveAssetID = UUID()
        let exactOrphanID = UUID()
        let maxIntOrphanID = UUID()

        var liveTheme = StudioTheme()
        liveTheme.picture = liveAssetID
        let savedEnvelope = try StudioThemePackage.encodeSavedTheme(liveTheme)
        let themeURL = themesDir.appendingPathComponent("\(liveProfileID.uuidString).json")
        try savedEnvelope.write(to: themeURL, options: [.atomic])
        let liveAssetURL = try writeAsset(liveAssetID)
        let exactOrphanURL = try writeAsset(exactOrphanID)

        // 1. One byte below exact file size fails closed without pruning anything.
        let belowLimit = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            maxThemeBytes: savedEnvelope.count - 1
        )
        XCTAssertTrue(belowLimit.abortedDueToUnreadableTheme)
        XCTAssertTrue(belowLimit.removedAssetIDs.isEmpty)
        XCTAssertTrue(pathExists(liveAssetURL))
        XCTAssertTrue(pathExists(exactOrphanURL))

        // 2. Exact byte limit succeeds without failing closed.
        let atExactLimit = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            maxThemeBytes: savedEnvelope.count
        )
        XCTAssertEqual(
            atExactLimit,
            StudioAssetPruneReport(
                removedThemes: 0,
                removedAssetIDs: [exactOrphanID],
                abortedDueToUnreadableTheme: false
            )
        )
        XCTAssertTrue(pathExists(liveAssetURL))
        XCTAssertFalse(pathExists(exactOrphanURL))

        // 3. maxThemeBytes == Int.max succeeds cleanly without arithmetic overflow.
        let maxIntOrphanURL = try writeAsset(maxIntOrphanID)
        let atIntMax = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: [liveProfileID],
            maxThemeBytes: Int.max
        )
        XCTAssertEqual(
            atIntMax,
            StudioAssetPruneReport(
                removedThemes: 0,
                removedAssetIDs: [maxIntOrphanID],
                abortedDueToUnreadableTheme: false
            )
        )
        XCTAssertTrue(pathExists(liveAssetURL))
        XCTAssertFalse(pathExists(maxIntOrphanURL))
    }

    // MARK: - privateRegularFileExists

    func testPrivateRegularFileExistsValidatesRegularitySizeBoundsSymlinksAndFilenames() throws {
        try ensureDirs(themes: false, assets: true)

        let payload = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let validName = "\(UUID().uuidString).png"
        let validURL = assetsDir.appendingPathComponent(validName)
        try payload.write(to: validURL)

        // 1. Valid regular file within default, exact, and Int.max bounds.
        XCTAssertTrue(
            StudioAssetCleaner.privateRegularFileExists(named: validName, in: assetsDir)
        )
        XCTAssertTrue(
            StudioAssetCleaner.privateRegularFileExists(
                named: validName,
                in: assetsDir,
                minBytes: payload.count,
                maxBytes: payload.count
            )
        )
        XCTAssertTrue(
            StudioAssetCleaner.privateRegularFileExists(
                named: validName,
                in: assetsDir,
                minBytes: 1,
                maxBytes: Int.max
            )
        )

        // 2. Missing file and missing directory.
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(named: "missing.png", in: assetsDir)
        )
        let missingDir = rootDir.appendingPathComponent("missing-assets-dir", isDirectory: true)
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(named: validName, in: missingDir)
        )

        // 3. 0-byte file rejected by default minBytes == 1, accepted when minBytes == 0.
        let emptyName = "empty.png"
        try Data().write(to: assetsDir.appendingPathComponent(emptyName))
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(named: emptyName, in: assetsDir)
        )
        XCTAssertTrue(
            StudioAssetCleaner.privateRegularFileExists(
                named: emptyName,
                in: assetsDir,
                minBytes: 0,
                maxBytes: 1024
            )
        )

        // 4. Oversized (> maxBytes) and undersized (< minBytes) files and invalid bounds.
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(
                named: validName,
                in: assetsDir,
                minBytes: 1,
                maxBytes: payload.count - 1
            )
        )
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(
                named: validName,
                in: assetsDir,
                minBytes: payload.count + 1,
                maxBytes: payload.count + 64
            )
        )
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(
                named: validName,
                in: assetsDir,
                minBytes: -1,
                maxBytes: 1024
            )
        )
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(
                named: validName,
                in: assetsDir,
                minBytes: 16,
                maxBytes: 8
            )
        )

        // 5. Leaf symlink to valid regular file (and dangling leaf symlink) rejected.
        let symlinkLeafName = "leaf-link.png"
        let symlinkLeafURL = assetsDir.appendingPathComponent(symlinkLeafName)
        try FileManager.default.createSymbolicLink(at: symlinkLeafURL, withDestinationURL: validURL)
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(named: symlinkLeafName, in: assetsDir)
        )

        let danglingLeafName = "dangling-link.png"
        let danglingLeafURL = assetsDir.appendingPathComponent(danglingLeafName)
        try FileManager.default.createSymbolicLink(
            at: danglingLeafURL,
            withDestinationURL: rootDir.appendingPathComponent("nonexistent.png")
        )
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(named: danglingLeafName, in: assetsDir)
        )

        // 6. Symlinked parent directory (bare, trailing "/", trailing "/.") rejected.
        let symlinkParentBase = rootDir.appendingPathComponent("symlink-assets-exists")
        try FileManager.default.createSymbolicLink(at: symlinkParentBase, withDestinationURL: assetsDir)
        let symlinkParentSlash = URL(fileURLWithPath: symlinkParentBase.path + "/", isDirectory: true)
        let symlinkParentDot = URL(fileURLWithPath: symlinkParentBase.path + "/.", isDirectory: true)
        for badDir in [symlinkParentBase, symlinkParentSlash, symlinkParentDot] {
            XCTAssertFalse(
                StudioAssetCleaner.privateRegularFileExists(named: validName, in: badDir),
                "Expected symlinked directory \(badDir.path) to be rejected"
            )
        }

        // 7. Subdirectory and FIFO with matching names rejected.
        let subdirName = "subdir.png"
        try FileManager.default.createDirectory(
            at: assetsDir.appendingPathComponent(subdirName, isDirectory: true),
            withIntermediateDirectories: true
        )
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(named: subdirName, in: assetsDir)
        )

        let fifoName = "pipe.png"
        XCTAssertEqual(Darwin.mkfifo(assetsDir.appendingPathComponent(fifoName).path, 0o600), 0)
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(named: fifoName, in: assetsDir)
        )

        // 8. Invalid filenames rejected.
        for badName in ["", ".", "..", "a/b", "/abs.png", "../\(validName)", "a\0b"] {
            XCTAssertFalse(
                StudioAssetCleaner.privateRegularFileExists(named: badName, in: assetsDir),
                "Expected invalid filename \(badName.debugDescription) to be rejected"
            )
        }

        // 9. Non-file URL and NUL-byte directory URL rejected.
        let remoteURL = try XCTUnwrap(URL(string: "https://example.com/assets"))
        let nulDir = URL(fileURLWithPath: rootDir.path + "/bad\0dir", isDirectory: true)
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(named: validName, in: remoteURL)
        )
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(named: validName, in: nulDir)
        )
    }

    // MARK: - Batch 283 / Wave-127: Atomic errno capture across withCString & POSIX boundaries

    func testAtomicErrnoCapture_longPathMissingReturnsMissingAndCreatesPrivateDirectory() throws {
        try ensureDirs(themes: true, assets: false)

        // 1. Long (> 64 B) missing directory path must report .missing via openDirectoryNoFollow.
        let longMissingDir = rootDir.appendingPathComponent(
            "long-missing-directory-" + String(repeating: "a", count: 72),
            isDirectory: true
        )
        XCTAssertGreaterThan(longMissingDir.path.utf8.count, 64)
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: "theme.json", in: longMissingDir, maxBytes: 1024),
            .missing
        )

        // 2. Long (> 64 B) missing filename inside existing directory must report .missing via openat.
        let longMissingFilename = "long-missing-theme-" + String(repeating: "b", count: 72) + ".json"
        XCTAssertGreaterThan(longMissingFilename.utf8.count, 64)
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: longMissingFilename, in: themesDir, maxBytes: 1024),
            .missing
        )

        // 3. First-time private directory creation on a long nested path creates 0700 directory.
        let longFreshDir = rootDir.appendingPathComponent(
            "fresh-private-" + String(repeating: "c", count: 64) + "/nested-" + String(repeating: "d", count: 40),
            isDirectory: true
        )
        try StudioAssetCleaner.ensurePrivateDirectory(longFreshDir)
        XCTAssertEqual(try posixMode(at: longFreshDir), 0o700)

        // 4. First-time atomic write + atomic overwrite with long (> 64 B) directory & filename.
        let longWriteDir = rootDir.appendingPathComponent(
            "atomic-write-dir-" + String(repeating: "e", count: 72),
            isDirectory: true
        )
        let longFileName = "atomic-theme-" + String(repeating: "f", count: 72) + ".json"
        XCTAssertGreaterThan(longFileName.utf8.count, 64)

        let firstPayload = Data("{\"step\":1,\"note\":\"initial\"}\n".utf8)
        try StudioAssetCleaner.writePrivateAtomic(firstPayload, filename: longFileName, in: longWriteDir)

        let writtenURL = longWriteDir.appendingPathComponent(longFileName)
        XCTAssertEqual(try posixMode(at: longWriteDir), 0o700)
        XCTAssertEqual(try posixMode(at: writtenURL), 0o600)
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: longFileName, in: longWriteDir, maxBytes: 1024),
            .data(firstPayload)
        )

        let updatedPayload = Data("{\"step\":2,\"note\":\"replaced-atomically\"}\n".utf8)
        try StudioAssetCleaner.writePrivateAtomic(updatedPayload, filename: longFileName, in: longWriteDir)
        XCTAssertEqual(try posixMode(at: writtenURL), 0o600)
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(named: longFileName, in: longWriteDir, maxBytes: 1024),
            .data(updatedPayload)
        )

        let entries = try FileManager.default.contentsOfDirectory(atPath: longWriteDir.path)
        XCTAssertEqual(entries, [longFileName])
    }

    func testWritePrivateAtomicRejectsNonRegularDestinationsWithExactPOSIXErrorCodes() throws {
        try ensureDirs(themes: true, assets: false)

        // 1. Existing directory at destination -> EISDIR, directory contents intact, no .tmp leftovers.
        let dirDestName = "dir-dest-" + String(repeating: "g", count: 64) + ".json"
        let dirDestURL = themesDir.appendingPathComponent(dirDestName, isDirectory: true)
        try FileManager.default.createDirectory(at: dirDestURL, withIntermediateDirectories: true)
        let sentinelURL = dirDestURL.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: sentinelURL)

        XCTAssertThrowsError(
            try StudioAssetCleaner.writePrivateAtomic(Data("x".utf8), filename: dirDestName, in: themesDir)
        ) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .EISDIR)
        }
        XCTAssertTrue(pathExists(sentinelURL))

        // 2. Existing FIFO at destination -> EPERM, FIFO intact, no .tmp leftovers.
        let fifoDestName = "fifo-dest-" + String(repeating: "h", count: 64) + ".json"
        let fifoDestURL = themesDir.appendingPathComponent(fifoDestName)
        XCTAssertEqual(Darwin.mkfifo(fifoDestURL.path, 0o600), 0)

        XCTAssertThrowsError(
            try StudioAssetCleaner.writePrivateAtomic(Data("x".utf8), filename: fifoDestName, in: themesDir)
        ) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .EPERM)
        }
        XCTAssertTrue(pathExists(fifoDestURL))

        // 3. Existing symlink at long filename -> ELOOP, target untouched.
        let externalTarget = rootDir.appendingPathComponent("long-symlink-target.json")
        let originalTarget = Data("secret-target".utf8)
        try originalTarget.write(to: externalTarget)
        let longLinkName = "link-dest-" + String(repeating: "i", count: 64) + ".json"
        let longLinkURL = themesDir.appendingPathComponent(longLinkName)
        try FileManager.default.createSymbolicLink(at: longLinkURL, withDestinationURL: externalTarget)

        XCTAssertThrowsError(
            try StudioAssetCleaner.writePrivateAtomic(Data("x".utf8), filename: longLinkName, in: themesDir)
        ) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .ELOOP)
        }
        XCTAssertEqual(try Data(contentsOf: externalTarget), originalTarget)

        // No temporary files remain after rejected writes.
        let themeEntries = try FileManager.default.contentsOfDirectory(atPath: themesDir.path)
        XCTAssertFalse(themeEntries.contains { $0.hasSuffix(".tmp") })

        // 4. Existing regular file at long (> 64 B) directory path -> ENOTDIR (preserves exact errno).
        let fileAsDir = rootDir.appendingPathComponent("not-a-directory-" + String(repeating: "j", count: 72))
        let sentinelFileData = Data("REGULAR_FILE_SENTINEL".utf8)
        try sentinelFileData.write(to: fileAsDir)

        XCTAssertThrowsError(try StudioAssetCleaner.ensurePrivateDirectory(fileAsDir)) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .ENOTDIR)
        }
        XCTAssertThrowsError(
            try StudioAssetCleaner.writePrivateAtomic(Data("x".utf8), filename: "theme.json", in: fileAsDir)
        ) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .ENOTDIR)
        }
        XCTAssertEqual(try Data(contentsOf: fileAsDir), sentinelFileData)
    }

    // MARK: - Batch 289 / Wave-130: Full private lifecycle & descriptor-bound prune regression

    func testPrivateFileLifecycleAndDescriptorBoundPruneWithEINTRWrappedPOSIXPaths() throws {
        let storageDir = rootDir.appendingPathComponent("eintr-lifecycle", isDirectory: true)
        let privateThemes = storageDir.appendingPathComponent("themes", isDirectory: true)
        let privateAssets = storageDir.appendingPathComponent("assets", isDirectory: true)

        try StudioAssetCleaner.ensurePrivateDirectory(privateThemes)
        try StudioAssetCleaner.ensurePrivateDirectory(privateAssets)
        XCTAssertEqual(try posixMode(at: privateThemes), 0o700)
        XCTAssertEqual(try posixMode(at: privateAssets), 0o700)

        let liveProfileID = UUID()
        let staleProfileID = UUID()
        let keptAssetID = UUID()
        let orphanAssetID = UUID()

        var liveTheme = StudioTheme()
        liveTheme.backdrop = .image
        liveTheme.picture = keptAssetID
        let liveThemeData = try StudioThemePackage.encodeSavedTheme(liveTheme)
        let staleThemeData = try StudioThemePackage.encodeSavedTheme(StudioTheme())
        let assetBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        try StudioAssetCleaner.writePrivateAtomic(liveThemeData, filename: "\(liveProfileID.uuidString).json", in: privateThemes)
        try StudioAssetCleaner.writePrivateAtomic(staleThemeData, filename: "\(staleProfileID.uuidString).json", in: privateThemes)
        try StudioAssetCleaner.writePrivateAtomic(assetBytes, filename: "\(keptAssetID.uuidString).png", in: privateAssets)
        try StudioAssetCleaner.writePrivateAtomic(assetBytes, filename: "\(orphanAssetID.uuidString).png", in: privateAssets)

        XCTAssertTrue(
            StudioAssetCleaner.privateRegularFileExists(
                named: "\(keptAssetID.uuidString).png",
                in: privateAssets,
                minBytes: assetBytes.count,
                maxBytes: assetBytes.count
            )
        )
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(
                named: "\(keptAssetID.uuidString).png",
                in: privateAssets,
                maxBytes: 1024
            ),
            .data(assetBytes)
        )

        let report = StudioAssetCleaner.prune(
            themesDir: privateThemes,
            assetsDir: privateAssets,
            activeProfileIDs: [liveProfileID]
        )
        XCTAssertEqual(
            report,
            StudioAssetPruneReport(
                removedThemes: 1,
                removedAssetIDs: [orphanAssetID],
                abortedDueToUnreadableTheme: false
            )
        )
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(
                named: "\(staleProfileID.uuidString).json",
                in: privateThemes
            )
        )
        XCTAssertFalse(
            StudioAssetCleaner.privateRegularFileExists(
                named: "\(orphanAssetID.uuidString).png",
                in: privateAssets
            )
        )

        XCTAssertTrue(
            StudioAssetCleaner.removePrivateRegularFile(
                named: "\(keptAssetID.uuidString).png",
                in: privateAssets
            )
        )
        XCTAssertEqual(
            StudioAssetCleaner.readPrivateRegularFile(
                named: "\(keptAssetID.uuidString).png",
                in: privateAssets,
                maxBytes: 1024
            ),
            .missing
        )
    }
}
