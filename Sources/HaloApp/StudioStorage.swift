import Foundation
import HaloCore
import ImageIO
import UniformTypeIdentifiers

/// Local persistence, sanitized image library, and anonymous `.halotheme`
/// import/export for Halo Studio.
actor StudioStorage {
    private static let version = 1
    private static let maxImageBytes = 20 * 1024 * 1024
    private static let maxPackageBytes = 60 * 1024 * 1024
    private static let maxDecodedPixels = 64_000_000
    private static let maxStoredEdge = 2048
    private static let maxCachedImages = 6
    private static let allowedImageTypes: Set<String> = [
        UTType.png.identifier, UTType.jpeg.identifier, UTType.webP.identifier,
    ]
    private static let themeKeys: Set<String> = [
        "shape", "color", "scale", "opacity", "curve", "shoulder", "petals",
        "backdrop", "backgroundColor", "dim", "cropX", "cropY",
        "clock", "agents", "waitingOnly", "ripple",
    ]
    private static let petalKeys: Set<String> = ["color", "length", "iconScale", "mount"]
    private static let widgetKeys: Set<String> = ["visible", "x", "y", "scale"]
    private static let imageKeys: Set<String> = ["picture", "texture"]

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
        self.themesDir = resolved.appendingPathComponent("themes", isDirectory: true)
        self.assetsDir = resolved.appendingPathComponent("assets", isDirectory: true)
    }

    // MARK: - Profile Persistence

    func load(_ profile: UUID) throws -> StudioTheme {
        let url = themeURL(for: profile)
        guard FileManager.default.fileExists(atPath: url.path) else { return StudioTheme() }
        return try loadTheme(at: url)
    }

    private func loadTheme(at url: URL) throws -> StudioTheme {
        let data = try readBounded(url, maxBytes: 1024 * 1024, error: .invalidTheme)
        let root = try parseVersionedRoot(data, allowedKeys: ["version", "theme"])
        guard let themeObj = root["theme"] as? [String: Any] else { throw StudioError.invalidTheme }
        try validateThemeKeys(themeObj, allowAssetRefs: true)
        return try decodeTheme(themeObj).validated()
    }

    func save(_ theme: StudioTheme, for profile: UUID) throws {
        let valid = try theme.validated()
        let data = try encodeJSON(Envelope(version: Self.version, theme: valid, images: nil))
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
        if let cached = cache[id] { return cached }
        let data = try readAssetData(id)
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, opts),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let cg = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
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
        let fm = FileManager.default
        var assetsIsDir: ObjCBool = false
        let hasAssetsDir = fm.fileExists(atPath: assetsDir.path, isDirectory: &assetsIsDir) && assetsIsDir.boolValue
        if !hasAssetsDir && activeProfileIDs == nil {
            return 0
        }

        var referenced = extraReferenced
        var removedThemes = 0
        defer {
            if removedThemes > 0 {
                HaloLog.settings.info("Pruned \(removedThemes) stale Studio theme file(s)")
            }
        }

        var themesIsDir: ObjCBool = false
        if fm.fileExists(atPath: themesDir.path, isDirectory: &themesIsDir) {
            guard themesIsDir.boolValue,
                  let themeFiles = try? fm.contentsOfDirectory(
                      at: themesDir,
                      includingPropertiesForKeys: [.isRegularFileKey],
                      options: [.skipsHiddenFiles]
                  )
            else {
                HaloLog.settings.debug("Skipped Studio orphan asset pruning: themes directory unreadable")
                return 0
            }

            var liveDecodeFailed = false
            for fileURL in themeFiles where fileURL.pathExtension.lowercased() == "json" {
                let stem = fileURL.deletingPathExtension().lastPathComponent
                guard let profileID = UUID(uuidString: stem) else { continue }

                if let activeProfileIDs, !activeProfileIDs.contains(profileID) {
                    guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                        continue
                    }
                    do {
                        try fm.removeItem(at: fileURL)
                        removedThemes += 1
                    } catch {
                        continue
                    }
                    continue
                }

                guard hasAssetsDir, !liveDecodeFailed else { continue }
                do {
                    let theme = try loadTheme(at: fileURL)
                    referenced.formUnion(theme.referencedAssetIDs)
                } catch {
                    HaloLog.settings.debug("Skipped Studio orphan asset pruning: failed to decode theme \(fileURL.lastPathComponent)")
                    liveDecodeFailed = true
                }
            }

            if liveDecodeFailed {
                return 0
            }
        }

        guard hasAssetsDir else { return 0 }

        guard let assetFiles = try? fm.contentsOfDirectory(
            at: assetsDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var onDiskByID: [UUID: URL] = [:]
        for fileURL in assetFiles where fileURL.pathExtension.lowercased() == "png" {
            guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                continue
            }
            let stem = fileURL.deletingPathExtension().lastPathComponent
            guard let id = UUID(uuidString: stem) else { continue }
            onDiskByID[id] = fileURL
        }

        let orphans = StudioTheme.orphanAssetIDs(onDisk: Set(onDiskByID.keys), referenced: referenced)
        var removed = 0
        for id in orphans {
            let url = onDiskByID[id] ?? assetURL(for: id)
            do {
                try fm.removeItem(at: url)
                cache.removeValue(forKey: id)
                cacheOrder.removeAll { $0 == id }
                removed += 1
            } catch {
                continue
            }
        }

        if removed > 0 {
            HaloLog.settings.info("Pruned \(removed) orphaned Studio image asset(s)")
        }
        return removed
    }

    // MARK: - Anonymous `.halotheme` Export & Import

    func exportTheme(_ theme: StudioTheme, apps: [String?], includeImages: Bool) throws -> Data {
        let valid = try theme.validated()
        var exported = valid
        exported.petals = [:]
        for (index, bundleID) in apps.enumerated() {
            if let bundleID, !bundleID.isEmpty, let petal = valid.petals[bundleID] {
                exported.petals["slot-\(index)"] = petal
            }
        }
        exported.picture = nil
        exported.texture = nil

        var images: [String: String] = [:]
        if includeImages {
            if let id = valid.picture { images["picture"] = try readAssetData(id).base64EncodedString() }
            if let id = valid.texture { images["texture"] = try readAssetData(id).base64EncodedString() }
        } else if exported.backdrop == .image {
            exported.backdrop = .gradient
        }

        return try encodeJSON(Envelope(version: Self.version, theme: exported, images: images.isEmpty ? nil : images))
    }

    func importTheme(_ data: Data, apps: [String?]) throws -> StudioTheme {
        guard !data.isEmpty, data.count <= Self.maxPackageBytes else { throw StudioError.invalidTheme }
        let root = try parseVersionedRoot(data, allowedKeys: ["version", "theme", "images"])
        guard let themeObj = root["theme"] as? [String: Any] else { throw StudioError.invalidTheme }
        try validateThemeKeys(themeObj, allowAssetRefs: false)

        // Validate and sanitize every embedded image in memory before writing anything to disk.
        var staged: [(id: UUID, slot: String, sanitized: SanitizedImage)] = []
        if let rawImages = root["images"] {
            guard let map = rawImages as? [String: Any], Set(map.keys).isSubset(of: Self.imageKeys) else {
                throw StudioError.invalidTheme
            }
            for key in map.keys.sorted() {
                guard let b64 = map[key] as? String, let raw = Data(base64Encoded: b64) else {
                    throw StudioError.invalidImage
                }
                staged.append((UUID(), key, try sanitizeImage(raw)))
            }
        }

        var draft = try decodeTheme(themeObj)
        draft.picture = staged.first(where: { $0.slot == "picture" })?.id
        draft.texture = staged.first(where: { $0.slot == "texture" })?.id

        var remapped: [String: StudioTheme.Petal] = [:]
        for (slotKey, petal) in draft.petals {
            guard let idx = parseSlotIndex(slotKey) else { throw StudioError.invalidTheme }
            if idx < apps.count, let bundleID = apps[idx], !bundleID.isEmpty {
                remapped[bundleID] = petal
            }
        }
        draft.petals = remapped
        let validated = try draft.validated()

        for item in staged {
            try writeAtomic(item.sanitized.png, to: assetURL(for: item.id), in: assetsDir)
            remember(item.sanitized.image, for: item.id)
        }
        return validated
    }

    // MARK: - ImageIO Sanitization & Helpers

    private struct SanitizedImage { let png: Data; let image: CGImage }
    private struct Envelope: Encodable { let version: Int; let theme: StudioTheme; let images: [String: String]? }

    private func sanitizeImage(_ data: Data) throws -> SanitizedImage {
        guard !data.isEmpty, data.count <= Self.maxImageBytes else { throw StudioError.invalidImage }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let typeID = CGImageSourceGetType(source) as String?, Self.allowedImageTypes.contains(typeID),
              CGImageSourceGetCount(source) >= 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              w > 0, h > 0
        else { throw StudioError.invalidImage }

        let (pixels, overflow) = w.multipliedReportingOverflow(by: h)
        guard !overflow, pixels <= Self.maxDecodedPixels else { throw StudioError.invalidImage }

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

    private func parseVersionedRoot(_ data: Data, allowedKeys: Set<String>) throws -> [String: Any] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(root.keys).isSubset(of: allowedKeys),
              let version = root["version"] as? NSNumber,
              CFGetTypeID(version) != CFBooleanGetTypeID(),
              version.intValue == Self.version, Double(version.intValue) == version.doubleValue
        else { throw StudioError.invalidTheme }
        return root
    }

    private func validateThemeKeys(_ obj: [String: Any], allowAssetRefs: Bool) throws {
        let allowed = allowAssetRefs ? Self.themeKeys.union(Self.imageKeys) : Self.themeKeys
        guard Set(obj.keys).isSubset(of: allowed) else { throw StudioError.invalidTheme }
        for key in ["clock", "agents"] {
            if let widget = obj[key] as? [String: Any], !Set(widget.keys).isSubset(of: Self.widgetKeys) {
                throw StudioError.invalidTheme
            }
        }
        if let petals = obj["petals"] as? [String: Any] {
            for value in petals.values {
                guard let petal = value as? [String: Any], Set(petal.keys).isSubset(of: Self.petalKeys) else {
                    throw StudioError.invalidTheme
                }
            }
        }
    }

    private func decodeTheme(_ obj: [String: Any]) throws -> StudioTheme {
        do {
            return try JSONDecoder().decode(StudioTheme.self, from: JSONSerialization.data(withJSONObject: obj))
        } catch { throw StudioError.invalidTheme }
    }

    private func parseSlotIndex(_ key: String) -> Int? {
        guard key.hasPrefix("slot-") else { return nil }
        let suffix = key.dropFirst(5)
        guard !suffix.isEmpty, suffix.allSatisfy({ $0.isASCII && $0.isNumber }),
              suffix == "0" || !suffix.hasPrefix("0") else { return nil }
        return Int(suffix)
    }

    private func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    private func readAssetData(_ id: UUID) throws -> Data {
        let url = assetURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { throw StudioError.missingAsset }
        return try readBounded(url, maxBytes: Self.maxImageBytes, error: .invalidImage)
    }

    private func readBounded(_ url: URL, maxBytes: Int, error: StudioError) throws -> Data {
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber,
           size.intValue > maxBytes { throw error }
        guard let data = try? Data(contentsOf: url), data.count <= maxBytes else { throw error }
        return data
    }

    private func writeAtomic(_ data: Data, to url: URL, in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic])
    }

    private func remember(_ cgImage: CGImage, for id: UUID) {
        if cache[id] == nil {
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
