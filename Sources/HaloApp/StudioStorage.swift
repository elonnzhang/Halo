import Darwin
import Foundation
import HaloCore
import ImageIO
import UniformTypeIdentifiers

/// Local persistence, sanitized image library, and anonymous `.halotheme`
/// import/export for Halo Studio.
actor StudioStorage {
    private static let maxImageBytes = 20 * 1024 * 1024
    private static let maxDecodedPixels = 64_000_000
    private static let maxStoredEdge = 2048
    private static let maxCachedImages = 6
    private static let allowedImageTypes: Set<String> = [
        UTType.png.identifier, UTType.jpeg.identifier, UTType.webP.identifier,
    ]

    private let rootDir: URL
    private let themesDir: URL
    private let assetsDir: URL
    private var cache: [UUID: CGImage] = [:]
    private var cacheOrder: [UUID] = []

    init(root: URL? = nil) {
        let base = root ?? (
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
        )
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.halo.launcher", isDirectory: true)
        .appendingPathComponent("Studio", isDirectory: true)
        let resolved = base.standardizedFileURL
        self.rootDir = resolved
        self.themesDir = resolved.appendingPathComponent("themes", isDirectory: true)
        self.assetsDir = resolved.appendingPathComponent("assets", isDirectory: true)
    }

    // MARK: - Profile Persistence

    func load(_ profile: UUID) throws -> StudioTheme {
        switch StudioAssetCleaner.readPrivateRegularFile(
            named: themeFilename(for: profile),
            in: themesDir,
            maxBytes: StudioThemePackage.maxStoredThemeBytes
        ) {
        case .missing:
            return StudioTheme()
        case .data(let data):
            return try StudioThemePackage.decodeSavedTheme(data)
        case .rejected:
            throw StudioError.invalidTheme
        }
    }

    func save(_ theme: StudioTheme, for profile: UUID) throws {
        let data = try StudioThemePackage.encodeSavedTheme(theme)
        try writeAtomic(data, filename: themeFilename(for: profile), in: themesDir)
    }

    // MARK: - Image Asset Library

    func importImage(_ data: Data) throws -> UUID {
        let sanitized = try sanitizeImage(data)
        let id = UUID()
        try writeAtomic(sanitized.png, filename: assetFilename(for: id), in: assetsDir)
        remember(sanitized.image, for: id)
        return id
    }

    func assetExists(_ id: UUID) -> Bool {
        if cache[id] != nil {
            return true
        }
        guard assetsDir.isFileURL else { return false }
        var dirPath = assetsDir.standardizedFileURL.path
        while dirPath.count > 1 && dirPath.hasSuffix("/") {
            dirPath.removeLast()
        }
        guard !dirPath.isEmpty, !dirPath.utf8.contains(0) else { return false }

        let dirfd = dirPath.withCString { cPath in
            Darwin.open(cPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        }
        guard dirfd >= 0 else { return false }
        defer { _ = Darwin.close(dirfd) }

        var dirStat = stat()
        guard Darwin.fstat(dirfd, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR
        else { return false }

        var st = stat()
        let ok = assetFilename(for: id).withCString { cName in
            Darwin.fstatat(dirfd, cName, &st, AT_SYMLINK_NOFOLLOW) == 0
        }
        return ok
            && (st.st_mode & S_IFMT) == S_IFREG
            && st.st_size > 0
            && st.st_size <= Int64(Self.maxImageBytes)
    }

    func image(_ id: UUID) throws -> CGImage {
        if let cached = cache[id] {
            promoteInCache(id)
            return cached
        }
        let data = try readAssetData(id)
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, opts),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              Self.hasValidPixelDimensions(source),
              let cg = CGImageSourceCreateImageAtIndex(
                  source,
                  0,
                  [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
              ),
              cg.width > 0,
              cg.height > 0
        else { throw StudioError.invalidImage }
        remember(cg, for: id)
        return cg
    }

    /// Removes stale `<UUID>.json` theme files for profiles outside
    /// `activeProfileIDs` (when provided), then removes `.png` files in
    /// `assetsDir` that are neither referenced by any live saved profile theme
    /// on disk nor listed in `extraReferenced`.
    /// Fails closed on asset pruning (returns `0` without deleting any `.png`
    /// files) if `themesDir` cannot be read or any live profile's theme file
    /// cannot be read or decoded.
    @discardableResult
    func pruneOrphanAssets(
        activeProfileIDs: Set<UUID>? = nil,
        keeping extraReferenced: Set<UUID> = []
    ) -> Int {
        let report = StudioAssetCleaner.prune(
            themesDir: themesDir,
            assetsDir: assetsDir,
            activeProfileIDs: activeProfileIDs,
            extraReferenced: extraReferenced
        )

        if report.removedThemes > 0 {
            HaloLog.settings.info("Pruned \(report.removedThemes) stale Studio theme file(s)")
        }

        if report.abortedDueToUnreadableTheme {
            HaloLog.settings.debug("Skipped Studio orphan asset pruning: themes directory or live theme unreadable")
            return 0
        }

        if !report.removedAssetIDs.isEmpty {
            for id in report.removedAssetIDs {
                cache.removeValue(forKey: id)
            }
            cacheOrder.removeAll { report.removedAssetIDs.contains($0) }
            HaloLog.settings.info("Pruned \(report.removedAssetIDs.count) orphaned Studio image asset(s)")
        }

        return report.removedAssetIDs.count
    }

    // MARK: - Anonymous `.halotheme` Export & Import

    func exportTheme(_ theme: StudioTheme, apps: [String?], includeImages: Bool) throws -> Data {
        let valid = try theme.validated()
        let pictureBase64 = (includeImages && valid.backdrop == .image)
            ? try valid.picture.map { try readAssetData($0).base64EncodedString() }
            : nil
        let textureBase64 = includeImages
            ? try valid.texture.map { try readAssetData($0).base64EncodedString() }
            : nil
        return try StudioThemePackage.encodeExportPackage(
            theme: valid,
            apps: apps,
            pictureBase64: pictureBase64,
            textureBase64: textureBase64,
            includeImages: includeImages
        )
    }

    func exportTheme(
        _ theme: StudioTheme,
        apps: [String?],
        includeImages: Bool,
        to url: URL
    ) throws {
        let data = try exportTheme(theme, apps: apps, includeImages: includeImages)
        try data.write(to: url, options: [.atomic])
    }

    func importTheme(_ data: Data, apps: [String?]) throws -> StudioTheme {
        let parsed = try StudioThemePackage.parseImportPackage(data, apps: apps)

        // Validate and sanitize every embedded image in memory before writing anything to disk.
        var staged: [(id: UUID, slot: String, sanitized: SanitizedImage)] = []
        for key in parsed.rawImages.keys.sorted() {
            guard let raw = parsed.rawImages[key] else { continue }
            staged.append((UUID(), key, try sanitizeImage(raw)))
        }

        let validated = try StudioThemePackage.finalizeImportedTheme(
            parsed.theme,
            pictureID: staged.first(where: { $0.slot == "picture" })?.id,
            textureID: staged.first(where: { $0.slot == "texture" })?.id
        )

        var writtenIDs: [UUID] = []
        do {
            for item in staged {
                try writeAtomic(item.sanitized.png, filename: assetFilename(for: item.id), in: assetsDir)
                writtenIDs.append(item.id)
            }
        } catch {
            for id in writtenIDs {
                _ = StudioAssetCleaner.removePrivateRegularFile(
                    named: assetFilename(for: id),
                    in: assetsDir
                )
            }
            throw error
        }
        for item in staged {
            remember(item.sanitized.image, for: item.id)
        }
        return validated
    }

    // MARK: - ImageIO Sanitization & Helpers

    private struct SanitizedImage { let png: Data; let image: CGImage }

    private static func hasValidPixelDimensions(_ source: CGImageSource) -> Bool {
        guard CGImageSourceGetCount(source) >= 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              w > 0, h > 0
        else { return false }

        let (pixels, overflow) = w.multipliedReportingOverflow(by: h)
        return !overflow && pixels <= Self.maxDecodedPixels
    }

    private func sanitizeImage(_ data: Data) throws -> SanitizedImage {
        guard !data.isEmpty, data.count <= Self.maxImageBytes else { throw StudioError.invalidImage }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let typeID = CGImageSourceGetType(source) as String?, Self.allowedImageTypes.contains(typeID),
              Self.hasValidPixelDimensions(source)
        else { throw StudioError.invalidImage }

        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.maxStoredEdge,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary),
              cg.width > 0, cg.height > 0
        else { throw StudioError.invalidImage }

        // Re-encode pixels only (properties: nil) to strip EXIF, GPS, IPTC, XMP and orientation metadata.
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
            throw StudioError.invalidImage
        }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { throw StudioError.invalidImage }
        let png = out as Data
        guard !png.isEmpty, png.count <= Self.maxImageBytes else { throw StudioError.invalidImage }
        return SanitizedImage(png: png, image: cg)
    }

    private func readAssetData(_ id: UUID) throws -> Data {
        switch StudioAssetCleaner.readPrivateRegularFile(
            named: assetFilename(for: id),
            in: assetsDir,
            maxBytes: Self.maxImageBytes
        ) {
        case .missing:
            throw StudioError.missingAsset
        case .data(let data):
            return data
        case .rejected:
            throw StudioError.invalidImage
        }
    }

    private func writeAtomic(_ data: Data, filename: String, in directory: URL) throws {
        try StudioAssetCleaner.ensurePrivateDirectory(rootDir)
        try StudioAssetCleaner.writePrivateAtomic(data, filename: filename, in: directory)
    }

    private func promoteInCache(_ id: UUID) {
        if let index = cacheOrder.firstIndex(of: id) {
            if index != cacheOrder.count - 1 {
                cacheOrder.remove(at: index)
                cacheOrder.append(id)
            }
        } else {
            cacheOrder.append(id)
        }
    }

    private func remember(_ cgImage: CGImage, for id: UUID) {
        if cache[id] != nil {
            promoteInCache(id)
        } else {
            if cacheOrder.count >= Self.maxCachedImages, let oldest = cacheOrder.first {
                cacheOrder.removeFirst()
                cache.removeValue(forKey: oldest)
            }
            cacheOrder.append(id)
        }
        cache[id] = cgImage
    }

    private func themeFilename(for profile: UUID) -> String { "\(profile.uuidString).json" }
    private func assetFilename(for id: UUID) -> String { "\(id.uuidString).png" }
}
