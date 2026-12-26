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
        let url = themeURL(for: profile)
        guard let data = try readBoundedIfPresent(
            url,
            maxBytes: StudioThemePackage.maxStoredThemeBytes,
            error: .invalidTheme
        ) else { return StudioTheme() }
        return try StudioThemePackage.decodeSavedTheme(data)
    }

    private func loadTheme(at url: URL) throws -> StudioTheme {
        let data = try readBounded(
            url,
            maxBytes: StudioThemePackage.maxStoredThemeBytes,
            error: .invalidTheme
        )
        return try StudioThemePackage.decodeSavedTheme(data)
    }

    func save(_ theme: StudioTheme, for profile: UUID) throws {
        let data = try StudioThemePackage.encodeSavedTheme(theme)
        try writeAtomic(data, to: themeURL(for: profile), in: themesDir)
    }

    // MARK: - Image Asset Library

    func importImage(_ data: Data) throws -> UUID {
        let sanitized = try sanitizeImage(data)
        let id = UUID()
        try writeAtomic(sanitized.png, to: assetURL(for: id), in: assetsDir)
        remember(sanitized.image, for: id)
        return id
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
                try writeAtomic(item.sanitized.png, to: assetURL(for: item.id), in: assetsDir)
                writtenIDs.append(item.id)
            }
        } catch {
            for id in writtenIDs {
                try? FileManager.default.removeItem(at: assetURL(for: id))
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
        let url = assetURL(for: id)
        guard let data = try readBoundedIfPresent(
            url,
            maxBytes: Self.maxImageBytes,
            error: .invalidImage
        ) else { throw StudioError.missingAsset }
        return data
    }

    private func readBounded(_ url: URL, maxBytes: Int, error: StudioError) throws -> Data {
        guard let data = try readBoundedIfPresent(url, maxBytes: maxBytes, error: error) else {
            throw error
        }
        return data
    }

    /// Atomically opens `url` without following symlinks or blocking on FIFOs,
    /// verifies the open descriptor is a regular file within `maxBytes`, and
    /// reads at most `maxBytes` bytes. Returns `nil` solely for `ENOENT`;
    /// dangling symlinks (`ELOOP`), non-regular files, and oversized files fail
    /// closed by throwing `error`.
    private func readBoundedIfPresent(_ url: URL, maxBytes: Int, error: StudioError) throws -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw error
        }
        defer { Darwin.close(fd) }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0,
              st.st_size <= Int64(maxBytes)
        else { throw error }

        var data = Data()
        data.reserveCapacity(min(Int(st.st_size), maxBytes))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { raw -> ssize_t in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }
            if count > 0 {
                if data.count + count > maxBytes { throw error }
                data.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                throw error
            }
        }
        return data
    }

    private func writeAtomic(_ data: Data, to url: URL, in directory: URL) throws {
        try StudioAssetCleaner.ensurePrivateDirectory(rootDir)
        try StudioAssetCleaner.writePrivateAtomic(data, filename: url.lastPathComponent, in: directory)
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

    private func themeURL(for profile: UUID) -> URL { themesDir.appendingPathComponent("\(profile.uuidString).json") }
    private func assetURL(for id: UUID) -> URL { assetsDir.appendingPathComponent("\(id.uuidString).png") }
}
