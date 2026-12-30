import Darwin
import Foundation

/// Parsed `.halotheme` import payload before image assets are sanitized and
/// persisted by the host application.
///
/// `theme` has its `"slot-N"` petals remapped to local bundle IDs and its
/// `picture`/`texture` asset references cleared to `nil`. Call
/// `StudioThemePackage.finalizeImportedTheme(_:pictureID:textureID:)` after
/// sanitizing `rawImages` to attach asset UUIDs and run final `StudioTheme`
/// validation.
public struct ParsedImportPackage: Equatable, Sendable {
    public let theme: StudioTheme
    public let rawImages: [String: Data]

    public init(theme: StudioTheme, rawImages: [String: Data]) {
        self.theme = theme
        self.rawImages = rawImages
    }
}

/// Pure Foundation codec and strict validator for persisted Halo Studio theme
/// envelopes and anonymous `.halotheme` share packages.
public enum StudioThemePackage {
    public static let version = 1
    public static let maxStoredThemeBytes = 1024 * 1024
    public static let maxImageBytes = 20 * 1024 * 1024
    public static let maxPackageBytes = 60 * 1024 * 1024

    /// Typed errors returned when validating or reading a bounded local
    /// Studio import file (`.halotheme` or image) from disk.
    public enum ImportFileError: Error, Equatable, Sendable {
        case invalidURL
        case nonRegularFile
        case fileTooLarge(maxBytes: Int)
        case readFailed(Int32)
    }

    /// Validates that `url` targets a non-directory local file path without
    /// embedded NUL bytes.
    public static func validatedLocalExportURL(_ url: URL) -> URL? {
        guard url.isFileURL, !url.hasDirectoryPath else { return nil }
        let path = url.path(percentEncoded: false)
        guard !path.isEmpty, !path.utf8.contains(0) else { return nil }
        return url
    }

    /// Reads up to `maxBytes` from a regular local file without blocking on
    /// FIFOs or loading arbitrarily large files into memory. Captures `errno`
    /// atomically at every POSIX boundary, retries `EINTR`, and checks
    /// `isCancelled` before opening, before statting, before retrying `EINTR`,
    /// and on every read chunk iteration.
    public static func readBoundedImportFile(
        at url: URL,
        maxBytes: Int,
        isCancelled: () -> Bool = { false }
    ) throws -> Data {
        if isCancelled() {
            throw CancellationError()
        }
        guard maxBytes >= 0, let safeURL = validatedLocalExportURL(url) else {
            throw ImportFileError.invalidURL
        }
        let path = safeURL.path(percentEncoded: false)

        let (fd, openErr) = try path.withCString { cPath in
            try DiagnosticLog.retryOnEINTR(isCancelled: isCancelled) {
                let descriptor = Darwin.open(cPath, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
                return (descriptor, descriptor < 0 ? errno : 0)
            }
        }
        guard fd >= 0 else {
            throw ImportFileError.readFailed(openErr)
        }
        defer { _ = Darwin.close(fd) }

        var st = Darwin.stat()
        let (statRC, statErr) = try DiagnosticLog.retryOnEINTR(isCancelled: isCancelled) {
            let rc = Darwin.fstat(fd, &st)
            return (rc, rc < 0 ? errno : 0)
        }
        if statRC != 0 {
            throw ImportFileError.readFailed(statErr)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw ImportFileError.nonRegularFile
        }
        guard st.st_size >= 0 else {
            throw ImportFileError.readFailed(EINVAL)
        }
        guard st.st_size <= Int64(maxBytes) else {
            throw ImportFileError.fileTooLarge(maxBytes: maxBytes)
        }

        var data = Data()
        data.reserveCapacity(min(Int(st.st_size), min(maxBytes, 512 * 1024)))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            if isCancelled() {
                throw CancellationError()
            }
            let remaining = maxBytes - data.count
            let want = remaining >= buffer.count ? buffer.count : (remaining + 1)
            let (count, readErr): (ssize_t, Int32) = buffer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return (-1, EFAULT) }
                let n = Darwin.read(fd, base, want)
                return (n, n < 0 ? errno : 0)
            }
            if count > 0 {
                if count > remaining {
                    throw ImportFileError.fileTooLarge(maxBytes: maxBytes)
                }
                data.append(buffer, count: count)
            } else if count == 0 {
                break
            } else if readErr == EINTR {
                continue
            } else {
                throw ImportFileError.readFailed(readErr)
            }
        }
        return data
    }
    // Pre-decode UTF-8 length ceiling for a single base64-encoded image:
    // compact base64 for maxImageBytes plus ~6% margin for line wrapping/padding.
    private static let maxImageBase64UTF8Bytes = ((maxImageBytes + 2) / 3) * 4 + (maxImageBytes / 16)

    public static let themeKeys: Set<String> = [
        "shape", "color", "scale", "opacity", "curve", "shoulder", "petals",
        "backdrop", "backgroundColor", "dim", "cropX", "cropY",
        "clock", "agents", "waitingOnly", "ripple",
    ]
    public static let petalKeys: Set<String> = ["color", "length", "iconScale", "mount"]
    public static let widgetKeys: Set<String> = ["visible", "x", "y", "scale"]
    public static let imageKeys: Set<String> = ["picture", "texture"]

    private struct Envelope: Encodable {
        let version: Int
        let theme: StudioTheme
        let images: [String: String]?
    }

    // MARK: - Profile Persistence Envelope

    public static func encodeSavedTheme(_ theme: StudioTheme) throws -> Data {
        let valid = try theme.validated()
        return try encodeJSON(Envelope(version: Self.version, theme: valid, images: nil))
    }

    public static func decodeSavedTheme(_ data: Data) throws -> StudioTheme {
        guard !data.isEmpty, data.count <= Self.maxStoredThemeBytes else {
            throw StudioError.invalidTheme
        }
        let root = try parseVersionedRoot(data, allowedKeys: ["version", "theme"])
        guard let themeObj = root["theme"] as? [String: Any] else {
            throw StudioError.invalidTheme
        }
        try validateThemeKeys(themeObj, allowAssetRefs: true)
        return try decodeTheme(themeObj).validated()
    }

    // MARK: - Anonymous `.halotheme` Export & Import

    public static func encodeExportPackage(
        theme: StudioTheme,
        apps: [String?],
        pictureBase64: String? = nil,
        textureBase64: String? = nil,
        includeImages: Bool
    ) throws -> Data {
        let valid = try theme.validated()
        var exported = valid
        exported.petals = [:]
        for (index, rawBundleID) in apps.enumerated() {
            guard let rawBundleID,
                  let bundleID = StudioTheme.normalizedPetalKey(rawBundleID),
                  let petal = valid.petal(for: bundleID),
                  !petal.isDefault
            else { continue }
            exported.petals["slot-\(index)"] = petal
        }
        exported.picture = nil
        exported.texture = nil

        var images: [String: String] = [:]
        if includeImages {
            if exported.backdrop == .image {
                guard let pictureBase64 else { throw StudioError.missingAsset }
                guard !pictureBase64.isEmpty else { throw StudioError.invalidImage }
                images["picture"] = pictureBase64
            }
            if valid.texture != nil {
                guard let textureBase64 else { throw StudioError.missingAsset }
                guard !textureBase64.isEmpty else { throw StudioError.invalidImage }
                images["texture"] = textureBase64
            } else if let textureBase64 {
                guard !textureBase64.isEmpty else { throw StudioError.invalidImage }
                images["texture"] = textureBase64
            }
        } else if exported.backdrop == .image {
            exported.backdrop = .gradient
        }

        return try encodeJSON(
            Envelope(version: Self.version, theme: exported, images: images.isEmpty ? nil : images)
        )
    }

    public static func parseImportPackage(_ data: Data, apps: [String?]) throws -> ParsedImportPackage {
        guard !data.isEmpty, data.count <= Self.maxPackageBytes else {
            throw StudioError.invalidTheme
        }
        let root = try parseVersionedRoot(data, allowedKeys: ["version", "theme", "images"])
        guard let themeObj = root["theme"] as? [String: Any] else {
            throw StudioError.invalidTheme
        }
        try validateThemeKeys(themeObj, allowAssetRefs: false)

        // Decode and validate the theme payload BEFORE allocating or decoding
        // any Base64 image blobs.
        var draft = try decodeTheme(themeObj)
        draft.picture = nil
        draft.texture = nil

        var validationProbe = draft
        if validationProbe.backdrop == .image {
            validationProbe.picture = UUID()
        }
        _ = try validationProbe.validated()

        var indexedPetals: [(Int, StudioTheme.Petal)] = []
        indexedPetals.reserveCapacity(draft.petals.count)
        for (slotKey, petal) in draft.petals {
            guard let idx = parseSlotIndex(slotKey) else { throw StudioError.invalidTheme }
            indexedPetals.append((idx, petal))
        }
        indexedPetals.sort { $0.0 < $1.0 }

        var remapped: [String: StudioTheme.Petal] = [:]
        for (idx, petal) in indexedPetals {
            guard !petal.isDefault,
                  idx < apps.count,
                  let rawBundleID = apps[idx],
                  let bundleID = StudioTheme.normalizedPetalKey(rawBundleID)
            else { continue }
            remapped[bundleID] = petal
        }
        draft.petals = remapped

        var decodedImages: [String: Data] = [:]
        if let rawImages = root["images"] {
            guard let map = rawImages as? [String: Any], Set(map.keys).isSubset(of: Self.imageKeys) else {
                throw StudioError.invalidTheme
            }
            if draft.backdrop == .image, map["picture"] == nil {
                throw StudioError.invalidTheme
            }
            for key in map.keys.sorted() {
                guard let b64 = map[key] as? String,
                      let raw = Self.decodeBase64Image(b64)
                else {
                    throw StudioError.invalidImage
                }
                if key != "picture" || draft.backdrop == .image {
                    decodedImages[key] = raw
                }
            }
        }

        guard draft.backdrop != .image || decodedImages["picture"] != nil else {
            throw StudioError.invalidTheme
        }

        return ParsedImportPackage(theme: draft, rawImages: decodedImages)
    }

    public static func finalizeImportedTheme(
        _ draft: StudioTheme,
        pictureID: UUID?,
        textureID: UUID?
    ) throws -> StudioTheme {
        var resolved = draft
        resolved.picture = resolved.backdrop == .image ? pictureID : nil
        resolved.texture = textureID
        return try resolved.validated()
    }

    // MARK: - Slot Key Parsing

    public static func parseSlotIndex(_ key: String) -> Int? {
        guard key.hasPrefix("slot-") else { return nil }
        let suffix = key.dropFirst(5)
        guard !suffix.isEmpty, suffix.allSatisfy({ $0.isASCII && $0.isNumber }),
              suffix == "0" || !suffix.hasPrefix("0") else { return nil }
        return Int(suffix)
    }

    // MARK: - Internal Validation & JSON Helpers

    private static func isASCIIBase64Whitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    private static func decodeBase64Image(_ b64: String) -> Data? {
        let utf8 = b64.utf8
        guard !utf8.isEmpty, utf8.count <= Self.maxImageBase64UTF8Bytes else {
            return nil
        }

        let decoded: Data?
        if !utf8.contains(where: isASCIIBase64Whitespace) {
            decoded = Data(base64Encoded: b64)
        } else {
            var cleaned = Data()
            cleaned.reserveCapacity(utf8.count)
            var sliceStart = utf8.startIndex
            var cursor = sliceStart
            while cursor < utf8.endIndex {
                if isASCIIBase64Whitespace(utf8[cursor]) {
                    if sliceStart < cursor {
                        cleaned.append(contentsOf: utf8[sliceStart..<cursor])
                    }
                    utf8.formIndex(after: &cursor)
                    sliceStart = cursor
                } else {
                    utf8.formIndex(after: &cursor)
                }
            }
            if sliceStart < utf8.endIndex {
                cleaned.append(contentsOf: utf8[sliceStart..<utf8.endIndex])
            }
            guard !cleaned.isEmpty else {
                return nil
            }
            decoded = Data(base64Encoded: cleaned)
        }

        guard let raw = decoded, (1...Self.maxImageBytes).contains(raw.count) else {
            return nil
        }
        return raw
    }

    private static func parseVersionedRoot(_ data: Data, allowedKeys: Set<String>) throws -> [String: Any] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(root.keys).isSubset(of: allowedKeys),
              let version = root["version"] as? NSNumber,
              CFGetTypeID(version) != CFBooleanGetTypeID(),
              version.intValue == Self.version,
              Double(version.intValue) == version.doubleValue
        else { throw StudioError.invalidTheme }
        return root
    }

    private static func validateThemeKeys(_ obj: [String: Any], allowAssetRefs: Bool) throws {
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

    private static func decodeTheme(_ obj: [String: Any]) throws -> StudioTheme {
        do {
            return try JSONDecoder().decode(StudioTheme.self, from: JSONSerialization.data(withJSONObject: obj))
        } catch {
            throw StudioError.invalidTheme
        }
    }

    private static func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }
}
