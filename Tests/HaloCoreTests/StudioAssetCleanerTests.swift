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
}
