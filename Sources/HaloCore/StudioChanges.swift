import Foundation
import CoreFoundation

/// A request captures slot identity at submission. A later ranking change must
/// never redirect an edit to the app currently occupying the same index.
public struct StudioRequest: Sendable {
    public let prompt: String
    private let slots: [String: String]
    private let theme: StudioTheme
    private let locked: Set<StudioTheme.Layer>

    public init(text: String, theme: StudioTheme, locked: Set<StudioTheme.Layer>, apps: [AppRef?]) throws {
        self.theme = theme
        self.locked = locked
        var targets: [String: String] = [:]
        var description = text
        // Replace longer names first (e.g. Safari Technology Preview before Safari).
        for (i, app) in apps.enumerated().sorted(by: { ($0.element?.name.count ?? 0) > ($1.element?.name.count ?? 0) }) {
            guard let app, !app.name.isEmpty else { continue }
            let alias = "slot-\(i)"
            description = description.replacingOccurrences(of: app.name, with: alias, options: .caseInsensitive)
            targets[alias] = app.bundleID
        }
        slots = targets
        var anonymous = theme
        anonymous.petals = targets.compactMapValues { theme.petals[$0] }
        anonymous.texture = nil
        anonymous.picture = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let layout = String(decoding: try encoder.encode(anonymous), as: UTF8.self)
        let excluded = locked.map(\.rawValue).sorted().joined(separator: ", ")
        prompt = """
        Edit a macOS launcher theme. Return only version 1 JSON with an array of changes.
        Each object describes one layer. Include only properties that change. Use #RRGGBB colours.
        wheel: shape (leaf, petal, glass, bubble), color, curve and shoulder (0..1), opacity (0.15..1), scale (0.75..1.25), ripple (boolean).
        slot: target (one of \(targets.keys.sorted().joined(separator: ", "))), color, length (0.84..1.02), iconScale (0.74..1.1), mount (none, drop, tile).
        background: style (transparent, dim, blur, gradient, pond, dawn, night), color, dim (0..0.85), cropX, cropY.
        clock or agents: visible (boolean), x and y (0..1 from top left), scale (0.6..1.6). agents filter: all or needsInput.
        Locked layers: \(excluded). wheel includes slot edits. widgets includes clock and agents.
        Current layout: \(layout)
        User request: \(description)
        """
    }

    public struct Result: Sendable {
        public let theme: StudioTheme
        public let changed: Set<StudioTheme.Layer>
        public let skipped: Set<StudioTheme.Layer>
    }

    private static let fields: [String: [String]] = [
        "wheel": ["shape", "color", "curve", "shoulder", "scale", "opacity", "ripple"],
        "slot": ["target", "color", "length", "iconScale", "mount"],
        "background": ["style", "color", "dim", "cropX", "cropY"],
        "clock": ["visible", "x", "y", "scale"],
        "agents": ["visible", "x", "y", "scale", "filter"]
    ]

    public static func schema() throws -> Data {
        let choices: [String: [String]] = [
            "shape": StudioTheme.Shape.allCases.map(\.rawValue),
            "mount": StudioTheme.Mount.allCases.map(\.rawValue),
            "style": StudioTheme.Backdrop.allCases.filter { $0 != .image }.map(\.rawValue),
            "filter": ["all", "needsInput"]
        ]
        let variants = fields.keys.sorted().map { layer -> [String: Any] in
            var properties: [String: Any] = ["layer": ["type": "string", "enum": [layer]]]
            for key in fields[layer] ?? [] {
                if let values = choices[key] {
                    properties[key] = ["type": "string", "enum": values] as [String: Any]
                } else if key == "color" || key == "target" {
                    properties[key] = ["type": "string", "pattern": key == "color" ? "^#[0-9A-Fa-f]{6}$" : "^slot-[0-9]{1,2}$"]
                } else {
                    properties[key] = ["type": ["ripple", "visible"].contains(key) ? "boolean" : "number"]
                }
            }
            return ["type": "object", "additionalProperties": false, "properties": properties,
                    "required": layer == "slot" ? ["layer", "target"] : ["layer"]]
        }
        let changes: [String: Any] = ["type": "array", "maxItems": 32, "items": ["anyOf": variants]]
        let properties: [String: Any] = ["version": ["type": "integer", "const": 1] as [String: Any], "changes": changes]
        return try JSONSerialization.data(withJSONObject: ["type": "object", "properties": properties,
            "additionalProperties": false, "required": ["version", "changes"]] as [String: Any])
    }

    public func applying(_ data: Data) throws -> Result {
        guard data.count <= 64 * 1024,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], root.count == 2,
              let version = root["version"] as? NSNumber, CFGetTypeID(version) != CFBooleanGetTypeID(), version == 1,
              let changes = root["changes"] as? [[String: Any]], changes.count <= 32
        else { throw StudioError.invalidResponse }
        var draft = theme
        var changed = Set<StudioTheme.Layer>()
        var skipped = Set<StudioTheme.Layer>()
        for item in changes {
            guard let layer = item["layer"] as? String, let allowed = Self.fields[layer],
                  item.keys.allSatisfy({ $0 == "layer" || allowed.contains($0) }),
                  !item.values.contains(where: { $0 is NSNull }) else { throw StudioError.invalidResponse }
            let patch = try JSONDecoder().decode(Change.self, from: JSONSerialization.data(withJSONObject: item))
            var candidate = draft
            let scope: StudioTheme.Layer
            switch layer {
            case "wheel":
                scope = .wheel
                candidate.shape = patch.shape ?? candidate.shape
                candidate.color = patch.color ?? candidate.color
                candidate.curve = patch.curve ?? candidate.curve
                candidate.shoulder = patch.shoulder ?? candidate.shoulder
                candidate.scale = patch.scale ?? candidate.scale
                candidate.opacity = patch.opacity ?? candidate.opacity
                candidate.ripple = patch.ripple ?? candidate.ripple
            case "slot":
                scope = .wheel
                guard let alias = patch.target, let id = slots[alias] else { throw StudioError.unknownSlot }
                var petal = candidate.petals[id] ?? .init()
                petal.color = patch.color ?? petal.color
                petal.length = patch.length ?? petal.length
                petal.iconScale = patch.iconScale ?? petal.iconScale
                petal.mount = patch.mount ?? petal.mount
                candidate.petals[id] = petal
            case "background":
                scope = .background
                guard patch.style != .image else { throw StudioError.invalidResponse }
                candidate.backdrop = patch.style ?? candidate.backdrop
                candidate.backgroundColor = patch.color ?? candidate.backgroundColor
                candidate.dim = patch.dim ?? candidate.dim
                candidate.cropX = patch.cropX ?? candidate.cropX
                candidate.cropY = patch.cropY ?? candidate.cropY
            default:
                scope = .widgets
                let key: WritableKeyPath<StudioTheme, StudioTheme.Widget> = layer == "clock" ? \.clock : \.agents
                var widget = candidate[keyPath: key]
                widget.visible = patch.visible ?? widget.visible
                widget.x = patch.x ?? widget.x
                widget.y = patch.y ?? widget.y
                widget.scale = patch.scale ?? widget.scale
                candidate[keyPath: key] = widget
                if let filter = patch.filter { candidate.waitingOnly = filter == .needsInput }
            }
            _ = try candidate.validated()
            if locked.contains(scope) {
                skipped.insert(scope)
            } else if candidate != draft {
                draft = candidate
                changed.insert(scope)
            }
        }
        return Result(theme: draft, changed: changed, skipped: skipped)
    }

    private struct Change: Decodable {
        enum Filter: String, Decodable { case all, needsInput }
        let shape: StudioTheme.Shape?
        let style: StudioTheme.Backdrop?
        let mount: StudioTheme.Mount?
        let filter: Filter?
        let target, color: String?
        let visible, ripple: Bool?
        let scale, curve, shoulder, opacity, length, iconScale, dim, cropX, cropY, x, y: Double?
    }
}
